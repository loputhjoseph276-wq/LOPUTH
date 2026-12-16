require('dotenv').config();

const http = require('http');
const express = require('express');
const cors = require('cors');
const helmet = require('helmet');
const authRoutes = require('./routes/auth');
const apiRoutes = require('./routes/api');
const setupWebSocket = require('./websocket');

const app = express();
app.set('trust proxy', true);
if (!process.env.JWT_SECRET) {
    throw new Error('JWT_SECRET is required');
}
app.use(helmet());
app.use(cors({ origin: process.env.CLIENT_ORIGIN || '*' }));
app.use(express.json({ limit: '256kb' }));

app.get('/health', (_req, res) => res.json({ status: 'ok' }));
app.use('/auth', authRoutes);
app.use('/api', apiRoutes);

app.use((error, _req, res, _next) => {
    console.error(error);
    const status = error.status || 500;
    res.status(status).json({
        error: status === 500 ? 'Internal server error' : error.message,
    });
});

const server = http.createServer(app);
const websocket = setupWebSocket(server);
app.locals.broadcastMessage = websocket.broadcastMessage;
app.locals.broadcastChatEvent = websocket.broadcastChatEvent;
app.locals.webSocketServer = websocket.wss;

const port = Number(process.env.PORT || 3000);
if (require.main === module) {
    server.listen(port, () => {
        console.log(`LOPUTH backend listening on port ${port}`);
    });
}

module.exports = { app, server, websocket };