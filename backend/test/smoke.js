const crypto = require('crypto');
const fs = require('fs');
const os = require('os');
const path = require('path');
const jwt = require('jsonwebtoken');

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), 'loputh-smoke-'));
process.env.DATABASE_PATH = path.join(tempDir, 'smoke.sqlite');
process.env.JWT_SECRET = crypto.randomBytes(32).toString('hex');
process.env.PAYMENTS_ENABLED = 'false';

const db = require('../db/db');
const { server, websocket } = require('../app');

function assert(condition, message) {
  if (!condition) throw new Error(message);
}

async function main() {
  const users = [
    'smoke-user-1',
    'smoke-user-2',
    'smoke-outsider',
    'smoke-nonmember',
  ];
  const tokens = Object.fromEntries(users.map((id) => [
    id,
    jwt.sign({ sub: id }, process.env.JWT_SECRET),
  ]));
  users.forEach((id, index) => {
    db.prepare(
      'INSERT INTO users (id,phone_number,public_key) VALUES (?,?,?)',
    ).run(id, `+25670000000${index}`, `test-public-key-${index}`);
  });

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const baseUrl = `http://127.0.0.1:${server.address().port}`;
  const request = (userId, route, method = 'GET', body) => fetch(
    `${baseUrl}${route}`,
    {
      method,
      headers: {
        ...(userId ? { authorization: `Bearer ${tokens[userId]}` } : {}),
        'content-type': 'application/json',
      },
      ...(body === undefined ? {} : { body: JSON.stringify(body) }),
    },
  );
  const json = async (response) => response.json();

  try {
    assert((await fetch(`${baseUrl}/health`)).status === 200, 'health failed');
    assert(
      (await request(null, '/api/contacts')).status === 401,
      'contacts did not require JWT',
    );
    assert(
      (await request(null, '/api/statuses', 'POST', { kind: 'text' })).status === 401,
      'statuses did not require JWT',
    );
    assert(
      (await request(null, '/api/bots', 'POST', { name: 'No auth' })).status === 401,
      'bot creation did not require JWT',
    );

    let response = await request('smoke-user-1', '/api/contacts');
    assert(response.status === 200, 'contacts failed');
    assert((await json(response)).contacts.length === 3, 'contact list incorrect');

    response = await request('smoke-user-1', '/api/chats', 'POST', {
      participantIds: ['smoke-user-2'],
    });
    assert(response.status === 201, 'direct chat creation failed');
    const directChatId = (await json(response)).chatId;
    assert((await request('smoke-user-1', '/api/chats')).status === 200, 'chat list failed');
    response = await request(
      'smoke-user-1',
      `/api/chats/${directChatId}/settings`,
      'POST',
      { archived: true, disappearingSeconds: 86400, draft: 'offline draft' },
    );
    assert(response.status === 200, 'chat settings update failed');
    response = await request(
      'smoke-user-1',
      `/api/chats/${directChatId}/settings`,
      'POST',
      { disappearingSeconds: 0 },
    );
    assert(response.status === 200, 'partial chat settings update failed');
    const updatedChats = (await json(await request('smoke-user-1', '/api/chats'))).chats;
    const updatedChat = updatedChats.find((chat) => chat.id === directChatId);
    assert(updatedChat.archived === 1, 'partial settings update reset archived state');
    assert(updatedChat.draft === 'offline draft', 'partial settings update reset draft');
    assert(
      updatedChat.disappearing_seconds === 0,
      'disappearing timer did not update',
    );
    assert(
      (await request('smoke-user-1', `/api/chats/${directChatId}/settings`, 'POST', {
        disappearingSeconds: 3600,
      })).status === 400,
      'invalid disappearing timer was accepted',
    );

    response = await request('smoke-user-1', '/api/messages', 'POST', {
      id: 'smoke-direct-message',
      chatId: directChatId,
      ciphertext: 'encrypted-direct-payload',
      nonce: 'nonce',
      mac: 'mac',
      clientTimestamp: new Date().toISOString(),
      metadata: { ephemeralPublicKey: 'ephemeral-key' },
    });
    assert(response.status === 201, 'direct message post failed');
    assert(
      (await request('smoke-outsider', `/api/chats/${directChatId}/messages`)).status === 404,
      'non-member read direct messages',
    );
    assert(
      (await request('smoke-user-2', '/api/messages/smoke-direct-message/reactions', 'POST', {
        emoji: '👍',
      })).status === 200,
      'message reaction failed',
    );

    response = await request('smoke-user-1', '/api/groups', 'POST', {
      name: 'Smoke group',
      memberIds: ['smoke-user-2'],
    });
    assert(response.status === 201, 'group creation failed');
    const groupId = (await json(response)).chatId;
    response = await request(
      'smoke-user-1',
      `/api/groups/${groupId}/sender-keys`,
      'POST',
      {
        recipientId: 'smoke-user-2',
        keyId: 'sender-key-smoke',
        ciphertext: 'encrypted-key-envelope',
        nonce: 'nonce',
        mac: 'mac',
        ephemeralPublicKey: 'ephemeral-key',
        membershipVersion: 0,
      },
    );
    assert(response.status === 201, 'sender-key envelope post failed');
    response = await request('smoke-user-1', '/api/messages', 'POST', {
      id: 'smoke-group-message',
      chatId: groupId,
      ciphertext: 'aes-gcm-ciphertext-only',
      nonce: 'nonce',
      mac: 'mac',
      clientTimestamp: new Date().toISOString(),
      metadata: { groupKeyId: 'sender-key-smoke' },
    });
    assert(response.status === 201, 'group message post failed');
    response = await request('smoke-user-2', `/api/chats/${groupId}/messages`);
    const groupMessages = (await json(response)).messages;
    assert(groupMessages.length === 1, 'group message sync failed');
    assert(
      groupMessages[0].ciphertext === 'aes-gcm-ciphertext-only' &&
        !Object.hasOwn(groupMessages[0], 'plaintext'),
      'server response exposed group plaintext',
    );
    assert(
      (await request('smoke-nonmember', `/api/chats/${groupId}/messages`)).status === 404,
      'non-member read group messages',
    );
    assert(
      (await request('smoke-user-1', `/api/groups/${groupId}/members`, 'POST', {
        userId: 'smoke-outsider',
      })).status === 200,
      'group member addition failed',
    );
    const membershipState = await json(
      await request('smoke-user-1', `/api/groups/${groupId}/sender-keys/state`),
    );
    assert(membershipState.membershipVersion === 1, 'membership version did not advance');
    assert(
      (await request('smoke-user-1', '/api/messages', 'POST', {
        id: 'smoke-stale-group-message',
        chatId: groupId,
        ciphertext: 'old-key-ciphertext',
        nonce: 'nonce',
        mac: 'mac',
        clientTimestamp: new Date().toISOString(),
        metadata: { groupKeyId: 'sender-key-smoke' },
      })).status === 409,
      'stale sender key was accepted after membership changed',
    );
    for (const recipientId of ['smoke-user-2', 'smoke-outsider']) {
      response = await request('smoke-user-1', `/api/groups/${groupId}/sender-keys`, 'POST', {
        recipientId,
        keyId: 'sender-key-smoke-v2',
        ciphertext: 'encrypted-key-envelope-v2',
        nonce: 'nonce',
        mac: 'mac',
        ephemeralPublicKey: 'ephemeral-key',
        membershipVersion: 1,
      });
      assert(response.status === 201, 'rotated sender-key envelope post failed');
    }
    response = await request('smoke-user-1', '/api/messages', 'POST', {
      id: 'smoke-group-message-v2',
      chatId: groupId,
      ciphertext: 'rotated-aes-gcm-ciphertext',
      nonce: 'nonce',
      mac: 'mac',
      clientTimestamp: new Date().toISOString(),
      metadata: { groupKeyId: 'sender-key-smoke-v2' },
    });
    assert(response.status === 201, 'group message after key rotation failed');
    assert(
      (await request(
        'smoke-user-1',
        `/api/groups/${groupId}/members/smoke-outsider`,
        'DELETE',
      )).status === 200,
      'group member removal failed',
    );
    const removalState = await json(
      await request('smoke-user-1', `/api/groups/${groupId}/sender-keys/state`),
    );
    assert(removalState.membershipVersion === 2, 'removal did not advance membership version');
    assert(
      (await request('smoke-user-1', '/api/messages', 'POST', {
        id: 'smoke-stale-after-removal',
        chatId: groupId,
        ciphertext: 'pre-removal-key-ciphertext',
        nonce: 'nonce',
        mac: 'mac',
        clientTimestamp: new Date().toISOString(),
        metadata: { groupKeyId: 'sender-key-smoke-v2' },
      })).status === 409,
      'sender key remained valid after a member was removed',
    );

    response = await request('smoke-user-1', '/api/channels', 'POST', {
      name: 'Smoke channel',
      inviteCode: 'smoke-channel',
    });
    assert(response.status === 201, 'channel creation failed');
    const channelId = (await json(response)).chatId;
    assert(
      (await request('smoke-user-2', `/api/channels/${channelId}/subscribe`, 'POST', {})).status === 200,
      'channel subscription failed',
    );
    const discoveredChannels = (await json(
      await request('smoke-user-2', '/api/channels/discover'),
    )).channels;
    assert(
      discoveredChannels.find((channel) => channel.id === channelId).member_role ===
        'subscriber',
      'channel discovery did not return the subscription role',
    );
    assert(
      (await request('smoke-user-2', '/api/messages', 'POST', {
        id: 'smoke-subscriber-post',
        chatId: channelId,
        ciphertext: 'ciphertext',
        nonce: 'nonce',
        mac: 'mac',
        clientTimestamp: new Date().toISOString(),
        metadata: { ephemeralPublicKey: 'key' },
      })).status === 403,
      'channel subscriber was able to post',
    );
    assert(
      (await request('smoke-user-2', `/api/channels/${channelId}/unsubscribe`, 'POST', {}))
        .status === 200,
      'channel unsubscribe failed',
    );

    response = await request('smoke-user-1', '/api/statuses', 'POST', {
      kind: 'text',
      content: 'temporary status',
    });
    assert(response.status === 201, 'status creation failed');
    const statusId = (await json(response)).id;
    assert(
      (await request('smoke-user-2', `/api/statuses/${statusId}/view`, 'POST', {})).status === 200,
      'status view failed',
    );
    assert(
      db.prepare('SELECT COUNT(*) AS count FROM status_views WHERE status_id=?')
        .get(statusId).count === 1,
      'status viewer was not recorded',
    );
    db.prepare('UPDATE statuses SET expires_at=? WHERE id=?')
      .run(new Date(Date.now() - 1000).toISOString(), statusId);
    await request('smoke-user-1', '/api/statuses');
    assert(
      !db.prepare('SELECT 1 FROM statuses WHERE id=?').get(statusId),
      'expired status was not cleaned up',
    );

    assert(
      (await request('smoke-user-1', '/api/blocks/smoke-user-2', 'POST', {})).status === 200,
      'block request failed',
    );
    assert(
      (await request('smoke-user-1', `/api/chats/${directChatId}/messages`)).status === 404,
      'blocked direct-chat access was not hidden',
    );
    const blockedUsers = (await json(
      await request('smoke-user-1', '/api/blocks'),
    )).blocks;
    assert(
      blockedUsers.some((user) => user.userId === 'smoke-user-2'),
      'blocked user was not listed',
    );
    assert(
      (await request('smoke-user-1', '/api/chats', 'POST', {
        participantIds: ['smoke-user-2'],
      })).status === 403,
      'blocked users created a new direct chat',
    );
    assert(
      (await request('smoke-user-1', '/api/blocks/smoke-user-2', 'DELETE')).status === 200,
      'unblock request failed',
    );

    response = await request('smoke-user-1', '/api/bots', 'POST', {
      name: 'Smoke Echo Bot',
    });
    assert(response.status === 201, 'bot creation failed');
    const { botId, token } = await json(response);
    response = await request('smoke-user-1', '/api/groups', 'POST', {
      name: 'Bot test group',
      memberIds: [botId],
    });
    assert(response.status === 201, 'bot group creation failed');
    const botGroupId = (await json(response)).chatId;
    response = await request(null, '/api/bots/webhook', 'POST', {
      token,
      chatId: botGroupId,
      eventType: 'message',
      payload: { text: '/start' },
    });
    assert(response.status === 200, 'bot-token webhook rejected valid token');
    const start = await json(response);
    assert(start.response.includes('Welcome'), '/start command did not respond');
    assert(start.inlineKeyboard[0][0].id === 'echo', 'start keyboard missing');
    response = await request(null, '/api/bots/webhook', 'POST', {
      token,
      chatId: botGroupId,
      eventType: 'message',
      payload: { text: '/echo hello world' },
    });
    assert((await json(response)).response === 'hello world', '/echo response incorrect');
    assert(
      (await request('smoke-user-1', `/api/bots/${botId}/button`, 'POST', {
        chatId: botGroupId,
        buttonId: 'echo',
      })).status === 200,
      'inline button event failed',
    );

    console.log('Backend smoke passed: health/JWT, contacts, chats/messages, member denial, reactions, group ciphertext and sender-key membership rotation, channel subscribe/unsubscribe and read-only enforcement, status views/expiry, block/unblock, and bot /start /echo/button events.');
  } finally {
    await websocket.close();
    server.closeAllConnections();
    await new Promise((resolve, reject) => {
      server.close((error) => (error ? reject(error) : resolve()));
    });
    db.close();
    fs.rmSync(tempDir, { recursive: true, force: true });
  }
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
