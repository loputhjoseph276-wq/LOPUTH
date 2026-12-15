const express = require('express');
const jwt = require('jsonwebtoken');
const twilio = require('twilio');
const rateLimit = require('express-rate-limit');
const db = require('../db/db');
const authenticate = require('../middleware/auth');

const router = express.Router();

function twilioClient() {
  if (
    !process.env.TWILIO_ACCOUNT_SID ||
    !process.env.TWILIO_AUTH_TOKEN ||
    !process.env.TWILIO_VERIFY_SERVICE_SID
  ) {
    throw new Error('Twilio environment variables are not configured');
  }
  return twilio(
    process.env.TWILIO_ACCOUNT_SID,
    process.env.TWILIO_AUTH_TOKEN,
  );
}

const otpLimiter = rateLimit({
  windowMs: 15 * 60 * 1000,
  limit: 5,
  standardHeaders: 'draft-8',
  legacyHeaders: false,
  message: { error: 'Too many verification attempts. Try again later.' },
});

const resendLimiter = rateLimit({
  windowMs: 60 * 1000,
  limit: 1,
  standardHeaders: 'draft-8',
  legacyHeaders: false,
  message: { error: 'Wait one minute before requesting another code.' },
});

router.post('/send-code', resendLimiter, otpLimiter, async (req, res, next) => {
  const phoneNumber = String(req.body.phoneNumber || '').trim();
  if (!/^\+[1-9]\d{7,14}$/.test(phoneNumber)) {
    return res.status(400).json({ error: 'Use an E.164 phone number' });
  }

  try {
    await twilioClient().verify.v2
      .services(process.env.TWILIO_VERIFY_SERVICE_SID)
      .verifications.create({ to: phoneNumber, channel: 'sms' });
    return res.status(202).json({ success: true });
  } catch (error) {
    return next(error);
  }
});

router.post('/verify-code', otpLimiter, async (req, res, next) => {
  const phoneNumber = String(req.body.phoneNumber || '').trim();
  const code = String(req.body.code || '').trim();

  if (!/^\+[1-9]\d{7,14}$/.test(phoneNumber) || !/^\d{4,8}$/.test(code)) {
    return res.status(400).json({ error: 'Invalid phone number or code' });
  }

  try {
    const check = await twilioClient().verify.v2
      .services(process.env.TWILIO_VERIFY_SERVICE_SID)
      .verificationChecks.create({ to: phoneNumber, code });

    if (check.status !== 'approved') {
      return res.status(401).json({ error: 'Invalid verification code' });
    }

    const userId = `u_${Buffer.from(phoneNumber).toString('base64url')}`;
    db.prepare(
      'INSERT INTO users (id, phone_number) VALUES (?, ?) ON CONFLICT(phone_number) DO UPDATE SET phone_number = excluded.phone_number',
    ).run(userId, phoneNumber);

    const token = jwt.sign(
      { sub: userId, phoneNumber },
      process.env.JWT_SECRET,
      { expiresIn: '7d' },
    );
    return res.json({ token, userId });
  } catch (error) {
    return next(error);
  }
});

router.post('/register-key', authenticate, (req, res) => {
  const publicKey = String(req.body.publicKey || '');
  if (!publicKey || publicKey.length > 128) {
    return res.status(400).json({ error: 'Invalid X25519 public key' });
  }

  db.prepare('UPDATE users SET public_key = ? WHERE id = ?')
    .run(publicKey, req.user.sub);
  return res.json({ success: true });
});

module.exports = router;
