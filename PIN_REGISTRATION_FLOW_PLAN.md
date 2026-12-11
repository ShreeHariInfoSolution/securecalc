# Device Registration & Dynamic PIN Setup Implementation Plan
**Project:** SecureCalc (Android & iOS + Backend API)  
**Base API:** `https://synqerp.com/calculatorchat/api`  
**Core Goals:**
1. Eliminate the static `'1234'` PIN fallback after app uninstall/reinstall or on brand-new devices.
2. Require first-time PIN setup when a new `device_key` registers.
3. Redirect straight to `CalculatorPage` when a `device_key` is already registered (including after uninstall/reinstall).
4. Avoid calling the check-PIN / check-device API on every launch or every PIN attempt by caching a salted PIN hash locally.

---

## 1. Current Root Causes

1. **Hardcoded static default PIN (`'1234'`):**
   - `CalculatorLogic.secretPasscode` (`lib/src/features/calculator/domain/calculator_logic.dart`) defaults to `'1234'`.
   - `AppPreferences.init()` (`lib/src/core/config/app_preferences.dart`) reads `PREF_SECRET_PASSCODE` from `SharedPreferences`. When the app is uninstalled, `SharedPreferences` is wiped, causing `secretPasscode` to revert to `'1234'` on reinstall.
2. **PIN is stored locally only:**
   - `PersonalSettingsPage._savePasscode()` only persists the PIN in `SharedPreferences` and never syncs it to the server.
3. **No startup device check:**
   - `SynqChatApp` (`lib/src/app.dart`) always boots straight into `CalculatorPage`.
   - `ServerApiService.deviceLogin(deviceId)` is only called inside `VaultHomePage._checkAuth()` *after* the calculator has already been unlocked.
4. **Persistent `device_key` already exists natively:**
   - **Android** (`android/app/src/main/kotlin/com/shis/securecalc/MainActivity.kt` -> `getSystemDeviceId`): Uses Widevine `MediaDrm` hardware ID (fallback `ANDROID_ID`), which survives uninstall/reinstall.
   - **iOS** (`ios/Runner/AppDelegate.swift` -> `getSystemDeviceId`): Persists ID in iOS Keychain (`KeychainHelper`), which survives uninstall/reinstall.

---

## 2. Target End-to-End Flow

```text
App Launch
  │
  ▼
Check Local Cache (SharedPreferences):
  Is `PREF_DEVICE_REGISTERED == true` AND `PREF_PIN_HASH` & `PREF_PIN_SALT` present?
  │
  ├── YES (Normal returning launch)
  │     └──► Show CalculatorPage IMMEDIATELY (0 API calls, works 100% offline)
  │          User enters PIN ──► Verified locally via SHA-256(salt + input) == pin_hash
  │          ──► Unlocks VaultHomePage
  │
  └── NO (Fresh install OR after uninstall/reinstall)
        └──► Read persistent `device_key` via DeviceIdentityService.getDeviceId()
             Call ONCE: POST /auth/check-device { "device_key": "..." }
             │
             ├── CASE A: `is_registered == true` AND `has_pin == true` (Reinstall on registered device)
             │     ├── Backend returns: { is_registered: true, has_pin: true, pin_hash, pin_salt, duress_pin_hash?, token, user }
             │     ├── Frontend caches locally:
             │     │     - PREF_DEVICE_REGISTERED = true
             │     │     - PREF_PIN_HASH, PREF_PIN_SALT (+ PREF_DURESS_PIN_HASH if present)
             │     │     - PREF_HAS_CONSENTED = true
             │     │     - token & user via ServerApiService.saveSession(...)
             │     └──► Navigate directly to CalculatorPage
             │          (User unlocks using their previously set PIN; '1234' is NOT accepted)
             │
             └── CASE B: `is_registered == false` OR `has_pin == false` (New device or legacy device without PIN)
                   └──► Navigate to PinSetupPage (Create PIN + Confirm PIN + Privacy Consent)
                        User submits PIN
                        └──► Generate `pin_salt` (16-byte random hex) & `pin_hash = SHA256(pin_salt + ":" + pin)`
                             Call:
                             - POST /auth/device-register (if new device)
                             - PUT  /auth/pin (if existing device without PIN)
                             Backend persists `device_key`, `pin_hash`, `pin_salt` and returns `{ token, user, is_registered: true }`
                             Frontend caches locally:
                             - PREF_DEVICE_REGISTERED = true
                             - PREF_PIN_HASH, PREF_PIN_SALT
                             - PREF_HAS_CONSENTED = true
                             - token & user via ServerApiService.saveSession(...)
                             └──► Navigate to CalculatorPage
                                  (All future launches skip API & go straight to CalculatorPage)
```

### Why `pin_hash` + `pin_salt`?
- Plain-text PINs are **never stored** in the database or in `SharedPreferences`.
- After the single `POST /auth/check-device` call on fresh install/reinstall, the calculator verifies PIN entries **100% locally and offline** in < 1 ms without hitting the backend on every launch or every PIN entry.

---

## 3. Backend Implementation Plan

### 3.1 Database Schema Changes (`users` / `devices` table)
Add the following columns to the user/device table:

```sql
ALTER TABLE users
  ADD COLUMN pin_hash VARCHAR(128) NULL,
  ADD COLUMN pin_salt VARCHAR(64) NULL,
  ADD COLUMN duress_pin_hash VARCHAR(128) NULL,
  ADD COLUMN pin_updated_at TIMESTAMP NULL;
```

*(Ensure `device_key` has a unique index so one `device_key` maps deterministically to one primary device account.)*

### 3.2 API Endpoints

#### 1. `POST /auth/check-device` (Public, rate-limited)
Checks whether a `device_key` is already registered and whether it has a PIN configured.

- **Request:**
```json
{
  "device_key": "samsungsm-s918b_a1b2c3d4e5f6"
}
```
- **Response (`200 OK` — Device already registered with PIN):**
```json
{
  "status": 200,
  "data": {
    "is_registered": true,
    "has_pin": true,
    "pin_hash": "8f3c...a91e",
    "pin_salt": "4d9a...11f0",
    "duress_pin_hash": null,
    "token": "<jwt_access_token>",
    "user": {
      "id": 42,
      "name": "User #42"
    }
  }
}
```
- **Response (`200 OK` — New / unregistered device):**
```json
{
  "status": 200,
  "data": {
    "is_registered": false,
    "has_pin": false
  }
}
```
- **Response (`200 OK` — Legacy device without PIN):**
```json
{
  "status": 200,
  "data": {
    "is_registered": true,
    "has_pin": false,
    "token": "<jwt_access_token>",
    "user": { "id": 42, "name": "User #42" }
  }
}
```

#### 2. `POST /auth/device-register` (Public)
Registers a new `device_key` together with its initial PIN hash and salt.

- **Request:**
```json
{
  "device_key": "samsungsm-s918b_a1b2c3d4e5f6",
  "pin_hash": "8f3c...a91e",
  "pin_salt": "4d9a...11f0",
  "duress_pin_hash": null,
  "public_key": "<optional_e2e_public_key>"
}
```
- **Validation Rules:**
  - Reject with `400 Bad Request` if `device_key`, `pin_hash`, or `pin_salt` is missing/empty.
  - If `device_key` already exists **and** `pin_hash IS NOT NULL`, reject with `409 Conflict` (prevents unauthorized PIN overwrite).
- **Response (`201 Created` / `200 OK`):**
```json
{
  "status": 201,
  "data": {
    "is_registered": true,
    "token": "<jwt_access_token>",
    "user": {
      "id": 42,
      "name": "User #42"
    }
  }
}
```

#### 3. `PUT /auth/pin` (Authenticated — `Authorization: Bearer <token>`)
Updates the user's PIN when changed inside Vault Settings (or sets initial PIN for a legacy account where `pin_hash IS NULL`).

- **Request:**
```json
{
  "current_pin_hash": "<sha256(existing_salt:current_pin)>",
  "new_pin_hash": "<sha256(new_salt:new_pin)>",
  "new_pin_salt": "<new_16byte_hex_salt>"
}
```
- **Backend Logic:**
  - If `user.pin_hash` is already set, verify `current_pin_hash === user.pin_hash`. Return `401 Unauthorized` if invalid.
  - Update `pin_hash = new_pin_hash`, `pin_salt = new_pin_salt`, `pin_updated_at = NOW()`.
  - Return `200 OK`.

#### 4. `PUT /auth/duress-pin` (Authenticated — optional)
Updates `duress_pin_hash` after verifying `current_pin_hash` so the decoy PIN also persists across reinstalls.

#### 5. Update `POST /auth/swap-device`
When migrating `old_device_key` -> `new_device_key`:
- Transfer `pin_hash`, `pin_salt`, and `duress_pin_hash` from the old record to the new `device_key`.
- Return `pin_hash`, `pin_salt`, and `duress_pin_hash` in the `swap-device` response so the new device updates its local cache immediately.

#### 6. `DELETE /auth/account` (Authenticated)
When the user confirms **Delete Account**, delete or unbind the `device_key` and clear `pin_hash` / `pin_salt` on the server so the device is treated as new on next setup.

---

## 4. Frontend (Flutter) Implementation Plan

### 4.1 `lib/src/core/config/app_preferences.dart`
Add keys and helpers for registration & salted PIN verification (using `package:crypto` and `dart:math` `Random.secure()`):
- Keys:
  - `_keyDeviceRegistered = 'PREF_DEVICE_REGISTERED'`
  - `_keyPinHash = 'PREF_PIN_HASH'`
  - `_keyPinSalt = 'PREF_PIN_SALT'`
  - `_keyDuressPinHash = 'PREF_DURESS_PIN_HASH'`
- Methods:
  - `static bool isDeviceReadyLocally()` -> returns `true` only if `PREF_DEVICE_REGISTERED == true`, `PREF_PIN_HASH` is non-empty, and `PREF_PIN_SALT` is non-empty.
  - `static String generateSalt()` -> 16 cryptographically random bytes formatted as hex.
  - `static String hashPin(String pin, String salt)` -> `sha256.convert(utf8.encode('$salt:$pin')).toString()`.
  - `static Future<void> savePinCredentials({required String pinHash, required String pinSalt, String? duressPinHash, bool registered = true})`
  - `static bool verifyPin(String input)` -> hashes `input` with saved `PREF_PIN_SALT` and compares in constant time against `PREF_PIN_HASH`. Returns `false` if not initialized.
  - `static bool verifyDuressPin(String input)` -> verifies against `PREF_DURESS_PIN_HASH` (or legacy fallback only when configured).
  - `static Future<void> clearRegistrationAndPin()` -> used only on account deletion.

### 4.2 `lib/src/features/calculator/domain/calculator_logic.dart`
- **Remove the hardcoded `'1234'` default:** Change `secretPasscode` so it is no longer initialized to `'1234'`.
- Replace `if (secretPasscode.isNotEmpty && _displayValue == secretPasscode)` with `AppPreferences.verifyPin(_displayValue)`.
- If `!AppPreferences.isDeviceReadyLocally()`, `input()` must **never** return `CalculatorTrigger.vault`.
- Update `lib/src/features/chat/presentation/pages/conversation_list_page.dart` (locked chats search) to check `AppPreferences.verifyPin(cleanQuery)` instead of comparing against `CalculatorLogic.secretPasscode`.

### 4.3 `lib/src/features/calculator/presentation/pages/calculator_page.dart`
- Remove `onLongPress: _triggerSecretVaultTransition` on `CalculatorDisplay` so the vault cannot be opened without entering the registered PIN.

### 4.4 `lib/src/core/constants/api_constants.dart` & `lib/src/features/chat/domain/services/server_api_service.dart`
- Add endpoint constants:
  - `checkDevice = '/auth/check-device'`
  - `deviceRegister = '/auth/device-register'`
  - `updatePin = '/auth/pin'`
  - `updateDuressPin = '/auth/duress-pin'`
  - `deleteAccount = '/auth/account'`
- Add `DeviceCheckResult` model & methods to `ServerApiService`:
  - `Future<DeviceCheckResult> checkDevice(String deviceKey)`
  - `Future<AuthResponseModel> registerDeviceWithPin({required String deviceKey, required String pinHash, required String pinSalt})`
  - `Future<bool> updatePinOnServer({required String currentPinHash, required String newPinHash, required String newPinSalt})`
  - `Future<bool> deleteAccountOnServer()`
- Update `swapDevice(...)` to also save returned `pin_hash` and `pin_salt` to `AppPreferences`.

### 4.5 New Startup Gate & PIN Setup Screens
1. **Create `lib/src/features/auth/presentation/pages/device_bootstrap_page.dart`:**
   - Only shown when `AppPreferences.isDeviceReadyLocally()` is `false` (first install or reinstall).
   - Calls `DeviceIdentityService.instance.getDeviceId()` and `ServerApiService.instance.checkDevice(deviceId)`.
   - If `isRegistered && hasPin`:
     - Saves `pinHash`, `pinSalt`, `duressPinHash`, `PREF_DEVICE_REGISTERED = true`, `PREF_HAS_CONSENTED = true`, and session (`saveSession`).
     - Replaces route with `CalculatorPage()`.
   - If `!isRegistered || !hasPin`:
     - Navigates to `PinSetupPage(isExistingDeviceWithoutPin: isRegistered && !hasPin)`.
   - On network failure/timeout:
     - Shows a neutral retry UI (does **not** fall back to `'1234'`).
2. **Create `lib/src/features/auth/presentation/pages/pin_setup_page.dart`:**
   - Lets the user create a numeric PIN (4–8 digits) + Confirm PIN + Privacy Policy / Terms consent checkbox.
   - Validates: digits only, length >= 4, confirmation matches, not equal to duress PIN.
   - Generates `pinSalt`, computes `pinHash`, calls `registerDeviceWithPin` (or `updatePinOnServer` if `isExistingDeviceWithoutPin`), saves credentials locally, and replaces stack (`pushAndRemoveUntil`) with `CalculatorPage()`.
3. **Update `lib/src/app.dart` (`SynqChatApp`):**
   - Set `home: AppPreferences.isDeviceReadyLocally() ? const CalculatorPage() : const DeviceBootstrapPage()`.
   - Returning users open directly into `CalculatorPage` with zero network latency.

### 4.6 `lib/src/features/chat/presentation/pages/settings/personal_settings_page.dart`
- **`_savePasscode()`:**
  - Verify current PIN using `AppPreferences.verifyPin(currentPass)`.
  - Generate `newSalt` and `newHash`.
  - Call `ServerApiService.instance.updatePinOnServer(...)` **first**; on success, update `AppPreferences.savePinCredentials(...)`.
- **`_deleteAccount()`:**
  - Call `ServerApiService.instance.deleteAccountOnServer()`, clear session + local data + `AppPreferences.clearRegistrationAndPin()`, and route to `DeviceBootstrapPage` (which leads to `PinSetupPage`).
- Remove hardcoded `"Default: 1234"` / `"1234="` hint text across `PersonalSettingsPage`, `PrivacyConsentPage`, and `SecretSettingsPage`.

### 4.7 `lib/src/features/chat/domain/services/server_chat_manager.dart` (`logout()`)
- **Logout keeps device registration & PIN intact locally:** Clear `authToken`, socket session, local chat cache, and profile, while keeping `PREF_DEVICE_REGISTERED`, `PREF_PIN_HASH`, and `PREF_PIN_SALT` so the calculator still locks with the user's PIN and silently re-authenticates via `deviceLogin` inside `VaultHomePage._checkAuth()` when unlocked.

---

## 5. Verification Checklist
- [ ] **Fresh install (new `device_key`):** Calls `POST /auth/check-device` once -> shows `PinSetupPage` -> registers device & PIN -> opens `CalculatorPage`. `'1234'` does **not** unlock.
- [ ] **Normal subsequent app open:** `AppPreferences.isDeviceReadyLocally()` is `true` -> opens `CalculatorPage` directly with **0** `check-device` API calls.
- [ ] **Uninstall & reinstall on same device:** Same `device_key` -> `POST /auth/check-device` called once -> syncs `pin_hash` & `pin_salt` -> opens `CalculatorPage` directly -> unlocks with the user's **old** PIN (not `'1234'`).
- [ ] **Change PIN in Settings:** Updates both backend (`PUT /auth/pin`) and local `SharedPreferences` hash/salt. Uninstall & reinstall afterwards uses the updated PIN.
- [ ] **Offline normal open:** Works 100% offline because PIN verification is local.
- [ ] **Offline first install:** Shows retry prompt instead of bypassing PIN setup.
