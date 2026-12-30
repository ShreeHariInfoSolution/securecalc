# Backend Plan: Zero-Lag Locked Chat PIN & Default Fake Empty Passcode (`4321`)

**Project:** SecureCalc (`com.shis.securecalc`)  
**API Base:** `https://synqerp.com/calculatorchat/api`  
**Scope:** Locked Chat PIN fast-path architecture + Default `4321` Fake Empty Vault Passcode (formerly Duress/Decoy) initialization & sync.

---

## Hashing Specification (Must Match Frontend `PinHashService`)
All PIN hashes on backend & frontend use the exact same salted SHA-256 format:
- **Salt:** 16 random bytes encoded as 32 lowercase hex characters (`pin_salt` / `lock_pin_salt`).
- **Hash:** `sha256(utf8("${salt}:${pin}"))` encoded as 64 lowercase hex characters.

---

## Part 1 — Fast, Zero-Lag Locked Chat Flow

### Problem Being Fixed
Currently:
1. Locking a second/third chat prompts for the PIN again and performs multiple blocking API calls (`GET /users/me/lock-pin/status` + `POST /chats/:id/lock`).
2. Typing digits in the search bar or opening Locked Chats fires `GET /users/me/lock-pin/status` + `GET /api/chats/locked` (requiring plaintext `x-pin`), making the UI feel laggy on every access.

### Target User Flow
1. **First time locking any chat (`is_lock_pin_set == false`):** User sets a 4–6 digit Locked Chat PIN, and the chat is locked immediately.
2. **Every subsequent chat lock (`is_lock_pin_set == true`):** User taps **Lock Chat** -> **no PIN prompt** -> chat locks immediately with one JWT-authenticated API call.
3. **Search bar reveal & accessing Locked Chats:** App verifies the entered PIN **locally in 0ms** against cached `lock_pin_hash` + `lock_pin_salt` (no API round-trip per keystroke or before opening the screen) and loads locked chats cleanly.

### 1.1 Database Changes (`users` table)
Add/update columns on `users`:
- `lock_pin_hash` (`VARCHAR(64) NULL`) — salted SHA-256 hash
- `lock_pin_salt` (`VARCHAR(32) NULL`) — 32-hex random salt
- `is_lock_pin_set` (`TINYINT(1) NOT NULL DEFAULT 0`) — `0` until user creates a custom Locked Chat PIN (`1` once set)
- Ensure composite index on chat lock table/column for fast locked-chat queries:
  `INDEX idx_user_locked_chats (user_id, is_locked, updated_at)`

### 1.2 Expose Lock PIN Hash & Status in Auth + Status APIs
Return the `lock_pin` status fields in:
- `GET /api/users/me/lock-pin/status`
- `POST /api/auth/check-device`
- `POST /api/auth/device-login`
- `POST /api/auth/swap-device`

**Response payload (`lock_pin` object or top-level fields on `/lock-pin/status`):**
```json
{
  "is_lock_pin_set": true,
  "is_default": false,
  "lock_pin_hash": "<64-char-hex-or-null>",
  "lock_pin_salt": "<32-char-hex-or-null>",
  "is_locked_out": false,
  "failed_attempts": 0,
  "locked_until": null,
  "retry_after_seconds": null
}
```
> **Notes:**
> - When not set yet: `is_lock_pin_set: false`, `is_default: true`, `lock_pin_hash: null`, `lock_pin_salt: null`.
> - Include `lock_pin: { ... }` inside `check-device`, `device-login`, and `swap-device` `data` so the client caches it right at launch/login without extra API calls.

### 1.3 `PUT /api/users/me/lock-pin` (Set or Change Locked Chat PIN)
- **Auth:** JWT Bearer token.
- **Request Body:** Support salted hash format (preferred) and legacy plaintext fallback:
  - Preferred:
    ```json
    {
      "new_pin_hash": "<64-char-hex>",
      "new_pin_salt": "<32-char-hex>",
      "current_pin_hash": "<64-char-hex-required-only-when-is_lock_pin_set_is_true>"
    }
    ```
  - Legacy fallback (if plaintext `new_pin` is sent): validate 4–6 digits, reject `'1234'`, generate `lock_pin_salt` + `lock_pin_hash` server-side.
- **Validation:**
  - If `is_lock_pin_set == true`, verify `current_pin_hash` (or `current_pin`) matches stored `lock_pin_hash` (return `401` on mismatch, `429` if rate-limited).
  - Reject `'1234'` (`sha256("${new_pin_salt}:1234") == new_pin_hash`).
- **Response (`200 OK`):**
  ```json
  {
    "success": true,
    "is_lock_pin_set": true,
    "is_default": false,
    "lock_pin_hash": "<64-char-hex>",
    "lock_pin_salt": "<32-char-hex>"
  }
  ```

### 1.4 `POST /api/users/me/lock-pin/reset` (Forgot PIN -> Reset via Main Vault Passcode)
- **Auth:** JWT Bearer token.
- **Request Body:** `{ "app_pin_hash": "<64-char-hex>" }`
- **Behavior:**
  - Verify `app_pin_hash` matches user's main `pin_hash`.
  - Set `lock_pin_hash = NULL`, `lock_pin_salt = NULL`, `is_lock_pin_set = 0`.
  - Return `200 OK` with `{ "is_lock_pin_set": false, "is_default": true, "lock_pin_hash": null, "lock_pin_salt": null }`.

### 1.5 `POST /api/chats/:chatId/lock` (One-Tap Lock — No PIN Required After Setup)
- **Auth:** JWT Bearer token.
- **Behavior:**
  - If `user.is_lock_pin_set == false`: return `400` `{ "code": "LOCK_PIN_NOT_SET", "message": "Please set a Locked Chat PIN first." }` (unless `new_pin_hash` + `new_pin_salt` is provided inline).
  - If `user.is_lock_pin_set == true`: **do NOT require `pin` in the request body.** Immediately mark the chat as locked for this user and return `200 OK`.
  - *(Optional backward compatibility)*: if a client sends `pin`, ignore or optionally validate it without breaking JWT-only requests.

### 1.6 `GET /api/chats/locked` & `POST /api/chats/:chatId/unlock` (No Blocking Plaintext `x-pin` Bottleneck)
- **Auth:** JWT Bearer token.
- **`GET /api/chats/locked?page=1&limit=20`:**
  - Authenticate via JWT Bearer token (optionally accept `x-pin-hash` header if provided, **do not require plaintext `x-pin`**).
  - Return paginated locked chats cleanly using the indexed query `(user_id, is_locked)`.
- **`POST /api/chats/:chatId/unlock`:**
  - Authenticate via JWT Bearer token (optionally accept `pin_hash` in body, **do not require plaintext `pin`** once user has already verified locally into the Locked Chats session).
- Keep `POST /api/users/me/lock-pin/verify` working (accepting `pin` or `pin_hash` with `401` / `429` throttling) as an optional endpoint.

---

## Part 2 — Default `4321` Fake Empty Vault Passcode (formerly Duress / Decoy)

### Target Behavior
- Every user starts with `4321` pre-configured as their **Fake Empty Vault Passcode** (`duress_pin_hash`).
- Entering `4321` (or their custom fake passcode) on the calculator opens the empty vault screen immediately without extra setup.
- Users can view in Settings that their fake empty passcode is `4321` and change it anytime.

### 2.1 Database Changes (`users` table)
- Keep `duress_pin_hash` (`VARCHAR(64) NULL`)
- Add `is_default_duress_pin` (`TINYINT(1) NOT NULL DEFAULT 1`) — `1` while the fake passcode is still `4321`, `0` once customized by the user.

### 2.2 Registration & Legacy PIN Setup
- **`POST /api/auth/device-register`** and **`PUT /api/auth/pin` (when `current_pin_hash` is null/empty):**
  - Reject `4321` as the main Vault PIN (`sha256("${pin_salt}:4321") == pin_hash` -> `400`: `"4321 is reserved as the default empty vault passcode. Please choose a different passcode."`).
  - If `duress_pin_hash` is not provided in the request body:
    - Compute `duress_pin_hash = sha256("${pin_salt}:4321")`.
    - Set `is_default_duress_pin = 1`.
  - If `duress_pin_hash` IS provided:
    - Store it and set `is_default_duress_pin = (duress_pin_hash === sha256("${pin_salt}:4321")) ? 1 : 0`.

### 2.3 One-Time Backfill Migration for Existing Users
Run a migration / script for existing accounts where `pin_hash IS NOT NULL` and `pin_salt IS NOT NULL`:
- If `duress_pin_hash IS NULL`:
  - Check `sha256("${pin_salt}:4321") !== pin_hash`.
  - If not colliding, set `duress_pin_hash = sha256("${pin_salt}:4321")` and `is_default_duress_pin = 1`.
- If `duress_pin_hash IS NOT NULL`:
  - Set `is_default_duress_pin = (duress_pin_hash === sha256("${pin_salt}:4321")) ? 1 : 0`.

### 2.4 Include `is_default_duress_pin` in Auth Responses
Return both `duress_pin_hash` and `is_default_duress_pin` (boolean) in:
- `POST /api/auth/check-device`
- `POST /api/auth/device-register`
- `POST /api/auth/device-login`
- `POST /api/auth/swap-device`
- `PUT /api/auth/pin`
- `PUT /api/auth/duress-pin`

### 2.5 Main PIN Change (`PUT /api/auth/pin`) & Fake PIN Change (`PUT /api/auth/duress-pin`)
- **`PUT /api/auth/pin`:**
  - Verify `current_pin_hash` against stored `pin_hash`.
  - Reject if `new_pin_hash === sha256("${new_pin_salt}:4321")` when keeping default fake passcode, or if `new_pin_hash === new_duress_pin_hash`.
  - Accept optional `new_duress_pin_hash`. If omitted and `is_default_duress_pin == 1`, **automatically recompute** `duress_pin_hash = sha256("${new_pin_salt}:4321")` so `4321` keeps working after salt rotation.
  - Return `{ "pin_hash", "pin_salt", "duress_pin_hash", "is_default_duress_pin" }`.
- **`PUT /api/auth/duress-pin`:**
  - Verify `current_pin_hash` matches main `pin_hash`.
  - Reject if `duress_pin_hash === pin_hash` (`400`: `"Fake empty passcode cannot be the same as your main passcode."`).
  - Save `duress_pin_hash`, update `is_default_duress_pin = (duress_pin_hash === sha256("${pin_salt}:4321"))`, and return:
    ```json
    {
      "success": true,
      "duress_pin_hash": "<64-char-hex>",
      "is_default_duress_pin": false
    }
    ```

---

## Summary Checklist for Backend Handover
Once implemented, please share confirmation on:
1. Exact field names returned in `check-device` / `device-login` / `lock-pin/status` (`lock_pin_hash`, `lock_pin_salt`, `is_lock_pin_set`, `is_default_duress_pin`).
2. Confirmation that `POST /api/chats/:chatId/lock`, `POST /api/chats/:chatId/unlock`, and `GET /api/chats/locked` work with JWT Bearer auth without requiring plaintext `pin` / `x-pin`.
3. Confirmation that existing & new users have `duress_pin_hash` initialized to salted `4321`.
