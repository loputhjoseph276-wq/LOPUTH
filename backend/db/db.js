const fs = require('fs');
const path = require('path');
const Database = require('better-sqlite3');

const databasePath = process.env.DATABASE_PATH || './data/loputh.sqlite';
const resolvedPath = path.resolve(databasePath);
fs.mkdirSync(path.dirname(resolvedPath), { recursive: true });

const db = new Database(resolvedPath);
db.pragma('journal_mode = WAL');
db.pragma('foreign_keys = ON');

const schema = fs.readFileSync(path.join(__dirname, 'init.sql'), 'utf8');
db.exec(schema);
const migration = fs.readFileSync(
  path.join(__dirname, 'migrations', '001_loputh_features.sql'),
  'utf8',
);
db.exec(migration);

const userColumns = db.prepare('PRAGMA table_info(users)').all();
const userAdditions = {
  last_seen: 'TEXT',
  username: 'TEXT',
  display_name: 'TEXT',
  about: 'TEXT',
  profile_photo_media_id: 'TEXT',
  is_bot: 'INTEGER NOT NULL DEFAULT 0',
  last_seen_privacy: "TEXT NOT NULL DEFAULT 'everyone'",
  profile_photo_privacy: "TEXT NOT NULL DEFAULT 'everyone'",
  status_privacy: "TEXT NOT NULL DEFAULT 'contacts'",
  read_receipts_enabled: 'INTEGER NOT NULL DEFAULT 1',
};
for (const [name, type] of Object.entries(userAdditions)) {
  if (!userColumns.some((column) => column.name === name)) {
    db.exec(`ALTER TABLE users ADD COLUMN ${name} ${type}`);
  }
}

const chatColumns = db.prepare('PRAGMA table_info(chats)').all();
const chatAdditions = {
  type: "TEXT NOT NULL DEFAULT 'direct'",
  membership_version: 'INTEGER NOT NULL DEFAULT 0',
  title: 'TEXT',
  avatar_media_id: 'TEXT',
  invite_code: 'TEXT',
  archived: 'INTEGER NOT NULL DEFAULT 0',
  muted_until: 'TEXT',
  disappearing_seconds: 'INTEGER NOT NULL DEFAULT 0',
  wallpaper: 'TEXT',
  draft: 'TEXT',
  unread_count: 'INTEGER NOT NULL DEFAULT 0',
};
for (const [name, type] of Object.entries(chatAdditions)) {
  if (!chatColumns.some((column) => column.name === name)) {
    db.exec(`ALTER TABLE chats ADD COLUMN ${name} ${type}`);
  }
}

const senderKeyColumns = db.prepare('PRAGMA table_info(sender_keys)').all();
if (!senderKeyColumns.some((column) => column.name === 'membership_version')) {
  db.exec(
    'ALTER TABLE sender_keys ADD COLUMN membership_version INTEGER NOT NULL DEFAULT 0',
  );
}

const memberColumns = db.prepare('PRAGMA table_info(chat_members)').all();
const memberAdditions = {
  role: "TEXT NOT NULL DEFAULT 'member'",
  joined_at: "TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ','now'))",
  muted_until: 'TEXT',
  unread_count: 'INTEGER NOT NULL DEFAULT 0',
};
for (const [name, type] of Object.entries(memberAdditions)) {
  if (!memberColumns.some((column) => column.name === name)) {
    db.exec(`ALTER TABLE chat_members ADD COLUMN ${name} ${type}`);
  }
}

const messageColumns = db.prepare('PRAGMA table_info(messages)').all();
const messageAdditions = {
  reply_to_message_id: 'TEXT',
  edited_at: 'TEXT',
  deleted_for_everyone_at: 'TEXT',
  forwarded_from: 'TEXT',
  kind: "TEXT NOT NULL DEFAULT 'text'",
  media_id: 'TEXT',
  delivery_status: "TEXT NOT NULL DEFAULT 'sent'",
  call_log: 'TEXT',
  expires_at: 'TEXT',
};
for (const [name, type] of Object.entries(messageAdditions)) {
  if (!messageColumns.some((column) => column.name === name)) {
    db.exec(`ALTER TABLE messages ADD COLUMN ${name} ${type}`);
  }
}

db.exec('CREATE UNIQUE INDEX IF NOT EXISTS users_username_unique ON users(username) WHERE username IS NOT NULL');
db.exec('CREATE UNIQUE INDEX IF NOT EXISTS chats_invite_code_unique ON chats(invite_code) WHERE invite_code IS NOT NULL');

const mediaColumns = db.prepare('PRAGMA table_info(media)').all();
for (const [name, type] of Object.entries({ nonce: 'TEXT', mac: 'TEXT' })) {
  if (!mediaColumns.some((column) => column.name === name)) {
    db.exec(`ALTER TABLE media ADD COLUMN ${name} ${type}`);
  }
}

const mediaKeyColumns = db.prepare('PRAGMA table_info(media_keys)').all();
if (!mediaKeyColumns.some((column) => column.name === 'ephemeral_public_key')) {
  db.exec('ALTER TABLE media_keys ADD COLUMN ephemeral_public_key TEXT');
}

module.exports = db;
