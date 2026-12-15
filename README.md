# LOPUTH

LOPUTH is an offline-first, end-to-end encrypted social messaging app with a
Flutter client and a Node.js/SQLite backend.

## Project layout

```text
loputh/
├── backend/                 Node.js API, SQLite, Twilio, WebSocket
├── flutter/                 Flutter app source
├── .github/workflows/       Tagged release builds
└── README.md
```

## Backend setup

Requirements: Node.js 22 LTS.

```powershell
cd backend
Copy-Item .env.example .env
npm install
npm start
```

Set the following values in `backend/.env`:

- `JWT_SECRET`: a long random secret.
- `TWILIO_ACCOUNT_SID`, `TWILIO_AUTH_TOKEN`, and
  `TWILIO_VERIFY_SERVICE_SID`.
- `DATABASE_PATH`: defaults to `./data/loputh.sqlite`.
- `CLIENT_ORIGIN`: the Flutter web origin, or `*` for development.

Create a Twilio Verify service in the Twilio console, enable SMS, and copy its
Verify Service SID. The backend sends OTPs through Twilio Verify and never stores
verification codes.

The server exposes:

- `POST /auth/send-code`
- `POST /auth/verify-code`
- `POST /auth/register-key`
- `GET /api/contacts`
- `POST /api/chats`
- `GET /api/chats`
- `GET /api/chats/:chatId/messages`
- `POST /api/messages`
- `WS /ws?token=<jwt>`

SQLite stores ciphertext, nonce, MAC, metadata, and message timestamps. It does
not store plaintext message bodies.

## Architecture and sync strategy

- The Flutter Hive database is the local source of truth.
- Messages receive a client UUID. Reposting an identical UUID is idempotent on
  the server.
- A message is saved locally and queued before network delivery. The queue is
  flushed when connectivity returns.
- The server stores ciphertext and metadata only. It does not resolve
  plaintext conflicts.
- Server `created_at` provides the sync cursor. The client also preserves
  `client_timestamp` for stable ordering.
- A contact's public key is stored locally. A different server key triggers a
  warning before the user opens the chat.
- The long-term private key is in platform secure storage. Every message uses a
  fresh ephemeral X25519 key pair and a random AES-GCM nonce.

## Flutter setup

Requirements: Flutter 3.32.8 or newer on the stable channel.

```powershell
cd flutter
flutter pub get
flutter create --platforms=android,ios,windows,macos,linux .
flutter run
```

To use a backend other than `http://localhost:3000`:

```powershell
flutter run --dart-define=API_BASE_URL=https://api.example.com
```

The current release defaults to the Railway backend:

```text
https://loputh-backend-production-ad36b1a3.up.railway.app
```

Override both endpoints when building:

```powershell
flutter build apk --release `
  --dart-define=API_BASE_URL=https://api.example.com `
  --dart-define=WS_BASE_URL=wss://api.example.com/ws
```

The app uses X25519 ephemeral key exchange and AES-256-GCM. The recipient's
long-term X25519 public key is registered with the backend. Each message uses a
new ephemeral X25519 key pair and random AES-GCM nonce. The private key remains
in platform secure storage.

This implementation does not use a Double Ratchet. It provides per-message
ephemeral key exchange, but compromise of a retained long-term private key
can expose messages encrypted to that key. For high-risk deployments, rotate
the long-term key on a schedule and retain only the current private key; users
should also verify contact keys out of band. A full Double Ratchet is required
for ratchet-level forward secrecy and post-compromise recovery.

The local Hive database is the source of truth. Messages are saved locally
before network delivery. Pending messages are queued and flushed after
reconnection. The server is a ciphertext relay and sync layer.

## Platform run commands

```powershell
flutter run -d android
flutter run -d ios
flutter run -d windows
flutter run -d macos
flutter run -d linux
```

## Platform release commands

```powershell
flutter build apk --release
flutter build ipa --release
flutter build windows --release
flutter build macos --release
flutter build linux --release
```

An App Store IPA requires Apple signing certificates, provisioning, and a
bundle identifier. The GitHub Actions workflow creates an unsigned iOS IPA
artifact for build validation; use `flutter build ipa --release` on a signed
Mac for App Store or enterprise distribution.

## GitHub release

Initialize the repository and push it:

```powershell
git init
git add .
git commit -m "Initial LOPUTH project"
gh repo create loputh --public --source=. --push
```

Push a semantic version tag to run all platform builds:

```powershell
git tag v1.0.0
git push origin v1.0.0
```

The workflow builds Android, Windows, macOS, Linux, and iOS artifacts and
publishes them to the GitHub Release.

## End-to-end test checklist

1. Register a real phone number and receive a Twilio SMS.
2. Verify the code and confirm the X25519 public key is registered.
3. Start a chat, send a message, and confirm real-time delivery.
4. Disable network access, send a message, reconnect, and confirm queued sync.
5. Restart the app and confirm Hive message history remains.
6. Change a contact's public key and confirm the key-change warning.
