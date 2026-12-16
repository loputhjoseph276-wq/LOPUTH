const { WebSocketServer, WebSocket } = require('ws');
const jwt = require('jsonwebtoken');
const db = require('./db/db');

function setupWebSocket(server) {
    const wss = new WebSocketServer({
        server,
        path: '/ws',
        maxPayload: 64 * 1024,
    });
    const clients = new Map(); // userId -> Set<WebSocket>
    wss.on('error', (error) => {
        console.error('WebSocket server error', error);
    });

    function sendToUser(userId, payload) {
        clients.get(userId)?.forEach((socket) => {
            if (socket.readyState === WebSocket.OPEN) socket.send(payload);
        });
    }

    function broadcastPresence(userId, online) {
        const peers = db.prepare(
            `SELECT DISTINCT cm2.user_id FROM chat_members cm1
       JOIN chat_members cm2 ON cm2.chat_id = cm1.chat_id
       WHERE cm1.user_id = ?
         AND NOT EXISTS (
           SELECT 1 FROM blocks b
           WHERE (b.blocker_id=? AND b.blocked_id=cm2.user_id)
              OR (b.blocker_id=cm2.user_id AND b.blocked_id=?)
         )`,
        ).all(userId, userId, userId);
        const user = db.prepare(
            'SELECT last_seen,last_seen_privacy FROM users WHERE id = ?',
        ).get(userId);
        peers.forEach(({ user_id }) => {
            const isDirectContact = user_id === userId || Boolean(db.prepare(
                `SELECT 1 FROM chat_members own
                 JOIN chat_members peer ON peer.chat_id=own.chat_id
                 JOIN chats c ON c.id=own.chat_id
                 WHERE c.type='direct' AND own.user_id=? AND peer.user_id=?
                 LIMIT 1`,
            ).get(userId, user_id));
            const visibleLastSeen = user?.last_seen_privacy === 'everyone' ||
                (user?.last_seen_privacy === 'contacts' && isDirectContact)
                ? user.last_seen
                : null;
            sendToUser(user_id, JSON.stringify({
                type: 'presence',
                userId,
                online,
                lastSeen: visibleLastSeen,
            }));
        });
    }

    function chatMembers(chatId) {
        return db.prepare(
            'SELECT user_id FROM chat_members WHERE chat_id = ?',
        ).all(chatId);
    }

    function usersBlocked(firstUserId, secondUserId) {
        return Boolean(db.prepare(
            `SELECT 1 FROM blocks
             WHERE (blocker_id=? AND blocked_id=?)
                OR (blocker_id=? AND blocked_id=?)`,
        ).get(firstUserId, secondUserId, secondUserId, firstUserId));
    }

    function isDirectChatBlocked(chatId, currentUserId) {
        const chat = db.prepare('SELECT type FROM chats WHERE id=?').get(chatId);
        if (!chat || chat.type !== 'direct') return false;
        const peer = db.prepare(
            'SELECT user_id FROM chat_members WHERE chat_id=? AND user_id<>? LIMIT 1',
        ).get(chatId, currentUserId);
        return peer ? usersBlocked(currentUserId, peer.user_id) : false;
    }

    function broadcastChatEvent(chatId, event, excludeUserId) {
        const payload = JSON.stringify(event);
        chatMembers(chatId).forEach(({ user_id }) => {
            if (user_id !== excludeUserId) sendToUser(user_id, payload);
        });
    }

    wss.on('connection', (socket, request) => {
        let userId;
        try {
            const url = new URL(request.url, 'http://localhost');
            const token = url.searchParams.get('token');
            if (!token) throw new Error('no token');
            const payload = jwt.verify(token, process.env.JWT_SECRET);
            userId = payload.sub;
        } catch {
            socket.close(1008, 'Unauthorized');
            return;
        }

        const wasOffline = !clients.has(userId);
        if (wasOffline) clients.set(userId, new Set());
        clients.get(userId).add(socket);
        if (wasOffline) {
            db.prepare(
                `UPDATE users SET last_seen = ? WHERE id = ?`,
            ).run(null, userId);
            broadcastPresence(userId, true);
        }

        socket.isAlive = true;
        socket.on('pong', () => { socket.isAlive = true; });

        socket.on('message', (raw) => {
          try {
            let event;
            try {
                event = JSON.parse(raw.toString());
            } catch {
                socket.close(1003, 'Invalid event');
                return;
            }

            const type = event.type;
            if (type === 'typing') {
                const member = db.prepare(
                    'SELECT 1 FROM chat_members WHERE chat_id=? AND user_id=?',
                ).get(event.chatId, userId);
                if (!member || isDirectChatBlocked(event.chatId, userId)) return;
                broadcastChatEvent(event.chatId, {
                    type: 'typing',
                    chatId: event.chatId,
                    userId,
                    typing: event.typing === true,
                }, userId);
                return;
            }

            if (type === 'receipt') {
                const message = db.prepare(
                    'SELECT chat_id FROM messages WHERE id=?',
                ).get(event.messageId);
                if (!message) return;
                const member = db.prepare(
                    'SELECT 1 FROM chat_members WHERE chat_id=? AND user_id=?',
                ).get(message.chat_id, userId);
                if (!member || isDirectChatBlocked(message.chat_id, userId)) return;
                if (!['delivered', 'read'].includes(event.receipt)) return;
                if (event.receipt === 'read') {
                    const settings = db.prepare(
                        'SELECT read_receipts_enabled FROM users WHERE id=?',
                    ).get(userId);
                    if (settings?.read_receipts_enabled !== 1) return;
                }
                const receipt = event.receipt;
                db.prepare(
                    `INSERT INTO message_receipts (message_id,user_id,receipt)
                     VALUES (?,?,?) ON CONFLICT(message_id,user_id,receipt)
                     DO UPDATE SET updated_at=strftime('%Y-%m-%dT%H:%M:%fZ','now')`,
                ).run(event.messageId, userId, receipt);
                broadcastChatEvent(message.chat_id, {
                    type: 'receipt',
                    chatId: message.chat_id,
                    messageId: event.messageId,
                    userId,
                    receipt,
                }, userId);
                return;
            }

            if ([
                'call-offer', 'call-answer', 'ice-candidate', 'call-end',
            ].includes(type)) {
                const targetUserId = typeof event.targetUserId === 'string'
                    ? event.targetUserId
                    : '';
                if (!targetUserId || targetUserId === userId) return;
                const relationship = db.prepare(
                    `SELECT 1 FROM chat_members sender
                     JOIN chat_members target ON target.chat_id=sender.chat_id
                     JOIN chats c ON c.id=sender.chat_id
                     WHERE sender.user_id=? AND target.user_id=?
                       AND c.type='direct'
                     LIMIT 1`,
                ).get(userId, targetUserId);
                if (!relationship) return;
                if (usersBlocked(userId, targetUserId)) return;
                sendToUser(event.targetUserId, JSON.stringify({
                    ...event,
                    fromUserId: userId,
                }));
            }
          } catch (error) {
            console.error('WebSocket event handling failed', error);
            socket.close(1011, 'Event handling failed');
          }
        });

        socket.on('close', () => {
            try {
                clients.get(userId)?.delete(socket);
                if (clients.get(userId)?.size === 0) {
                    clients.delete(userId);
                    db.prepare(
                        `UPDATE users SET last_seen = ? WHERE id = ?`,
                    ).run(new Date().toISOString(), userId);
                    broadcastPresence(userId, false);
                }
            } catch (error) {
                console.error('WebSocket close cleanup failed', error);
            }
        });

        socket.on('error', (error) => {
            console.error('WebSocket client error', error);
        });
    });

    const heartbeat = setInterval(() => {
        wss.clients.forEach((socket) => {
            if (socket.isAlive === false) return socket.terminate();
            if (socket.readyState !== WebSocket.OPEN) return;
            socket.isAlive = false;
            socket.ping();
        });
    }, 30000);

    wss.on('close', () => clearInterval(heartbeat));

    function broadcastMessage(chatId, message) {
        const members = db.prepare(
            'SELECT user_id FROM chat_members WHERE chat_id = ?',
        ).all(chatId);
        const payload = JSON.stringify({ type: 'message', message });
        members.forEach(({ user_id }) => sendToUser(user_id, payload));
    }

    async function close() {
        clearInterval(heartbeat);
        for (const socket of wss.clients) socket.terminate();
        await new Promise((resolve) => wss.close(resolve));
    }

    return { wss, broadcastMessage, broadcastChatEvent, close };
}

module.exports = setupWebSocket;