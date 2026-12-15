const { WebSocketServer, WebSocket } = require('ws');
const jwt = require('jsonwebtoken');
const db = require('./db/db');

function setupWebSocket(server) {
    const wss = new WebSocketServer({ server, path: '/ws' });
    const clients = new Map(); // userId -> Set<WebSocket>

    function sendToUser(userId, payload) {
        clients.get(userId)?.forEach((socket) => {
            if (socket.readyState === WebSocket.OPEN) socket.send(payload);
        });
    }

    function broadcastPresence(userId, online) {
        const peers = db.prepare(
            `SELECT DISTINCT cm2.user_id FROM chat_members cm1
       JOIN chat_members cm2 ON cm2.chat_id = cm1.chat_id
       WHERE cm1.user_id = ?`,
        ).all(userId);
        const lastSeen = db.prepare(
            'SELECT last_seen FROM users WHERE id = ?',
        ).get(userId)?.last_seen;
        const payload = JSON.stringify({
            type: 'presence',
            userId,
            online,
            lastSeen,
        });
        peers.forEach(({ user_id }) => sendToUser(user_id, payload));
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

        socket.on('close', () => {
            clients.get(userId)?.delete(socket);
            if (clients.get(userId)?.size === 0) {
                clients.delete(userId);
                db.prepare(
                    `UPDATE users SET last_seen = ? WHERE id = ?`,
                ).run(new Date().toISOString(), userId);
                broadcastPresence(userId, false);
            }
        });

        socket.on('error', () => {
            // swallow socket errors; close handler cleans up
        });
    });

    const heartbeat = setInterval(() => {
        wss.clients.forEach((socket) => {
            if (socket.isAlive === false) return socket.terminate();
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

    return { wss, broadcastMessage };
}

module.exports = setupWebSocket;