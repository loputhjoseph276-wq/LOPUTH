const express = require('express');
const crypto = require('crypto');
const db = require('../db/db');
const authenticate = require('../middleware/auth');

const router = express.Router();
router.use(authenticate);

router.get('/contacts', (req, res) => {
  const contacts = db.prepare(
    `SELECT id, phone_number, public_key, last_seen
     FROM users WHERE id != ? ORDER BY created_at`,
  ).all(req.user.sub);
  res.json({ contacts });
});

router.post('/chats', (req, res) => {
  const participantIds = Array.isArray(req.body.participantIds)
    ? req.body.participantIds.map(String)
    : [];
  const members = [...new Set([req.user.sub, ...participantIds])];
  if (members.length < 2) {
    return res.status(400).json({ error: 'At least one other participant is required' });
  }

  const existingUsers = db.prepare(
    `SELECT id FROM users WHERE id IN (${members.map(() => '?').join(',')})`,
  ).all(...members);
  if (existingUsers.length !== members.length) {
    return res.status(400).json({ error: 'Unknown participant' });
  }

  const requestedChatId = req.body.clientChatId
    ? String(req.body.clientChatId)
    : null;
  if (
    requestedChatId &&
    !/^c_[A-Za-z0-9_-]{8,80}$/.test(requestedChatId)
  ) {
    return res.status(400).json({ error: 'Invalid client chat ID' });
  }
  const chatId = requestedChatId || `c_${crypto.randomUUID()}`;
  const existing = db.prepare('SELECT id FROM chats WHERE id = ?').get(chatId);
  if (existing) {
    const existingMembers = db.prepare(
      'SELECT user_id FROM chat_members WHERE chat_id = ?',
    ).all(chatId);
    if (
      existingMembers.length === members.length &&
      members.every((userId) =>
        existingMembers.some((member) => member.user_id === userId),
      )
    ) {
      return res.status(200).json({ chatId, memberIds: members });
    }
    return res.status(409).json({ error: 'Chat ID already belongs to another chat' });
  }
  const transaction = db.transaction(() => {
    db.prepare('INSERT INTO chats (id) VALUES (?)').run(chatId);
    const addMember = db.prepare(
      'INSERT INTO chat_members (chat_id, user_id) VALUES (?, ?)',
    );
    members.forEach((userId) => addMember.run(chatId, userId));
  });
  transaction();

  return res.status(201).json({ chatId, memberIds: members });
});

router.get('/chats', (req, res) => {
  const chats = db.prepare(
    `SELECT c.id, c.created_at,
      json_group_array(cm.user_id) AS member_ids
     FROM chats c
     JOIN chat_members cm ON cm.chat_id = c.id
     WHERE c.id IN (
       SELECT chat_id FROM chat_members WHERE user_id = ?
     )
     GROUP BY c.id
     ORDER BY c.created_at DESC`,
  ).all(req.user.sub);
  res.json({
    chats: chats.map((chat) => ({
      ...chat,
      memberIds: JSON.parse(chat.member_ids),
    })),
  });
});

router.get('/chats/:chatId/messages', (req, res) => {
  const member = db.prepare(
    'SELECT 1 FROM chat_members WHERE chat_id = ? AND user_id = ?',
  ).get(req.params.chatId, req.user.sub);
  if (!member) {
    return res.status(404).json({ error: 'Chat not found' });
  }

  const messages = db.prepare(
    `SELECT id, chat_id, sender_id, ciphertext, nonce, mac, metadata,
            client_timestamp, created_at
     FROM messages
     WHERE chat_id = ?
       AND (? = '' OR created_at > ?)
     ORDER BY created_at ASC
     LIMIT 500`,
  ).all(req.params.chatId, String(req.query.after || ''), String(req.query.after || ''));
  res.json({ messages });
});

router.post('/messages', (req, res, next) => {
  const { chatId, id, ciphertext, nonce, mac, clientTimestamp, metadata } = req.body;
  if (!chatId || !id || !ciphertext || !nonce || !mac || !clientTimestamp) {
    return res.status(400).json({ error: 'Missing ciphertext message fields' });
  }

  const member = db.prepare(
    'SELECT 1 FROM chat_members WHERE chat_id = ? AND user_id = ?',
  ).get(chatId, req.user.sub);
  if (!member) {
    return res.status(404).json({ error: 'Chat not found' });
  }

  try {
    db.prepare(
      `INSERT INTO messages
       (id, chat_id, sender_id, ciphertext, nonce, mac, metadata, client_timestamp)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
    ).run(
      id,
      chatId,
      req.user.sub,
      ciphertext,
      nonce,
      mac,
      JSON.stringify(metadata || {}),
      clientTimestamp,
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
    });
    return res.status(201).json({ success: true });
  } catch (error) {
    if (error.code === 'SQLITE_CONSTRAINT_PRIMARYKEY') {
      return res.status(200).json({ success: true, duplicate: true });
    }
    return next(error);
  }
});

module.exports = router;
