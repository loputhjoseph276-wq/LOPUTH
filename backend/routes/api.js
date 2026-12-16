const express = require('express');
const crypto = require('crypto');
const db = require('../db/db');
const authenticate = require('../middleware/auth');

const router = express.Router();
router.post('/bots/webhook', botWebhook);
router.use(authenticate);
router.use((_req, _res, next) => {
  const now = new Date().toISOString();
  db.prepare('DELETE FROM statuses WHERE expires_at < ?').run(now);
  db.prepare('DELETE FROM messages WHERE expires_at IS NOT NULL AND expires_at < ?')
    .run(now);
  next();
});

function requireMember(req, res, chatId) {
  const member = db.prepare(
    'SELECT role FROM chat_members WHERE chat_id = ? AND user_id = ?',
  ).get(chatId, req.user.sub);
  if (!member) {
    res.status(404).json({ error: 'Chat not found' });
    return null;
  }
  return member;
}

function isBlockedBetween(userId, otherUserId) {
  return Boolean(db.prepare(
    `SELECT 1 FROM blocks
     WHERE (blocker_id=? AND blocked_id=?)
        OR (blocker_id=? AND blocked_id=?)`,
  ).get(userId, otherUserId, otherUserId, userId));
}

function isDirectChatBlocked(chatId, userId) {
  const chat = db.prepare('SELECT type FROM chats WHERE id=?').get(chatId);
  if (!chat || chat.type !== 'direct') return false;
  const peer = db.prepare(
    'SELECT user_id FROM chat_members WHERE chat_id=? AND user_id<>? LIMIT 1',
  ).get(chatId, userId);
  return peer ? isBlockedBetween(userId, peer.user_id) : false;
}

function requireMessageAccess(req, res, chatId, canPost = false) {
  const member = requireMember(req, res, chatId);
  if (!member) return false;
  const chat = db.prepare('SELECT type FROM chats WHERE id=?').get(chatId);
  if (isDirectChatBlocked(chatId, req.user.sub)) {
    res.status(404).json({ error: 'Chat not found' });
    return false;
  }
  if (canPost && chat?.type === 'channel' &&
      !['owner', 'admin'].includes(member.role)) {
    res.status(403).json({ error: 'Channel is read-only for subscribers' });
    return false;
  }
  return member;
}

function broadcast(req, type, payload) {
  req.app.locals.broadcastChatEvent?.(payload.chatId, {
    type,
    ...payload,
  }, req.user.sub);
}

function createChat(req, res) {
  const type = ['direct', 'group', 'channel'].includes(req.body.type)
    ? req.body.type
    : 'direct';
  const participantIds = Array.isArray(req.body.participantIds)
    ? req.body.participantIds.map(String)
    : [];
  const members = [...new Set([req.user.sub, ...participantIds])];
  if (type === 'direct' && members.length !== 2) {
    return res.status(400).json({ error: 'Direct chats must have two members' });
  }
  if (members.length < 2 && type !== 'channel') {
    return res.status(400).json({ error: 'At least one other participant is required' });
  }

  const placeholders = members.map(() => '?').join(',');
  const existingUsers = db.prepare(
    `SELECT id FROM users WHERE id IN (${placeholders})`,
  ).all(...members);
  if (existingUsers.length !== members.length) {
    return res.status(400).json({ error: 'Unknown participant' });
  }
  for (let first = 0; first < members.length; first += 1) {
    for (let second = first + 1; second < members.length; second += 1) {
      if (isBlockedBetween(members[first], members[second])) {
        return res.status(403).json({ error: 'Blocked users cannot share a new chat' });
      }
    }
  }

  const requestedChatId = req.body.clientChatId
    ? String(req.body.clientChatId)
    : null;
  if (requestedChatId && !/^c_[A-Za-z0-9_-]{8,80}$/.test(requestedChatId)) {
    return res.status(400).json({ error: 'Invalid client chat ID' });
  }
  const chatId = requestedChatId || `c_${crypto.randomUUID()}`;
  const existing = db.prepare('SELECT id FROM chats WHERE id = ?').get(chatId);
  if (existing) {
    return res.status(200).json({ chatId, memberIds: members });
  }

  const inviteCode = req.body.inviteCode
    ? String(req.body.inviteCode)
    : null;
  const transaction = db.transaction(() => {
    db.prepare(
      `INSERT INTO chats (id,type,title,avatar_media_id,invite_code)
       VALUES (?,?,?,?,?)`,
    ).run(
      chatId,
      type,
      req.body.title ? String(req.body.title).slice(0, 80) : null,
      req.body.avatarMediaId ? String(req.body.avatarMediaId) : null,
      inviteCode,
    );
    const addMember = db.prepare(
      `INSERT INTO chat_members (chat_id,user_id,role)
       VALUES (?,?,?)`,
    );
    members.forEach((userId) =>
      addMember.run(
        chatId,
        userId,
        userId === req.user.sub && type !== 'direct' ? 'owner' : 'member',
      ),
    );
  });
  transaction();
  return res.status(201).json({ chatId, memberIds: members });
}

router.get('/contacts', (req, res) => {
  const contacts = db.prepare(
    `SELECT u.id,u.phone_number,u.username,u.display_name,u.about,
            u.public_key,u.is_bot,
            CASE
              WHEN u.last_seen_privacy='everyone' OR (
                u.last_seen_privacy='contacts' AND EXISTS (
                  SELECT 1 FROM chat_members a
                  JOIN chat_members b ON b.chat_id=a.chat_id
                  JOIN chats c ON c.id=a.chat_id
                  WHERE c.type='direct' AND a.user_id=u.id AND b.user_id=?
                )
              ) THEN u.last_seen ELSE NULL
            END AS last_seen,
            CASE
              WHEN u.profile_photo_privacy='everyone' OR (
                u.profile_photo_privacy='contacts' AND EXISTS (
                  SELECT 1 FROM chat_members a
                  JOIN chat_members b ON b.chat_id=a.chat_id
                  JOIN chats c ON c.id=a.chat_id
                  WHERE c.type='direct' AND a.user_id=u.id AND b.user_id=?
                )
              ) THEN u.profile_photo_media_id ELSE NULL
            END AS profile_photo_media_id
     FROM users u
     WHERE u.id != ?
       AND NOT EXISTS (
         SELECT 1 FROM blocks
         WHERE (blocker_id=? AND blocked_id=u.id)
            OR (blocker_id=u.id AND blocked_id=?)
       )
     ORDER BY u.created_at`,
  ).all(
    req.user.sub,
    req.user.sub,
    req.user.sub,
    req.user.sub,
    req.user.sub,
  );
  res.json({ contacts });
});

router.get('/search', (req, res) => {
  const query = `%${String(req.query.q || '').trim()}%`;
  const contacts = db.prepare(
    `SELECT id, phone_number, username, display_name, public_key
     FROM users WHERE id != ? AND
       (phone_number LIKE ? OR username LIKE ? OR display_name LIKE ?)
       AND NOT EXISTS (
         SELECT 1 FROM blocks
         WHERE (blocker_id=? AND blocked_id=users.id)
            OR (blocker_id=users.id AND blocked_id=?)
       )
     LIMIT 50`,
  ).all(req.user.sub, query, query, query, req.user.sub, req.user.sub);
  const chats = db.prepare(
    `SELECT c.id, c.title, c.type, c.created_at
     FROM chats c JOIN chat_members cm ON cm.chat_id = c.id
     WHERE cm.user_id = ? AND (c.title LIKE ? OR c.id LIKE ?)
     LIMIT 50`,
  ).all(req.user.sub, query, query);
  res.json({ contacts, chats });
});

router.post('/profile', (req, res) => {
  const username = req.body.username
    ? String(req.body.username).trim().replace(/^@/, '').toLowerCase()
    : null;
  if (username && !/^[a-z0-9_]{3,32}$/.test(username)) {
    return res.status(400).json({ error: 'Invalid username' });
  }
  if (req.body.profilePhotoMediaId) {
    const ownsMedia = db.prepare(
      `SELECT 1 FROM media_keys
       WHERE media_id=? AND recipient_id=?`,
    ).get(String(req.body.profilePhotoMediaId), req.user.sub);
    if (!ownsMedia) {
      return res.status(400).json({ error: 'Profile photo is not available to this user' });
    }
  }
  try {
    db.prepare(
      `UPDATE users SET username = ?, display_name = ?, about = ?,
       profile_photo_media_id = ? WHERE id = ?`,
    ).run(
      username,
      req.body.displayName ? String(req.body.displayName).slice(0, 80) : null,
      req.body.about ? String(req.body.about).slice(0, 160) : null,
      req.body.profilePhotoMediaId
        ? String(req.body.profilePhotoMediaId)
        : null,
      req.user.sub,
    );
    return res.json({ success: true });
  } catch (error) {
    if (error.code === 'SQLITE_CONSTRAINT_UNIQUE') {
      return res.status(409).json({ error: 'Username already exists' });
    }
    throw error;
  }
});

router.post('/chats', createChat);

router.get('/chats', (req, res) => {
  const chats = db.prepare(
    `SELECT c.id,c.type,c.title,c.avatar_media_id,c.created_at,c.archived,
            c.muted_until,c.disappearing_seconds,c.wallpaper,c.draft,
            (SELECT unread_count FROM chat_members
             WHERE chat_id=c.id AND user_id=?) AS unread_count,
            (SELECT json_group_array(user_id) FROM chat_members
             WHERE chat_id=c.id) AS member_ids
     FROM chats c
     WHERE EXISTS (
       SELECT 1 FROM chat_members own
       WHERE own.chat_id=c.id AND own.user_id=?
     )
     AND NOT (c.type='direct' AND EXISTS (
       SELECT 1 FROM chat_members peer JOIN blocks b
         ON (b.blocker_id=? AND b.blocked_id=peer.user_id)
         OR (b.blocker_id=peer.user_id AND b.blocked_id=?)
       WHERE peer.chat_id=c.id AND peer.user_id<>?
     ))
     ORDER BY c.created_at DESC`,
  ).all(req.user.sub, req.user.sub, req.user.sub, req.user.sub, req.user.sub);
  res.json({
    chats: chats.map((chat) => ({
      ...chat,
      memberIds: JSON.parse(chat.member_ids),
    })),
  });
});

router.post('/chats/:chatId/settings', (req, res) => {
  if (!requireMember(req, res, req.params.chatId)) return;
  const updates = [];
  const values = [];
  if (Object.hasOwn(req.body, 'archived')) {
    if (typeof req.body.archived !== 'boolean') {
      return res.status(400).json({ error: 'archived must be a boolean' });
    }
    updates.push('archived=?');
    values.push(req.body.archived ? 1 : 0);
  }
  if (Object.hasOwn(req.body, 'mutedUntil')) {
    const mutedUntil = req.body.mutedUntil;
    if (mutedUntil != null && !Number.isFinite(Date.parse(mutedUntil))) {
      return res.status(400).json({ error: 'Invalid mute expiration' });
    }
    updates.push('muted_until=?');
    values.push(mutedUntil == null ? null : new Date(mutedUntil).toISOString());
  }
  if (Object.hasOwn(req.body, 'disappearingSeconds')) {
    const seconds = Number(req.body.disappearingSeconds);
    if (![0, 86400, 604800, 7776000].includes(seconds)) {
      return res.status(400).json({ error: 'Invalid disappearing timer' });
    }
    updates.push('disappearing_seconds=?');
    values.push(seconds);
  }
  for (const column of ['wallpaper', 'draft']) {
    if (!Object.hasOwn(req.body, column)) continue;
    const value = req.body[column];
    if (value != null && typeof value !== 'string') {
      return res.status(400).json({ error: `${column} must be a string` });
    }
    const limit = column === 'draft' ? 4096 : 512;
    if (value != null && Buffer.byteLength(value, 'utf8') > limit) {
      return res.status(400).json({ error: `${column} is too long` });
    }
    updates.push(`${column}=?`);
    values.push(value ?? null);
  }
  if (updates.length === 0) {
    return res.status(400).json({ error: 'At least one setting is required' });
  }
  values.push(req.params.chatId);
  db.prepare(`UPDATE chats SET ${updates.join(',')} WHERE id=?`).run(...values);
  return res.json({ success: true });
});

router.post('/chats/:chatId/read', (req, res) => {
  if (!requireMessageAccess(req, res, req.params.chatId)) return;
  db.prepare(
    'UPDATE chat_members SET unread_count=0 WHERE chat_id=? AND user_id=?',
  ).run(req.params.chatId, req.user.sub);
  const receiptsEnabled = db.prepare(
    'SELECT read_receipts_enabled FROM users WHERE id=?',
  ).get(req.user.sub)?.read_receipts_enabled === 1;
  if (receiptsEnabled) {
    const unreadMessages = db.prepare(
      `SELECT id,sender_id FROM messages
       WHERE chat_id=? AND sender_id<>?
         AND NOT EXISTS (
           SELECT 1 FROM message_receipts r
           WHERE r.message_id=messages.id AND r.user_id=? AND r.receipt='read'
         )`,
    ).all(req.params.chatId, req.user.sub, req.user.sub);
    const addReceipt = db.prepare(
      `INSERT INTO message_receipts (message_id,user_id,receipt)
       VALUES (?,?,'read') ON CONFLICT(message_id,user_id,receipt)
       DO UPDATE SET updated_at=strftime('%Y-%m-%dT%H:%M:%fZ','now')`,
    );
    unreadMessages.forEach((message) => {
      addReceipt.run(message.id, req.user.sub);
      broadcast(req, 'receipt', {
        chatId: req.params.chatId,
        messageId: message.id,
        userId: req.user.sub,
        receipt: 'read',
      });
    });
  }
  return res.json({ success: true });
});

router.get('/chats/:chatId/messages', (req, res) => {
  if (!requireMessageAccess(req, res, req.params.chatId)) return;
  const messages = db.prepare(
    `SELECT id,chat_id,sender_id,ciphertext,nonce,mac,metadata,
            client_timestamp,created_at,reply_to_message_id,edited_at,
            deleted_for_everyone_at,forwarded_from,kind,media_id,
            delivery_status,call_log,
            (SELECT json_group_object(emoji,react_count) FROM (
              SELECT emoji,COUNT(*) AS react_count FROM reactions
              WHERE message_id=messages.id GROUP BY emoji
            )) AS reactions,
            EXISTS(SELECT 1 FROM message_stars
              WHERE message_id=messages.id AND user_id=?) AS starred,
            EXISTS(SELECT 1 FROM message_pins
              WHERE message_id=messages.id) AS pinned,
            CASE
              WHEN EXISTS(SELECT 1 FROM message_receipts
                WHERE message_id=messages.id AND receipt='read')
                THEN 'read'
              WHEN EXISTS(SELECT 1 FROM message_receipts
                WHERE message_id=messages.id AND receipt='delivered')
                THEN 'delivered'
              ELSE delivery_status
            END AS delivery_status
     FROM messages
     WHERE chat_id=? AND (?='' OR created_at>?)
       AND id NOT IN (SELECT message_id FROM message_deletions WHERE user_id=?)
     ORDER BY created_at ASC LIMIT 500`,
  ).all(
    req.user.sub,
    req.params.chatId,
    String(req.query.after || ''),
    String(req.query.after || ''),
    req.user.sub,
  );
  res.json({ messages });
});

router.post('/messages', (req, res, next) => {
  const {
    chatId, id, ciphertext, nonce, mac, clientTimestamp, metadata,
  } = req.body;
  if (!chatId || !id || !ciphertext || !nonce || !mac || !clientTimestamp) {
    return res.status(400).json({ error: 'Missing ciphertext message fields' });
  }
  const member = requireMessageAccess(req, res, chatId, true);
  if (!member) return;
  const chat = db.prepare(
    'SELECT type,membership_version FROM chats WHERE id=?',
  ).get(chatId);
  const chatType = chat?.type;
  const groupKeyId = metadata?.groupKeyId;
  if (chatType === 'group') {
    if (typeof groupKeyId !== 'string' || groupKeyId.length > 128) {
      return res.status(400).json({ error: 'Group sender-key ID is required' });
    }
    const missingEnvelopes = db.prepare(
      `SELECT cm.user_id FROM chat_members cm
       LEFT JOIN sender_keys sk
         ON sk.chat_id=cm.chat_id AND sk.sender_id=?
        AND sk.recipient_id=cm.user_id AND sk.key_id=?
        AND sk.membership_version=?
       WHERE cm.chat_id=? AND cm.user_id<>? AND sk.recipient_id IS NULL`,
    ).all(
      req.user.sub,
      groupKeyId,
      chat.membership_version,
      chatId,
      req.user.sub,
    );
    if (missingEnvelopes.length) {
      return res.status(409).json({
        error: 'Sender key must be distributed to every current group member',
      });
    }
  } else if (groupKeyId != null) {
    return res.status(400).json({ error: 'Sender keys are only valid in groups' });
  }
  if (metadata?.replyToMessageId) {
    const reply = db.prepare(
      'SELECT chat_id FROM messages WHERE id=?',
    ).get(metadata.replyToMessageId);
    if (!reply || reply.chat_id !== chatId) {
      return res.status(400).json({ error: 'Reply target must be in this chat' });
    }
    if (chatType === 'channel' && !['owner', 'admin'].includes(member.role)) {
      return res.status(403).json({ error: 'Channel is read-only for subscribers' });
    }
  }
  const disappearingSeconds = db.prepare(
    'SELECT disappearing_seconds FROM chats WHERE id=?',
  ).get(chatId)?.disappearing_seconds || 0;
  const expiresAt = disappearingSeconds > 0
    ? new Date(Date.now() + disappearingSeconds * 1000).toISOString()
    : null;

  if (metadata?.mediaId) {
    const unenvelopedMembers = db.prepare(
      `SELECT cm.user_id FROM chat_members cm
       LEFT JOIN media_keys mk
         ON mk.media_id=? AND mk.recipient_id=cm.user_id
       WHERE cm.chat_id=? AND mk.recipient_id IS NULL`,
    ).all(metadata.mediaId, chatId);
    if (unenvelopedMembers.length) {
      return res.status(400).json({
        error: 'Media must be encrypted for every chat member',
      });
    }
  }

  try {
    db.prepare(
      `INSERT INTO messages
       (id,chat_id,sender_id,ciphertext,nonce,mac,metadata,client_timestamp,
        reply_to_message_id,kind,media_id,forwarded_from,expires_at)
       VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)`,
    ).run(
      id,
      chatId,
      req.user.sub,
      ciphertext,
      nonce,
      mac,
      JSON.stringify(metadata || {}),
      clientTimestamp,
      metadata?.replyToMessageId || null,
      metadata?.kind || 'text',
      metadata?.mediaId || null,
      metadata?.forwardedFrom || null,
      expiresAt,
    );
    req.app.locals.broadcastMessage(chatId, {
      id,
      chatId,
      senderId: req.user.sub,
      ciphertext,
      nonce,
      mac,
      metadata: metadata || {},
      clientTimestamp,
      expiresAt,
    });
    db.prepare(
      `UPDATE chat_members SET unread_count=unread_count+1
       WHERE chat_id=? AND user_id<>?`,
    ).run(chatId, req.user.sub);
    return res.status(201).json({ success: true });
  } catch (error) {
    if (error.code === 'SQLITE_CONSTRAINT_PRIMARYKEY') {
      return res.status(200).json({ success: true, duplicate: true });
    }
    return next(error);
  }
});

router.post('/messages/:id/reactions', (req, res) => {
  const emoji = String(req.body.emoji || '').trim();
  if (!emoji || Buffer.byteLength(emoji, 'utf8') > 32) {
    return res.status(400).json({ error: 'A valid emoji is required' });
  }
  const message = db.prepare('SELECT chat_id FROM messages WHERE id=?')
    .get(req.params.id);
  if (!message || !requireMember(req, res, message.chat_id)) return;
  db.prepare(
    `INSERT INTO reactions (message_id,user_id,emoji)
     VALUES (?,?,?) ON CONFLICT DO NOTHING`,
  ).run(req.params.id, req.user.sub, emoji);
  broadcast(req, 'reaction', {
    chatId: message.chat_id,
    messageId: req.params.id,
    userId: req.user.sub,
    emoji,
  });
  return res.json({ success: true });
});

router.delete('/messages/:id/reactions/:emoji', (req, res) => {
  const message = db.prepare('SELECT chat_id FROM messages WHERE id=?')
    .get(req.params.id);
  if (!message || !requireMember(req, res, message.chat_id)) return;
  db.prepare(
    'DELETE FROM reactions WHERE message_id=? AND user_id=? AND emoji=?',
  ).run(req.params.id, req.user.sub, req.params.emoji);
  broadcast(req, 'reaction_remove', {
    chatId: message.chat_id,
    messageId: req.params.id,
    userId: req.user.sub,
    emoji: req.params.emoji,
  });
  return res.json({ success: true });
});

router.post('/messages/:id/edit', (req, res) => {
  const message = db.prepare(
    'SELECT chat_id,sender_id,created_at FROM messages WHERE id=?',
  ).get(req.params.id);
  if (!message) return res.status(404).json({ error: 'Message not found' });
  if (message.sender_id !== req.user.sub) {
    return res.status(403).json({ error: 'Not allowed' });
  }
  if (!requireMessageAccess(req, res, message.chat_id)) return;
  if (Date.now() - Date.parse(message.created_at) > 15 * 60 * 1000) {
    return res.status(403).json({ error: 'Message edit window expired' });
  }
  if (!req.body.ciphertext || !req.body.nonce || !req.body.mac ||
      typeof req.body.metadata?.ephemeralPublicKey !== 'string') {
    return res.status(400).json({ error: 'Valid encrypted message fields required' });
  }
  db.prepare(
    `UPDATE messages SET ciphertext=?,nonce=?,mac=?,metadata=?,edited_at=?
     WHERE id=?`,
  ).run(
    req.body.ciphertext,
    req.body.nonce,
    req.body.mac,
    JSON.stringify(req.body.metadata || {}),
    new Date().toISOString(),
    req.params.id,
  );
  broadcast(req, 'message_edit', {
    chatId: message.chat_id,
    messageId: req.params.id,
    ciphertext: req.body.ciphertext,
    nonce: req.body.nonce,
    mac: req.body.mac,
    metadata: req.body.metadata || {},
  });
  return res.json({ success: true });
});

router.post('/messages/:id/delete', (req, res) => {
  const message = db.prepare(
    'SELECT chat_id,sender_id,created_at FROM messages WHERE id=?',
  ).get(req.params.id);
  if (!message) return res.status(404).json({ error: 'Message not found' });
  if (!requireMember(req, res, message.chat_id)) return;
  if (!['me', 'everyone'].includes(req.body.scope)) {
    return res.status(400).json({ error: 'Invalid delete scope' });
  }
  if (req.body.scope === 'everyone') {
    const ageMs = Date.now() - Date.parse(message.created_at);
    if (message.sender_id !== req.user.sub || ageMs > 15 * 60 * 1000) {
      return res.status(403).json({ error: 'Delete window expired' });
    }
    db.prepare(
      'UPDATE messages SET deleted_for_everyone_at=? WHERE id=?',
    ).run(new Date().toISOString(), req.params.id);
    broadcast(req, 'message_delete', {
      chatId: message.chat_id,
      messageId: req.params.id,
      scope: 'everyone',
    });
  } else {
    db.prepare(
      `INSERT INTO message_deletions (message_id,user_id)
       VALUES (?,?) ON CONFLICT DO NOTHING`,
    ).run(req.params.id, req.user.sub);
  }
  return res.json({ success: true });
});

router.post('/messages/:id/forward', (req, res) => {
  const source = db.prepare('SELECT * FROM messages WHERE id=?')
    .get(req.params.id);
  if (!source) return res.status(404).json({ error: 'Message not found' });
  if (!requireMember(req, res, source.chat_id)) return;
  if (!requireMember(req, res, req.body.chatId)) return;
  if (source.chat_id !== req.body.chatId) {
    return res.status(409).json({
      error: 'Cross-chat forwards must be re-encrypted by the sender',
    });
  }
  const id = `m_${crypto.randomUUID()}`;
  db.prepare(
    `INSERT INTO messages
     (id,chat_id,sender_id,ciphertext,nonce,mac,metadata,client_timestamp,
      forwarded_from,kind,media_id)
     VALUES (?,?,?,?,?,?,?,?,?,?,?)`,
  ).run(
    id,
    req.body.chatId,
    req.user.sub,
    source.ciphertext,
    source.nonce,
    source.mac,
    JSON.stringify({ ...(JSON.parse(source.metadata || '{}')), forwardedFrom: source.id }),
    new Date().toISOString(),
    source.id,
    source.kind,
    source.media_id,
  );
  return res.status(201).json({ id });
});

router.post('/messages/:id/star', (req, res) => {
  const message = db.prepare('SELECT chat_id FROM messages WHERE id=?')
    .get(req.params.id);
  if (!message || !requireMember(req, res, message.chat_id)) return;
  db.prepare(
    `INSERT INTO message_stars (message_id,user_id)
     VALUES (?,?) ON CONFLICT DO NOTHING`,
  ).run(req.params.id, req.user.sub);
  return res.json({ success: true });
});

router.delete('/messages/:id/star', (req, res) => {
  const message = db.prepare('SELECT chat_id FROM messages WHERE id=?')
    .get(req.params.id);
  if (!message || !requireMember(req, res, message.chat_id)) return;
  db.prepare('DELETE FROM message_stars WHERE message_id=? AND user_id=?')
    .run(req.params.id, req.user.sub);
  return res.json({ success: true });
});

router.post('/messages/:id/pin', (req, res) => {
  const message = db.prepare('SELECT chat_id FROM messages WHERE id=?')
    .get(req.params.id);
  if (!message || !requireMember(req, res, message.chat_id)) return;
  db.prepare(
    `INSERT INTO message_pins (chat_id,message_id,pinned_by)
     VALUES (?,?,?) ON CONFLICT(chat_id,message_id) DO UPDATE SET pinned_by=excluded.pinned_by`,
  ).run(message.chat_id, req.params.id, req.user.sub);
  return res.json({ success: true });
});

router.delete('/messages/:id/pin', (req, res) => {
  const message = db.prepare('SELECT chat_id FROM messages WHERE id=?')
    .get(req.params.id);
  if (!message || !requireMember(req, res, message.chat_id)) return;
  db.prepare('DELETE FROM message_pins WHERE message_id=?')
    .run(req.params.id);
  return res.json({ success: true });
});

router.post('/media', express.raw({
  type: 'application/octet-stream',
  limit: '25mb',
}), (req, res) => {
  if (!Buffer.isBuffer(req.body) || req.body.length === 0) {
    return res.status(400).json({ error: 'Ciphertext required' });
  }
  if (!req.get('x-media-nonce') || !req.get('x-media-mac')) {
    return res.status(400).json({ error: 'Media encryption metadata required' });
  }
  if (!['image', 'document', 'voice', 'video', 'profile'].includes(
    req.get('x-media-kind'),
  )) {
    return res.status(400).json({ error: 'Invalid media kind' });
  }
  const id = `m_${crypto.randomUUID()}`;
  let recipients;
  let keys;
  try {
    recipients = JSON.parse(req.get('x-recipient-ids') || '[]');
    keys = JSON.parse(req.get('x-media-keys') || '{}');
  } catch (_error) {
    return res.status(400).json({ error: 'Invalid media recipient metadata' });
  }
  if (!Array.isArray(recipients) || !keys || typeof keys !== 'object') {
    return res.status(400).json({ error: 'Invalid media recipient metadata' });
  }
  if (!recipients.includes(req.user.sub) || !keys[req.user.sub]) {
    return res.status(400).json({ error: 'Media key must be wrapped for the sender' });
  }
  const recipientIds = [...new Set(recipients.map(String))];
  if (recipientIds.some((recipientId) => {
    const key = keys[recipientId];
    return !key ||
      typeof key.ciphertext !== 'string' ||
      typeof key.nonce !== 'string' ||
      typeof key.mac !== 'string' ||
      typeof key.ephemeralPublicKey !== 'string';
  })) {
    return res.status(400).json({ error: 'Missing recipient key envelope' });
  }
  const knownUsers = db.prepare(
    `SELECT id FROM users WHERE id IN (${recipientIds.map(() => '?').join(',')})`,
  ).all(...recipientIds);
  if (knownUsers.length !== recipientIds.length) {
    return res.status(400).json({ error: 'Unknown media recipient' });
  }
  db.prepare(
    `INSERT INTO media
       (id,owner_id,kind,mime_type,file_name,size_bytes,ciphertext,nonce,mac,metadata)
     VALUES (?,?,?,?,?,?,?,?,?,?)`,
  ).run(
    id,
    req.user.sub,
    req.get('x-media-kind') || 'document',
    req.get('x-mime-type') || 'application/octet-stream',
    req.get('x-file-name') || null,
    req.body.length,
    req.body,
    req.get('x-media-nonce'),
    req.get('x-media-mac'),
    JSON.stringify({ thumbnail: req.get('x-thumbnail') || null }),
  );
  const insertKey = db.prepare(
    `INSERT INTO media_keys
       (media_id,recipient_id,encrypted_file_key,nonce,mac,ephemeral_public_key)
     VALUES (?,?,?,?,?,?)`,
  );
  recipientIds.forEach((recipientId) => {
    const key = keys[recipientId];
    insertKey.run(
      id,
      recipientId,
      key.ciphertext,
      key.nonce,
      key.mac,
      key.ephemeralPublicKey,
    );
  });
  return res.status(201).json({ mediaId: id });
});

router.get('/media/:id', (req, res) => {
  const media = db.prepare(
    `SELECT m.ciphertext,m.nonce,m.mac,m.mime_type,m.file_name,m.metadata,
            k.encrypted_file_key,k.nonce AS key_nonce,k.mac AS key_mac,
            k.ephemeral_public_key
     FROM media m JOIN media_keys k ON k.media_id=m.id
     WHERE m.id=? AND k.recipient_id=?`,
  ).get(req.params.id, req.user.sub);
  if (!media) return res.status(404).json({ error: 'Media not found' });
  return res.json({
    ciphertext: media.ciphertext.toString('base64'),
    nonce: media.nonce,
    mac: media.mac,
    mimeType: media.mime_type,
    fileName: media.file_name,
    keyEnvelope: {
      ciphertext: media.encrypted_file_key,
      nonce: media.key_nonce,
      mac: media.key_mac,
      ephemeralPublicKey: media.ephemeral_public_key,
    },
    metadata: JSON.parse(media.metadata),
  });
});

router.post('/groups', (req, res) => {
  const participantIds = Array.isArray(req.body.memberIds)
    ? req.body.memberIds.map(String)
    : [];
  req.body.participantIds = participantIds;
  req.body.type = 'group';
  req.body.title = req.body.name;
  return createChat(req, res);
});

router.post('/groups/:id/members', (req, res) => {
  const member = requireMember(req, res, req.params.id);
  if (!member) return;
  const chat = db.prepare('SELECT type FROM chats WHERE id=?')
    .get(req.params.id);
  if (chat?.type !== 'group') {
    return res.status(404).json({ error: 'Group not found' });
  }
  if (!['owner', 'admin'].includes(member.role)) {
    return res.status(403).json({ error: 'Admin role required' });
  }
  const user = db.prepare('SELECT id FROM users WHERE id=?')
    .get(req.body.userId);
  if (!user) return res.status(404).json({ error: 'User not found' });
  const blockedMember = db.prepare(
    `SELECT 1 FROM chat_members cm JOIN blocks b
       ON (b.blocker_id=cm.user_id AND b.blocked_id=?)
       OR (b.blocker_id=? AND b.blocked_id=cm.user_id)
     WHERE cm.chat_id=? LIMIT 1`,
  ).get(req.body.userId, req.body.userId, req.params.id);
  if (blockedMember) {
    return res.status(403).json({ error: 'Blocked users cannot share a group' });
  }
  const inserted = db.prepare(
    `INSERT INTO chat_members (chat_id,user_id,role)
     VALUES (?,?,'member') ON CONFLICT DO NOTHING`,
  ).run(req.params.id, req.body.userId);
  if (inserted.changes > 0) {
    db.prepare(
      'UPDATE chats SET membership_version=membership_version+1 WHERE id=?',
    ).run(req.params.id);
    broadcast(req, 'group_member_added', {
      chatId: req.params.id,
      userId: req.body.userId,
    });
  }
  return res.json({ success: true });
});

router.put('/groups/:id/members/:userId/role', (req, res) => {
  const member = requireMember(req, res, req.params.id);
  if (!member) return;
  const chat = db.prepare('SELECT type FROM chats WHERE id=?')
    .get(req.params.id);
  if (chat?.type !== 'group') {
    return res.status(404).json({ error: 'Group not found' });
  }
  if (member.role !== 'owner') {
    return res.status(403).json({ error: 'Only the group owner can change admin roles' });
  }
  if (!['admin', 'member'].includes(req.body.role)) {
    return res.status(400).json({ error: 'Role must be admin or member' });
  }
  const target = db.prepare(
    'SELECT role FROM chat_members WHERE chat_id=? AND user_id=?',
  ).get(req.params.id, req.params.userId);
  if (!target || target.role === 'owner') {
    return res.status(404).json({ error: 'Group member not found' });
  }
  db.prepare(
    'UPDATE chat_members SET role=? WHERE chat_id=? AND user_id=?',
  ).run(req.body.role, req.params.id, req.params.userId);
  broadcast(req, 'group_member_role', {
    chatId: req.params.id,
    userId: req.params.userId,
    role: req.body.role,
  });
  return res.json({ success: true });
});

router.delete('/groups/:id/members/:userId', (req, res) => {
  const member = requireMember(req, res, req.params.id);
  if (!member) return;
  const chat = db.prepare('SELECT type FROM chats WHERE id=?')
    .get(req.params.id);
  if (chat?.type !== 'group') {
    return res.status(404).json({ error: 'Group not found' });
  }
  if (!['owner', 'admin'].includes(member.role)) {
    return res.status(403).json({ error: 'Admin role required' });
  }
  const target = db.prepare(
    'SELECT role FROM chat_members WHERE chat_id=? AND user_id=?',
  ).get(req.params.id, req.params.userId);
  if (!target || target.role === 'owner') {
    return res.status(404).json({ error: 'Group member not found' });
  }
  if (member.role === 'admin' && target.role === 'admin') {
    return res.status(403).json({ error: 'Admins cannot remove another admin' });
  }
  const removeMember = db.transaction(() => {
    db.prepare(
      'UPDATE chats SET membership_version=membership_version+1 WHERE id=?',
    ).run(req.params.id);
    db.prepare('DELETE FROM chat_members WHERE chat_id=? AND user_id=?')
      .run(req.params.id, req.params.userId);
    db.prepare(
      'DELETE FROM sender_keys WHERE chat_id=? AND (sender_id=? OR recipient_id=?)',
    ).run(req.params.id, req.params.userId, req.params.userId);
  });
  removeMember();
  broadcast(req, 'group_member_removed', {
    chatId: req.params.id,
    userId: req.params.userId,
  });
  return res.json({ success: true });
});

router.post('/groups/:id/leave', (req, res) => {
  const member = requireMember(req, res, req.params.id);
  if (!member) return;
  const chat = db.prepare('SELECT type FROM chats WHERE id=?')
    .get(req.params.id);
  if (chat?.type !== 'group') {
    return res.status(404).json({ error: 'Group not found' });
  }
  const leave = db.transaction(() => {
    if (member.role === 'owner') {
      const successor = db.prepare(
        `SELECT user_id FROM chat_members
         WHERE chat_id=? AND user_id<>?
         ORDER BY CASE role WHEN 'admin' THEN 0 ELSE 1 END,joined_at
         LIMIT 1`,
      ).get(req.params.id, req.user.sub);
      if (successor) {
        db.prepare(
          `UPDATE chat_members SET role='owner'
           WHERE chat_id=? AND user_id=?`,
        ).run(req.params.id, successor.user_id);
      } else {
        db.prepare('DELETE FROM chats WHERE id=?').run(req.params.id);
        return;
      }
    }
    db.prepare('DELETE FROM chat_members WHERE chat_id=? AND user_id=?')
      .run(req.params.id, req.user.sub);
    db.prepare(
      'UPDATE chats SET membership_version=membership_version+1 WHERE id=?',
    ).run(req.params.id);
    db.prepare(
      'DELETE FROM sender_keys WHERE chat_id=? AND (sender_id=? OR recipient_id=?)',
    ).run(req.params.id, req.user.sub, req.user.sub);
  });
  leave();
  broadcast(req, 'group_member_removed', {
    chatId: req.params.id,
    userId: req.user.sub,
  });
  return res.json({ success: true });
});

router.post('/groups/:id/sender-keys', (req, res) => {
  const member = requireMember(req, res, req.params.id);
  if (!member) return;
  const chat = db.prepare('SELECT type,membership_version FROM chats WHERE id=?')
    .get(req.params.id);
  if (chat?.type !== 'group') {
    return res.status(404).json({ error: 'Group not found' });
  }
  const recipientId = String(req.body.recipientId || '');
  const recipient = db.prepare(
    `SELECT 1 FROM chat_members WHERE chat_id=? AND user_id=?`,
  ).get(req.params.id, recipientId);
  if (!recipient) return res.status(404).json({ error: 'Recipient not in group' });
  const {
    keyId,
    ciphertext,
    nonce,
    mac,
    ephemeralPublicKey,
    membershipVersion,
  } = req.body;
  if (!Number.isInteger(membershipVersion) ||
      membershipVersion !== chat.membership_version) {
    return res.status(409).json({
      error: 'Group membership changed; rotate the sender key',
      membershipVersion: chat.membership_version,
    });
  }
  if (![keyId, ciphertext, nonce, mac, ephemeralPublicKey].every(
    (value) => typeof value === 'string' && value.length > 0,
  ) || keyId.length > 128 || ciphertext.length > 8192 ||
    nonce.length > 128 || mac.length > 128 ||
    ephemeralPublicKey.length > 128) {
    return res.status(400).json({ error: 'Encrypted sender-key envelope required' });
  }
  db.prepare(
    `INSERT INTO sender_keys
       (chat_id,sender_id,recipient_id,encrypted_sender_key,nonce,mac,key_id,
        membership_version)
     VALUES (?,?,?,?,?,?,?,?)
     ON CONFLICT(chat_id,sender_id,recipient_id,key_id) DO UPDATE SET
       encrypted_sender_key=excluded.encrypted_sender_key,
       nonce=excluded.nonce,mac=excluded.mac,
       membership_version=excluded.membership_version`,
  ).run(
    req.params.id,
    req.user.sub,
    recipientId,
    JSON.stringify({ ciphertext, ephemeralPublicKey }),
    nonce,
    mac,
    keyId,
    membershipVersion,
  );
  broadcast(req, 'sender_key', {
    chatId: req.params.id,
    senderId: req.user.sub,
    recipientId,
    keyId,
  });
  return res.status(201).json({ success: true });
});

router.get('/groups/:id/sender-keys', (req, res) => {
  const member = requireMember(req, res, req.params.id);
  if (!member) return;
  const group = db.prepare('SELECT type FROM chats WHERE id=?').get(req.params.id);
  if (group?.type !== 'group') {
    return res.status(404).json({ error: 'Group not found' });
  }
  const keys = db.prepare(
    `SELECT sender_id,key_id,encrypted_sender_key,nonce,mac,created_at
     FROM sender_keys WHERE chat_id=? AND recipient_id=?
     ORDER BY created_at`,
  ).all(req.params.id, req.user.sub).map((row) => ({
    ...row,
    ...JSON.parse(row.encrypted_sender_key),
    encrypted_sender_key: undefined,
  }));
  return res.json({ keys });
});

router.get('/groups/:id/sender-keys/state', (req, res) => {
  const member = requireMember(req, res, req.params.id);
  if (!member) return;
  const group = db.prepare(
    'SELECT type,membership_version FROM chats WHERE id=?',
  ).get(req.params.id);
  if (group?.type !== 'group') {
    return res.status(404).json({ error: 'Group not found' });
  }
  return res.json({ membershipVersion: group.membership_version });
});

router.post('/channels', (req, res) => {
  req.body.participantIds = [];
  req.body.type = 'channel';
  req.body.title = req.body.name;
  req.body.inviteCode = req.body.inviteCode || crypto.randomBytes(6).toString('hex');
  return createChat(req, res);
});

router.post('/channels/:id/subscribe', (req, res) => {
  const channel = db.prepare(
    'SELECT type FROM chats WHERE id=?',
  ).get(req.params.id);
  if (channel?.type !== 'channel') {
    return res.status(404).json({ error: 'Channel not found' });
  }
  const blockedOwner = db.prepare(
    `SELECT 1 FROM chat_members owner JOIN blocks b
       ON (b.blocker_id=owner.user_id AND b.blocked_id=?)
       OR (b.blocker_id=? AND b.blocked_id=owner.user_id)
     WHERE owner.chat_id=? AND owner.role IN ('owner','admin')`,
  ).get(req.user.sub, req.user.sub, req.params.id);
  if (blockedOwner) return res.status(404).json({ error: 'Channel not found' });
  const subscribe = db.transaction(() => {
    db.prepare(
      `INSERT INTO channel_subscriptions (channel_id,user_id)
       VALUES (?,?) ON CONFLICT DO NOTHING`,
    ).run(req.params.id, req.user.sub);
    db.prepare(
      `INSERT INTO chat_members (chat_id,user_id,role)
       VALUES (?,?,'subscriber') ON CONFLICT DO NOTHING`,
    ).run(req.params.id, req.user.sub);
  });
  subscribe();
  broadcast(req, 'channel_subscribed', {
    chatId: req.params.id,
    userId: req.user.sub,
  });
  return res.json({ success: true });
});

router.post('/channels/:id/unsubscribe', (req, res) => {
  db.prepare('DELETE FROM channel_subscriptions WHERE channel_id=? AND user_id=?')
    .run(req.params.id, req.user.sub);
  db.prepare(
    `DELETE FROM chat_members
     WHERE chat_id=? AND user_id=? AND role='subscriber'`,
  ).run(req.params.id, req.user.sub);
  broadcast(req, 'channel_unsubscribed', {
    chatId: req.params.id,
    userId: req.user.sub,
  });
  return res.json({ success: true });
});

router.get('/channels/discover', (req, res) => {
  const code = String(req.query.code || '');
  const channels = db.prepare(
    `SELECT c.id,c.title,c.avatar_media_id,c.invite_code,
            (SELECT role FROM chat_members
             WHERE chat_id=c.id AND user_id=?) AS member_role
     FROM chats c
     WHERE c.type='channel' AND (?='' OR c.invite_code=?)
     LIMIT 50`,
  ).all(req.user.sub, code, code);
  return res.json({ channels });
});

router.post('/statuses', (req, res) => {
  const kind = req.body.kind;
  if (!['text', 'image'].includes(kind)) {
    return res.status(400).json({ error: 'Status kind must be text or image' });
  }
  if (kind === 'text' && !String(req.body.content || '').trim()) {
    return res.status(400).json({ error: 'Status text is required' });
  }
  if (kind === 'image' && !req.body.mediaId) {
    return res.status(400).json({ error: 'Image media is required' });
  }
  if (kind === 'image' && !db.prepare(
    `SELECT 1 FROM media_keys WHERE media_id=? AND recipient_id=?`,
  ).get(req.body.mediaId, req.user.sub)) {
    return res.status(400).json({ error: 'Status media is not available to this user' });
  }
  const id = `s_${crypto.randomUUID()}`;
  const expiresAt = new Date(Date.now() + 24 * 60 * 60 * 1000).toISOString();
  db.prepare(
    `INSERT INTO statuses (id,user_id,kind,content,media_id,expires_at)
     VALUES (?,?,?,?,?,?)`,
  ).run(
    id,
    req.user.sub,
    kind,
    req.body.content ? String(req.body.content).slice(0, 500) : null,
    req.body.mediaId || null,
    expiresAt,
  );
  return res.status(201).json({ id, expiresAt });
});

router.get('/statuses', (req, res) => {
  db.prepare('DELETE FROM statuses WHERE expires_at < ?')
    .run(new Date().toISOString());
  const statuses = db.prepare(
    `SELECT s.id,s.user_id,s.kind,s.content,s.media_id,s.expires_at,
            COUNT(v.viewer_id) AS view_count
     FROM statuses s
     JOIN users u ON u.id=s.user_id
     LEFT JOIN status_views v ON v.status_id=s.id
     WHERE s.expires_at>=?
       AND (
         s.user_id=? OR u.status_privacy='everyone' OR (
           u.status_privacy='contacts' AND EXISTS (
             SELECT 1 FROM chat_members owner
             JOIN chat_members viewer ON viewer.chat_id=owner.chat_id
             JOIN chats c ON c.id=owner.chat_id
             WHERE c.type='direct'
               AND owner.user_id=s.user_id AND viewer.user_id=?
           )
         )
       )
       AND NOT EXISTS (
         SELECT 1 FROM blocks b
         WHERE (b.blocker_id=? AND b.blocked_id=s.user_id)
            OR (b.blocker_id=s.user_id AND b.blocked_id=?)
       )
     GROUP BY s.id ORDER BY s.created_at DESC`,
  ).all(
    new Date().toISOString(),
    req.user.sub,
    req.user.sub,
    req.user.sub,
    req.user.sub,
  );
  return res.json({ statuses });
});

router.post('/statuses/:id/view', (req, res) => {
  const status = db.prepare(
    `SELECT s.user_id,u.status_privacy FROM statuses s
     JOIN users u ON u.id=s.user_id
     WHERE s.id=? AND s.expires_at>=?`,
  ).get(req.params.id, new Date().toISOString());
  if (!status || status.user_id === req.user.sub) {
    return res.status(404).json({ error: 'Status not found' });
  }
  const canView = status.status_privacy === 'everyone' ||
    (status.status_privacy === 'contacts' && db.prepare(
      `SELECT 1 FROM chat_members a
       JOIN chat_members b ON b.chat_id=a.chat_id
       JOIN chats c ON c.id=a.chat_id
       WHERE c.type='direct' AND a.user_id=? AND b.user_id=?`,
    ).get(status.user_id, req.user.sub));
  if (!canView || isBlockedBetween(status.user_id, req.user.sub)) {
    return res.status(404).json({ error: 'Status not found' });
  }
  db.prepare(
    `INSERT INTO status_views (status_id,viewer_id)
     VALUES (?,?) ON CONFLICT DO NOTHING`,
  ).run(req.params.id, req.user.sub);
  return res.json({ success: true });
});

router.get('/statuses/:id/viewers', (req, res) => {
  const status = db.prepare(
    'SELECT user_id FROM statuses WHERE id=? AND expires_at>=?',
  ).get(req.params.id, new Date().toISOString());
  if (!status || status.user_id !== req.user.sub) {
    return res.status(404).json({ error: 'Status not found' });
  }
  const viewers = db.prepare(
    `SELECT viewer_id,viewed_at FROM status_views
     WHERE status_id=? ORDER BY viewed_at`,
  ).all(req.params.id);
  return res.json({ viewers });
});
router.get('/blocks', (req, res) => {
  const blocks = db.prepare(
    `SELECT u.id AS userId,u.display_name AS displayName,u.phone_number AS phoneNumber
     FROM blocks b JOIN users u ON u.id=b.blocked_id
     WHERE b.blocker_id=? ORDER BY b.created_at DESC`,
  ).all(req.user.sub);
  return res.json({ blocks });
});

router.post('/blocks/:userId', (req, res) => {
  if (req.params.userId === req.user.sub ||
      !db.prepare('SELECT 1 FROM users WHERE id=?').get(req.params.userId)) {
    return res.status(400).json({ error: 'Invalid user to block' });
  }
  db.prepare(
    `INSERT INTO blocks (blocker_id,blocked_id)
     VALUES (?,?) ON CONFLICT DO NOTHING`,
  ).run(req.user.sub, req.params.userId);
  return res.json({ success: true });
});

router.delete('/blocks/:userId', (req, res) => {
  db.prepare('DELETE FROM blocks WHERE blocker_id=? AND blocked_id=?')
    .run(req.user.sub, req.params.userId);
  return res.json({ success: true });
});

router.post('/reports', (req, res) => {
  const id = `r_${crypto.randomUUID()}`;
  db.prepare(
    `INSERT INTO reports (id,reporter_id,reported_user_id,chat_id,reason,details)
     VALUES (?,?,?,?,?,?)`,
  ).run(
    id,
    req.user.sub,
    req.body.userId || null,
    req.body.chatId || null,
    String(req.body.reason || 'other').slice(0, 80),
    req.body.details ? String(req.body.details).slice(0, 500) : null,
  );
  return res.status(201).json({ id });
});

router.get('/privacy', (req, res) => {
  const settings = db.prepare(
    `SELECT last_seen_privacy,profile_photo_privacy,status_privacy,
            read_receipts_enabled
     FROM users WHERE id=?`,
  ).get(req.user.sub);
  return res.json({
    lastSeen: settings.last_seen_privacy,
    profilePhoto: settings.profile_photo_privacy,
    status: settings.status_privacy,
    readReceipts: settings.read_receipts_enabled === 1,
  });
});

router.post('/privacy', (req, res) => {
  const allowed = ['everyone', 'contacts', 'nobody'];
  const lastSeen = req.body.lastSeen || 'everyone';
  const profilePhoto = req.body.profilePhoto || 'everyone';
  const status = req.body.status || 'contacts';
  if (![lastSeen, profilePhoto, status].every((value) => allowed.includes(value))) {
    return res.status(400).json({ error: 'Invalid privacy setting' });
  }
  db.prepare(
    `UPDATE users SET last_seen_privacy=?,profile_photo_privacy=?,
     status_privacy=?,read_receipts_enabled=? WHERE id=?`,
  ).run(
    lastSeen,
    profilePhoto,
    status,
    req.body.readReceipts === false ? 0 : 1,
    req.user.sub,
  );
  return res.json({ success: true });
});

router.post('/bots', (req, res) => {
  const botId = `b_${crypto.randomUUID()}`;
  const token = crypto.randomBytes(24).toString('hex');
  db.prepare(
    `INSERT INTO users (id,phone_number,display_name,is_bot)
     VALUES (?,?,?,1)`,
  ).run(botId, `bot_${botId}`, req.body.name || 'Echo Bot');
  db.prepare(
    `INSERT INTO bots (user_id,token_hash,commands)
     VALUES (?,?,?)`,
  ).run(
    botId,
    crypto.createHash('sha256').update(token).digest('hex'),
    JSON.stringify(req.body.commands || { start: 'Welcome', echo: 'Echo text' }),
  );
  return res.status(201).json({ botId, token });
});

function botWebhook(req, res) {
  const bot = db.prepare(
    `SELECT user_id FROM bots WHERE token_hash=?`,
  ).get(crypto.createHash('sha256').update(String(req.body.token || '')).digest('hex'));
  if (!bot) return res.status(401).json({ error: 'Invalid bot token' });
  const botIsMember = db.prepare(
    'SELECT 1 FROM chat_members WHERE chat_id=? AND user_id=?',
  ).get(req.body.chatId, bot.user_id);
  if (!botIsMember) return res.status(403).json({ error: 'Bot is not in this chat' });
  const eventType = String(req.body.eventType || 'message').slice(0, 40);
  const payload = req.body.payload && typeof req.body.payload === 'object'
    ? req.body.payload
    : {};
  const text = typeof payload.text === 'string' ? payload.text.trim() : '';
  let response = null;
  let inlineKeyboard = [];
  if (eventType === 'message' && /^\/start(?:\s|$)/.test(text)) {
    response = 'Welcome to the LOPUTH echo bot. Send /echo followed by text.';
    inlineKeyboard = [[{ id: 'echo', text: 'Try /echo' }]];
  } else if (eventType === 'message' && text.startsWith('/echo ')) {
    response = text.slice(6).trim().slice(0, 2000);
  }
  const eventId = `e_${crypto.randomUUID()}`;
  db.prepare(
    `INSERT INTO bot_events (id,bot_user_id,chat_id,event_type,payload)
     VALUES (?,?,?,?,?)`,
  ).run(
    eventId,
    bot.user_id,
    req.body.chatId,
    eventType,
    JSON.stringify({ ...payload, response, inlineKeyboard }),
  );
  req.app.locals.broadcastChatEvent?.(req.body.chatId, {
    chatId: req.body.chatId,
    type: 'bot_response',
    botId: bot.user_id,
    eventId,
    response,
    inlineKeyboard,
  }, bot.user_id);
  return res.json({ success: true, eventId, response, inlineKeyboard });
}

router.post('/bots/:id/button', (req, res) => {
  if (!requireMember(req, res, req.body.chatId)) return;
  const botIsMember = db.prepare(
    `SELECT 1 FROM bots b JOIN chat_members cm ON cm.user_id=b.user_id
     WHERE b.user_id=? AND cm.chat_id=? AND b.enabled=1`,
  ).get(req.params.id, req.body.chatId);
  if (!botIsMember) return res.status(404).json({ error: 'Bot not found in chat' });
  const eventId = `e_${crypto.randomUUID()}`;
  db.prepare(
    `INSERT INTO bot_events (id,bot_user_id,chat_id,event_type,payload)
     VALUES (?,?,?,?,?)`,
  ).run(
    eventId,
    req.params.id,
    req.body.chatId,
    'button',
    JSON.stringify({ buttonId: req.body.buttonId }),
  );
  return res.json({ success: true, eventId });
});

router.post('/payments/request', (req, res) => {
  if (process.env.PAYMENTS_ENABLED !== 'true') {
    return res.status(503).json({ error: 'Payments are disabled' });
  }
  const provider = req.body.provider;
  if (!['mtn', 'airtel'].includes(provider)) {
    return res.status(400).json({ error: 'Unsupported provider' });
  }
  const amountMinor = Number(req.body.amountMinor);
  if (!Number.isSafeInteger(amountMinor) || amountMinor <= 0) {
    return res.status(400).json({ error: 'Amount must be a positive integer' });
  }
  const member = requireMember(req, res, req.body.chatId);
  if (!member) return;
  const recipient = db.prepare(
    'SELECT 1 FROM chat_members WHERE chat_id=? AND user_id=?',
  ).get(req.body.chatId, req.body.recipientId);
  if (!recipient || req.body.recipientId === req.user.sub) {
    return res.status(400).json({ error: 'Recipient must be another chat member' });
  }
  if (isDirectChatBlocked(req.body.chatId, req.user.sub)) {
    return res.status(404).json({ error: 'Chat not found' });
  }
  if (req.body.currency && req.body.currency !== 'UGX') {
    return res.status(400).json({ error: 'Only UGX is supported' });
  }
  const id = `p_${crypto.randomUUID()}`;
  db.prepare(
    `INSERT INTO payment_requests
     (id,chat_id,sender_id,recipient_id,provider,amount_minor,currency)
     VALUES (?,?,?,?,?,?,?)`,
  ).run(
    id,
    req.body.chatId,
    req.user.sub,
    req.body.recipientId,
    provider,
    amountMinor,
    req.body.currency || 'UGX',
  );
  return res.status(201).json({
    id,
    status: 'pending',
    provider,
    adapter: 'stub',
  });
});

router.post('/calls/log', (req, res) => {
  if (!requireMember(req, res, req.body.chatId)) return;
  if (!['voice', 'video'].includes(req.body.kind)) {
    return res.status(400).json({ error: 'Call kind must be voice or video' });
  }
  const id = `c_${crypto.randomUUID()}`;
  db.prepare(
    `INSERT INTO messages
     (id,chat_id,sender_id,ciphertext,nonce,mac,metadata,client_timestamp,
      kind,call_log)
     VALUES (?,?,?,?,?,?,?,?,?,?)`,
  ).run(
    id,
    req.body.chatId,
    req.user.sub,
    '',
    '',
    '',
    '{}',
    new Date().toISOString(),
    'call',
    JSON.stringify(req.body),
  );
  return res.status(201).json({ id });
});

module.exports = router;
