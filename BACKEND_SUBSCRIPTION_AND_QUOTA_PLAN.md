# Backend Implementation Plan: Subscription Flag (`0`/`1`), 15-Minute Call Quota & Ad Config

**Project:** SecureCalc (`com.shis.securecalc`)  
**API Base:** `https://synqerp.com/calculatorchat/api`  
**Scope:** Backend database changes, REST APIs, Socket.IO real-time events, and server-side Voice/Video call quota enforcement.

> [!IMPORTANT]
> **Current Rollout Rule (IAP / Payment Gateway ON HOLD):**
> - Payment / In-App Purchase verification is **on hold for Phase 2**.
> - In **Phase 1 (implement now)**, every user has a simple `subscription` flag:
>   - `1` = **Pro / Unlimited** (Unlimited Voice & Video calls, **No Ads**)
>   - `0` = **Standard / Free** (**15 minutes = `900s` total Voice + Video call limit**, **Ads enabled** in messaging)
> - **CRITICAL DEFAULT:** All existing users and new signups MUST default to **`subscription = 1`** right now so existing live users are not disrupted.
> - We will manually flip specific test accounts from `1 -> 0` in the database (or via admin endpoint) to test the Free tier limits and Ads end-to-end.
> - When IAP / payment gateway is enabled later (Phase 2), only the signup default changes (`1 -> 0`) and purchase verification/webhooks flip `0 -> 1`.

---

## 1. Tier Rules Summary

| Field / Behavior | `subscription = 0` (Free / Standard) | `subscription = 1` (Pro — Current Default) |
| :--- | :--- | :--- |
| **Voice + Video Call Quota** | **15 minutes (`900 seconds`)** shared across voice + video calls | **Unlimited** (`call_used_seconds` not enforced / not incremented) |
| **New Outgoing Call at `0s` left** | **Blocked** (`402` / `CALL_QUOTA_EXCEEDED`) | Allowed |
| **Active Call Reaches `0s` left** | **Server force-ends call** (`call_ended`, `reason: "quota_exceeded"`) | Never cut off |
| **Messaging Ads Flag (`ads_enabled`)** | `true` (`1`) | `false` (`0`) |

---

## 2. Database Schema Changes (MySQL / PostgreSQL)

### A. Update `users` Table
Add entitlement and call quota columns directly to `users`:

```sql
ALTER TABLE users
  ADD COLUMN subscription TINYINT(1) NOT NULL DEFAULT 1, -- 1 = Pro (default now), 0 = Free/Standard
  ADD COLUMN subscription_source VARCHAR(32) NOT NULL DEFAULT 'default_pro', -- 'default_pro' | 'manual' | 'apple_iap' | 'google_iap'
  ADD COLUMN subscription_expires_at DATETIME NULL DEFAULT NULL,
  ADD COLUMN call_used_seconds INT NOT NULL DEFAULT 0,
  ADD COLUMN call_limit_seconds INT NOT NULL DEFAULT 900; -- 15 minutes = 900 seconds
```

- **Backfill / Existing Users:** Because `DEFAULT 1` is used, all existing rows automatically receive `subscription = 1` and `call_limit_seconds = 900`.
- **Manual Testing Query (Switch a test account to Free `0`):**
  ```sql
  UPDATE users
  SET subscription = 0,
      subscription_source = 'manual',
      call_used_seconds = 0,
      call_limit_seconds = 900
  WHERE id = <TEST_USER_ID>;
  ```

### B. *(Optional)* Call Quota Usage Safety Column on `calls` Table
If your `calls` table does not already persist `connected_at` (when the callee actually accepted and WebRTC/audio started) separately from `created_at` (ringing start):

```sql
ALTER TABLE calls
  ADD COLUMN connected_at DATETIME NULL DEFAULT NULL,
  ADD COLUMN end_reason VARCHAR(64) NULL DEFAULT NULL;
```
> **Important:** Only count **connected call duration** (`ended_at - connected_at`), **not** ringing/missed/rejected/cancelled time!

---

## 3. REST API Specifications

### A. Update Existing `GET /api/auth/me` (and Auth Login / Register Responses)
Include entitlement & call quota data inside the user object returned by `GET /api/auth/me` (and `login` / `register` / `verify` user payloads) so the app has the plan immediately upon login/unlock:

```json
{
  "success": true,
  "data": {
    "id": 42,
    "name": "John Doe",
    "phone": "+919876543210",
    "avatar": "https://...",
    "subscription": 0,
    "is_pro": false,
    "ads_enabled": true,
    "subscription_source": "manual",
    "subscription_expires_at": null,
    "call_quota": {
      "used_seconds": 300,
      "limit_seconds": 900,
      "remaining_seconds": 600
    },
    "ad_config": {
      "interstitial_message_threshold": 12,
      "interstitial_cooldown_seconds": 180,
      "banner_enabled": true
    }
  }
}
```

#### Server Calculation Rules
- `subscription`: integer `0` or `1`
- `is_pro`: `user.subscription === 1`
- `ads_enabled`: `user.subscription === 0`
- `remaining_seconds`:
  - If `subscription === 1`: return `null` (or `900` / unlimited indicator with `is_pro: true`)
  - If `subscription === 0`: `Math.max(0, user.call_limit_seconds - user.call_used_seconds)`
- `ad_config`: Server-configurable constants (can start via `.env` / config file) so ad frequency can be tuned without releasing a new app version.

---

### B. `GET /api/subscription/status`
**Auth:** Bearer token (`Authorization: Bearer <token>`)  
**Purpose:** Lightweight endpoint called by the Flutter client after a call ends, on socket reconnect, or when opening Vault Settings.

**Response (`200 OK`):**
```json
{
  "success": true,
  "data": {
    "subscription": 0,
    "is_pro": false,
    "ads_enabled": true,
    "subscription_source": "manual",
    "subscription_expires_at": null,
    "call_quota": {
      "used_seconds": 420,
      "limit_seconds": 900,
      "remaining_seconds": 480
    },
    "ad_config": {
      "interstitial_message_threshold": 12,
      "interstitial_cooldown_seconds": 180,
      "banner_enabled": true
    }
  }
}
```

---

### C. *(Recommended Internal Admin API)* `PATCH /api/admin/users/:userId/subscription`
**Auth:** Internal admin key / admin middleware (NOT accessible to normal users)  
**Purpose:** Easily switch any user between `0` and `1` (or reset their 15-minute call timer) during QA without running manual SQL.

**Request Body:**
```json
{
  "subscription": 0,
  "reset_call_quota": true
}
```
- Updates `users.subscription` (`0` or `1`), sets `subscription_source = 'manual'`, and if `reset_call_quota === true`, sets `call_used_seconds = 0`.
- Emits Socket.IO event `subscription_updated` to all active sockets of `userId`.

---

## 4. Socket.IO Real-Time Events & Call Quota Enforcement

> [!CAUTION]
> **Why Call Limits MUST Run on the Backend:**  
> iOS uses native **VoIP PushKit + CallKit** where calls can connect before Flutter UI opens, and client timers can be manipulated. All quota checks, active call timers, and `call_used_seconds` persistence must happen on the backend.

### Existing Socket Ack Format Expected by Flutter Client (`CallService._emit`)
The Flutter client expects every Socket.IO `emitWithAck` response to follow:
- **Success:** `{ "status": 200, "data": { ... } }`
- **Error (`status >= 400`):** `{ "status": 402, "code": "CALL_QUOTA_EXCEEDED", "message": "..." }`

---

### A. `call_invite` (Caller Initiates Voice or Video Call)
**Existing Payload:** `{ "chat_head_id": 10, "call_type": "voice" | "video" }`

**Add Before Creating Call / Sending VoIP or FCM Push:**
1. Fetch caller's `subscription`, `call_used_seconds`, `call_limit_seconds`.
2. If `caller.subscription === 0`:
   - `remaining = Math.max(0, caller.call_limit_seconds - caller.call_used_seconds)`
   - If `remaining <= 0`:
     - **Do NOT** insert a call record or send push notifications.
     - Return ack error:
       ```json
       {
         "status": 402,
         "code": "CALL_QUOTA_EXCEEDED",
         "message": "Your 15-minute free call limit has been reached.",
         "data": {
           "remaining_seconds": 0,
           "limit_seconds": 900
         }
       }
       ```
3. *(Optional — If you also want to block incoming calls to a `0s`-remaining Free callee)*:
   - Check `callee.subscription` & `callee` remaining seconds; if `0`, return `{ "status": 402, "code": "CALLEE_QUOTA_EXCEEDED", "message": "User is unavailable for calls" }` or `"busy"`.
   - *(Note: If only caller quota is enforced, leave callee unrestricted when a Pro user calls them.)*
4. If allowed, include caller's `remaining_seconds` in the `call_invite` success `data` (optional).

---

### B. `call_accept` (Callee Answers Call -> Call Becomes Connected)
**Existing Payload:** `{ "call_id": 123 }`

**Add to `call_accept` Handler:**
1. Set `calls.connected_at = NOW()` when transitioning the call to `active`.
2. Re-verify quota for `subscription === 0` participant(s) (in case two calls raced or quota just ran out):
   - Compute `remaining_seconds` for caller (if `caller.subscription === 0`).
   - If `remaining_seconds <= 0`, reject `call_accept` with `402 / CALL_QUOTA_EXCEEDED` and emit `call_ended` (`status: "ended"`, `reason: "quota_exceeded"`).
3. **Include Quota Info in `call_accepted` Event (sent to caller) and `call_accept` Ack (returned to callee):**
   ```json
   {
     "call_id": 123,
     "subscription": 0,
     "remaining_seconds": 480
   }
   ```
4. **Start Server-Side Auto-Cutoff Timer (for `subscription === 0`):**
   - Schedule an in-memory `setTimeout` (or Redis delayed job keyed by `call_id`) for `remaining_seconds * 1000` ms.
   - When the timer fires and `calls.status === 'active'`:
     1. Atomically mark call ended (`status = 'ended'`, `end_reason = 'quota_exceeded'`, `ended_at = NOW()`).
     2. Update user's quota: `UPDATE users SET call_used_seconds = call_limit_seconds WHERE id = ? AND subscription = 0`.
     3. Emit `call_ended` to **both** caller and callee:
        ```json
        {
          "call_id": 123,
          "chat_head_id": 10,
          "status": "ended",
          "reason": "quota_exceeded",
          "message": "15-minute free call limit reached",
          "ended_by": null
        }
        ```
     4. Emit `subscription_updated` to the Free user(s) with `remaining_seconds: 0`.
     5. Send VoIP/silent end-call cleanup push if needed so CallKit on iOS closes cleanly even if backgrounded.

---

### C. `call_end` / Socket Disconnect / Timeout Cleanup
**Existing Payload:** `{ "call_id": 123 }`

**Add to Call Finalization Logic (Idempotent — execute only once per `call_id`):**
1. Clear any active server-side cutoff timer for `call_id`.
2. If `calls.connected_at` is **NOT NULL** (the call actually connected):
   - Calculate connected duration:
     ```js
     const elapsedSeconds = Math.max(1, Math.ceil((endedAt - connectedAt) / 1000));
     ```
   - For the caller (and callee if enforcing callee quota) where `subscription === 0`:
     ```sql
     UPDATE users
     SET call_used_seconds = LEAST(call_limit_seconds, call_used_seconds + ?)
     WHERE id = ? AND subscription = 0;
     ```
   - Fetch updated quota and emit `subscription_updated` to that user's active socket(s).
3. If `calls.connected_at` IS NULL (call was `missed`, `rejected`, `cancelled`, or `busy`), **do NOT deduct any seconds**.

---

### D. New Socket Event Emitted to Client: `subscription_updated`
Whenever a user's `subscription` flips (`0 <-> 1`) or `call_used_seconds` changes after a call:

**Event Name:** `subscription_updated`  
**Target:** All sockets in `user_${userId}`  
**Payload:**
```json
{
  "subscription": 0,
  "is_pro": false,
  "ads_enabled": true,
  "call_quota": {
    "used_seconds": 720,
    "limit_seconds": 900,
    "remaining_seconds": 180
  }
}
```

---

## 5. Edge Cases Checklist for Backend Team

1. **Double Deduction Guard:** Make sure `call_end`, `disconnect`, and the auto-cutoff timer share a single idempotent `finalizeCall(callId)` transaction/lock (`WHERE status = 'active'`). Never deduct `elapsedSeconds` twice for the same call.
2. **Simultaneous / Multi-Device Safety:** Because quota lives on `users.call_used_seconds` in the DB and `call_invite` checks it before starting a call, logging into another device cannot bypass the 15-minute limit.
3. **Only Connected Time Counts:** Ringing (`call_invite` -> `call_ringing`), `busy`, `missed`, `rejected`, and `cancelled` calls must **never** reduce the 15-minute quota.
4. **Group vs 1-to-1 Calls:** If a call is started from any `chat_head_id`, enforce the quota based on `connected_at -> ended_at` on the active call session.
5. **1-Second Rounding Consistency:** Use `Math.ceil` or `Math.round` consistently and clamp with `LEAST(call_limit_seconds, ...)` so `used_seconds` never exceeds `900`.
6. **Backward Compatibility for Existing App Builds:** Since `GET /api/auth/me` only adds new keys (`subscription`, `is_pro`, `ads_enabled`, `call_quota`, `ad_config`) and all existing users default to `subscription = 1`, older app builds continue working with zero breakage.

---

## 6. Phase 2 Readiness (When IAP / Payment Gateway Is Added Later)

Once Phase 1 is live and tested, adding Apple IAP / Google Play Billing / Payment Gateway later will only require:
1. Changing the signup default for new users from `subscription = 1` -> `subscription = 0` (keeping existing users at `1` if grandfathered).
2. Adding `POST /api/subscription/verify` + `POST /api/webhooks/apple` + `POST /api/webhooks/google` to validate store receipts and update `users.subscription` (`0 <-> 1`) + emit `subscription_updated`.
3. Zero changes needed to `call_invite`, `call_accept`, `call_end`, or `GET /api/subscription/status`.
