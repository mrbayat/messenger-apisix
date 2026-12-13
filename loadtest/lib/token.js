// Mint HS256 access tokens for synthetic users.
// Only for non-production environments: it needs the mobile JWT secret.
import crypto from 'k6/crypto';
import encoding from 'k6/encoding';

const SECRET = __ENV.JWT_ACCESS_MOBILE_SECRET;
if (!SECRET) {
  throw new Error('JWT_ACCESS_MOBILE_SECRET is required (export it or pass -e)');
}

const b64 = (value) => encoding.b64encode(value, 'rawurl');

export function accessToken(userId, ttlSeconds = 3600) {
  const header = b64(JSON.stringify({ alg: 'HS256', typ: 'JWT' }));
  const payload = b64(
    JSON.stringify({
      key: 'access-mobile',
      userId,
      deviceId: `loadtest-${userId}`,
      platform: 'loadtest',
      role: 'user',
      exp: Math.floor(Date.now() / 1000) + ttlSeconds,
    }),
  );
  const signature = crypto.hmac('sha256', SECRET, `${header}.${payload}`, 'base64rawurl');
  return `${header}.${payload}.${signature}`;
}

// One stable synthetic user per VU, so per-user rate limits behave as they
// do for real clients instead of all VUs sharing one bucket.
export function vuUser(vu) {
  return `loadtest-user-${vu}`;
}
