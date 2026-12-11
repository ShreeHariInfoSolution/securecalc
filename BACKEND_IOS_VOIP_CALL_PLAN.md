# Backend Implementation Plan: iOS Killed & Background Voice/Video Calls (APNs VoIP Push)

**Project:** SecureCalc (`com.shis.securecalc`)  
**API Base:** `https://synqerp.com/calculatorchat/api`  
**Scope:** Backend changes required so incoming **Voice** and **Video** calls ring natively via iOS CallKit when the iOS app is **killed (terminated)**, **locked**, or **in the background**.

---

## 1. Why This Is Needed

- On **Android**, a high-priority Firebase (FCM) data message can wake a killed app and show the full-screen incoming call screen.
- On **iOS**, Apple **blocks** normal FCM notifications from waking a killed app to show CallKit.
- Apple **requires** a dedicated **APNs VoIP Push (`apns-push-type: voip`)** sent directly from your backend to Apple's APNs HTTP/2 servers using the device's **PushKit `voip_token`**.
- **No Firebase changes are required.** Your existing Firebase APNs key (`Calnox` / `73FPB2HPGF`) remains untouched for normal chat messages. VoIP pushes will use your separate `.p8` key (`AuthKey_N8R54775YN.p8`).

```
Caller App                  Backend (Socket + APNs HTTP/2)                  Callee iPhone (Killed / BG)
   │                                     │                                           │
   ├─ 1. Socket: call_invite ───────────►│ Create call row (call_id, status)         │
   │                                     ├─ 2a. Socket: incoming_call (if connected) │
   │                                     ├─ 2b. APNs HTTP/2 VoIP Push ──────────────►│ Apple PushKit wakes app
   │                                     │     (apns-push-type: voip)              │ Native CallKit rings!
   │                                     │                                           │
   │                                     │◄─ 3. Socket: call_ringing / call_accept ──┤ User taps Accept
   │◄─ 4. Socket: call_ringing/accepted ─┤                                           │ WebRTC connects
   │                                     │                                           │
   │   (If caller cancels before answer) │                                           │
   ├─ 5. Socket: call_cancel ───────────►├─ 6a. Socket: call_ended                   │
   │                                     ├─ 6b. Normal FCM (NOT VoIP push!):         │ CallKit stops ringing
   │                                     │     { type: "call_ended", call_id, ... }  │
```

---

## 2. Apple APNs Credentials & Config (`.env`)

Use the `.p8` file **`AuthKey_N8R54775YN.p8`** *(Team scoped — All topics — Sandbox & Production)*:

```env
APNS_KEY_PATH=/path/to/secure/keys/AuthKey_N8R54775YN.p8
APNS_KEY_ID=N8R54775YN
APNS_TEAM_ID=MRG558B6WM
APNS_VOIP_TOPIC=com.shis.securecalc.voip
```

### APNs Endpoints (Selected per device `apns_env`)
| `apns_env` value | When it happens | APNs HTTP/2 Host |
| :--- | :--- | :--- |
| `'sandbox'` | Xcode USB debug builds | `https://api.sandbox.push.apple.com` |
| `'production'` | TestFlight & App Store builds | `https://api.push.apple.com` |

> **Important:** A sandbox `voip_token` only works on `api.sandbox.push.apple.com`, and a production `voip_token` only works on `api.push.apple.com`. Sending to the wrong host returns `400 BadDeviceToken`. That is why storing `apns_env` per device is required.

---

## 3. Database Schema Changes (`devices` table)

Add two columns to your existing `devices` (or `user_devices`) table:

```sql
ALTER TABLE devices
  ADD COLUMN voip_token VARCHAR(255) NULL DEFAULT NULL,
  ADD COLUMN apns_env VARCHAR(20) NOT NULL DEFAULT 'production';

CREATE INDEX idx_devices_voip_token ON devices (voip_token);
```

---

## 4. API Endpoint Updates

### A. `POST /api/devices` (Register / Update Device Tokens)
The iOS app will send `voip_token` and `apns_env` along with the existing FCM `token`:

```json
{
  "token": "<fcm_token>",
  "voip_token": "<hex_pushkit_voip_token>",
  "apns_env": "sandbox",
  "platform": "ios",
  "sound": "sound_1.wav",
  "sound_key": "sound_1"
}
```

**Backend Rules:**
1. Accept optional `voip_token` (string) and `apns_env` (`"sandbox"` | `"production"`, default `"production"`).
2. Upsert the device row for `(user_id, token)` (or by `voip_token` if `token` is empty/delayed—an iOS device may get its `voip_token` slightly before or after its FCM `token`).
3. **Do NOT overwrite `voip_token` with `NULL`** if a later `POST /api/devices` call omits `voip_token` (for example, when the user changes their notification sound). Only update `voip_token` when a non-empty string is provided.
4. If the same `voip_token` was previously linked to another `user_id` (e.g., user switched accounts on the same iPhone), reassign or remove it from the old user so the old user's calls don't ring the new user.

### B. `DELETE /api/devices` (Logout)
Currently receives `{ "token": "<fcm_token>" }` (and the app may also send `"voip_token"`).
- Delete the matching device row (matching `token` OR `voip_token`) so logged-out users stop receiving VoIP calls immediately.

---

## 5. Sending Incoming Call VoIP Pushes (`call_invite`)

### When to Send
When a user emits `call_invite` (and the call status is not `'busy'`):
1. Always emit `incoming_call` over Socket.IO as you do today.
2. **For every iOS device belonging to the callee(s) with a non-empty `voip_token`, ALSO send the APNs VoIP push immediately** — even if the server thinks the callee's socket is still connected.
   - *Why?* When an iOS user minimizes the app or locks their screen, iOS suspends the socket without cleanly closing TCP right away, so the server may think the user is still "online" for 15–30 seconds.
   - The iOS app already deduplicates by `call_id` (if both Socket and PushKit deliver the same `call_id`, CallKit only rings once).

### Required HTTP/2 Request Format
- **Method:** `POST`
- **URL:** `https://<apns_host>/3/device/<voip_token>`
- **Headers:**
  ```
  authorization: bearer <ES256_JWT>
  apns-topic: com.shis.securecalc.voip
  apns-push-type: voip
  apns-priority: 10
  apns-expiration: <unix_timestamp_seconds_now + 45>
  content-type: application/json
  ```
  > Set `apns-expiration` to `now + 45` seconds so if the callee's iPhone was in Airplane Mode / off, it does not ring minutes later when they reconnect.

### Required JSON Body (Must Match App Parser)
```json
{
  "type": "incoming_call",
  "call_id": 12345,
  "chat_head_id": 42,
  "caller_id": 7,
  "caller_name": "Alex",
  "call_type": "video",
  "avatar": "https://synqerp.com/calculatorchat/uploads/avatars/7.jpg",
  "status": "ringing"
}
```

| Field | Type | Notes |
| :--- | :--- | :--- |
| `type` | string | Must be `"incoming_call"` |
| `call_id` | number | Integer call ID from DB |
| `chat_head_id` | number | Integer chat head ID |
| `caller_id` | number | Caller's user ID |
| `caller_name` | string | Caller display name shown on iPhone Lock Screen / CallKit |
| `call_type` | string | Must be `"voice"` or `"video"` |
| `avatar` | string | Optional caller avatar URL (pass `""` if none) |
| `status` | string | `"ringing"` |

---

## 6. CRITICAL Apple iOS 13+ Compliance Rules

> **WARNING — READ CAREFULLY:** Breaking Rule #1 will cause Apple iOS to terminate the app and permanently stop delivering VoIP pushes to that device.

1. **NEVER send `apns-push-type: voip` for `call_ended`, `call_cancel`, `missed`, `rejected`, or `busy`.**
   - Apple strictly enforces that **every single VoIP push** delivered to `PKPushRegistry` MUST trigger `CXProvider.reportNewIncomingCall`.
   - If the caller cancels or the call times out while ringing:
     - Emit `call_ended` over **Socket.IO** (once PushKit wakes the app, the app's background/main socket reconnects or stays open while CallKit rings), **AND**
     - Send a **standard FCM data push** (NOT an APNs VoIP push) with:
       ```json
       {
         "type": "call_ended",
         "call_id": "12345",
         "chat_head_id": "42",
         "status": "cancelled"
       }
       ```
       *(Use normal FCM `content_available: true` with priority high; values in FCM `data` must be strings.)*

2. **Cache the APNs JWT token for 45–50 minutes:**
   - Do **not** generate a brand-new JWT on every single push (Apple rejects with `429 TooManyProviderTokenUpdates`).
   - Do **not** keep a JWT past 60 minutes (Apple rejects with `403 ExpiredProviderToken`).
   - Caching for **45 minutes (2700 seconds)** is the sweet spot.

3. **Clean up invalid tokens on APNs error:**
   - If APNs responds **`410 Unregistered`** or **`400 BadDeviceToken`**:
     - Clear `voip_token = NULL` for that device row in DB (or if `400 BadDeviceToken` happened on `production` while testing, check `apns_env`).

---

## 7. Complete Node.js Reference Implementation

Uses Node's built-in `http2` and `crypto` modules (no extra npm packages needed):

```js
const http2 = require('http2');
const crypto = require('crypto');
const fs = require('fs');

const APNS_KEY = fs.readFileSync(process.env.APNS_KEY_PATH, 'utf8'); // AuthKey_N8R54775YN.p8
const APNS_KEY_ID = process.env.APNS_KEY_ID || 'N8R54775YN';
const APNS_TEAM_ID = process.env.APNS_TEAM_ID || 'MRG558B6WM';
const APNS_VOIP_TOPIC = process.env.APNS_VOIP_TOPIC || 'com.shis.securecalc.voip';

let cachedJwt = null;
let cachedJwtIssuedAt = 0;

function base64url(input) {
  return Buffer.from(input)
    .toString('base64')
    .replace(/=/g, '')
    .replace(/\+/g, '-')
    .replace(/\//g, '_');
}

function getApnsJwt() {
  const now = Math.floor(Date.now() / 1000);
  if (cachedJwt && now - cachedJwtIssuedAt < 2700) {
    return cachedJwt;
  }
  const header = base64url(JSON.stringify({ alg: 'ES256', kid: APNS_KEY_ID }));
  const claims = base64url(JSON.stringify({ iss: APNS_TEAM_ID, iat: now }));
  const unsigned = `${header}.${claims}`;

  const signer = crypto.createSign('SHA256');
  signer.update(unsigned);
  signer.end();

  // IMPORTANT: APNs ES256 requires IEEE P1363 raw (r || s) signature encoding
  const signature = signer.sign({ key: APNS_KEY, dsaEncoding: 'ieee-p1363' });
  cachedJwt = `${unsigned}.${base64url(signature)}`;
  cachedJwtIssuedAt = now;
  return cachedJwt;
}

/**
 * Send an APNs VoIP push for a NEW incoming call ONLY.
 * Never call this for call_ended / call_cancel.
 */
function sendIosVoipIncomingCall({ voipToken, apnsEnv = 'production', callPayload }) {
  return new Promise((resolve, reject) => {
    if (!voipToken) {
      return resolve({ skipped: true });
    }

    const host =
      apnsEnv === 'sandbox'
        ? 'https://api.sandbox.push.apple.com'
        : 'https://api.push.apple.com';

    const client = http2.connect(host);
    client.setTimeout(8000, () => {
      client.close();
      reject(new Error('APNs HTTP/2 connection timeout'));
    });
    client.on('error', (err) => {
      client.close();
      reject(err);
    });

    const expiration = Math.floor(Date.now() / 1000) + 45;
    const req = client.request({
      ':method': 'POST',
      ':path': `/3/device/${voipToken}`,
      authorization: `bearer ${getApnsJwt()}`,
      'apns-topic': APNS_VOIP_TOPIC,
      'apns-push-type': 'voip',
      'apns-priority': '10',
      'apns-expiration': String(expiration),
      'content-type': 'application/json',
    });

    let responseBody = '';
    let statusCode = 0;

    req.on('response', (headers) => {
      statusCode = Number(headers[':status'] || 0);
    });
    req.on('data', (chunk) => {
      responseBody += chunk.toString();
    });
    req.on('end', () => {
      client.close();
      let parsed = null;
      try {
        parsed = responseBody ? JSON.parse(responseBody) : null;
      } catch (_) {}
      resolve({ statusCode, body: parsed || responseBody });
    });
    req.on('error', (err) => {
      client.close();
      reject(err);
    });

    req.write(JSON.stringify(callPayload));
    req.end();
  });
}

module.exports = { sendIosVoipIncomingCall };
```

### Example Usage Inside `call_invite` Handler

```js
// After inserting call record and emitting socket 'incoming_call':
const iosDevices = await db.query(
  `SELECT id, voip_token, apns_env
   FROM devices
   WHERE user_id = ? AND platform = 'ios' AND voip_token IS NOT NULL AND voip_token != ''`,
  [calleeUserId]
);

for (const device of iosDevices) {
  try {
    const res = await sendIosVoipIncomingCall({
      voipToken: device.voip_token,
      apnsEnv: device.apns_env || 'production',
      callPayload: {
        type: 'incoming_call',
        call_id: call.id,
        chat_head_id: chatHeadId,
        caller_id: caller.id,
        caller_name: caller.name || 'Incoming Call',
        call_type: callType, // 'voice' or 'video'
        avatar: caller.avatar || '',
        status: 'ringing',
      },
    });

    if (res.statusCode === 410 || (res.statusCode === 400 && res.body?.reason === 'BadDeviceToken')) {
      // Token expired or invalid for environment — clear stale voip_token
      await db.query(`UPDATE devices SET voip_token = NULL WHERE id = ?`, [device.id]);
    }
  } catch (err) {
    console.error('[APNs VoIP] Failed to send:', err);
  }
}
```

---

## 8. Android Behavior (No Changes Needed)
- Keep sending Android incoming call pushes via **FCM** (`type: "incoming_call"`, `call_id`, `chat_head_id`, `caller_id`, `caller_name`, `call_type`) as you already do.
- For **iOS**, devices with `voip_token` receive the **APNs VoIP Push** above (do not also send an alert notification for `incoming_call` to iOS, otherwise the user gets a duplicate banner).

---

## 9. Verification Checklist for Backend Team

1. **`POST /api/devices`** logs `voip_token` and `apns_env` saved in DB for the test iPhone.
2. When calling that iPhone while app is **killed** (swiped away) or **screen locked**, backend logs **`statusCode: 200`** from APNs (`api.sandbox.push.apple.com` for Xcode debug, `api.push.apple.com` for TestFlight).
3. Test **Voice Call (`call_type: "voice"`)** and **Video Call (`call_type: "video"`)** in all 3 states:
   - App in foreground
   - App in background / screen locked
   - App force-killed (swiped up from app switcher)
4. Test **Caller cancels before callee answers** → Backend sends `call_ended` via Socket + normal FCM (NOT `apns-push-type: voip`), and CallKit stops ringing cleanly.
5. Test **Logout (`DELETE /api/devices`)** → `voip_token` is cleared so the logged-out device no longer rings.
