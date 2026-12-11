# Subscription Flag (`0` / `1`), 15-Minute Call Limit & Ads Implementation Plan

**Project:** SecureCalc (`com.shis.securecalc`)  
**API Base:** `https://synqerp.com/calculatorchat/api`  
**Strategy:** Two-Phase Rollout
- **Phase 1 (Implement Now — IAP / Payment Gateway ON HOLD):**  
  Backend controls a simple **`subscription` flag (`0` or `1`)** per user, plus the **15-minute (`900s`) Voice+Video call quota** and **Ads rules**.  
  - **Current Default:** Every existing user and current new user starts with **`subscription = 1`** so no live user is affected while payment/IAP is not integrated yet.  
  - **Testing / Manual Control:** Flipping a user's `subscription` to **`0`** in the backend immediately activates the Free/Standard experience (15-minute call cap + messaging ads).
- **Phase 2 (Plug In Later — IAP / Payment Gateway):**  
  When Apple IAP / Google Play Billing (or payment gateway) is ready, switch the default for new/unsubscribed users to **`0`**. Purchasing flips `0 -> 1`, and expiry/refund flips `1 -> 0`. All call quota & ad enforcement built in Phase 1 works automatically without rewrites.

---

## 1. Plan Behavior (`subscription = 0` vs `subscription = 1`)

| Feature | `subscription = 0` (Standard / Free) | `subscription = 1` (Pro / Current Default) |
| :--- | :--- | :--- |
| **Voice + Video Calling** | **15 minutes (`900 seconds`) total shared quota**; blocked after `00:00` left | **Unlimited** (no timer, no cutoff) |
| **Messaging** | Unlimited messages, **with periodic Ads** | Unlimited messages, **100% Ad-Free** |
| **AdMob SDK Initialization** | Lazy-initialized only after Vault unlock | **Never initialized / zero ads loaded** |
| **Calculator / Lock / Active Call / Duress Screens** | **Never show ads or plan prompts** | **Never show ads or plan prompts** |

### Safe Default Rollout Timeline
1. **Today (No Payment Gateway):** DB default `subscription = 1` -> existing users and new signups get full access. QA/devs set test accounts to `0` to test call limits and ads.
2. **Launch Day of IAP / Gateway:** Change DB default for *newly registered* users to `0` (and optionally migrate non-grandfathered accounts to `0`). Any purchase moves `0 -> 1`.

---

## 2. Backend Implementation Plan (Phase 1 — Build Now)

### A. Database Schema Changes

#### 1. Add `subscription` & Call Quota Columns to `users` (or dedicated table)
Using `users` (or a `user_entitlements` table joined with `users`) makes querying `/auth/me` and Socket.IO sessions fast:

```sql
ALTER TABLE users
  ADD COLUMN subscription TINYINT(1) NOT NULL DEFAULT 1, -- 1 = Pro (current default), 0 = Free/Standard
  ADD COLUMN subscription_source VARCHAR(32) NOT NULL DEFAULT 'default_pro', -- 'default_pro' | 'manual' | 'apple_iap' | 'google_iap'
  ADD COLUMN subscription_expires_at DATETIME NULL DEFAULT NULL,
  ADD COLUMN call_used_seconds INT NOT NULL DEFAULT 0,
  ADD COLUMN call_limit_seconds INT NOT NULL DEFAULT 900; -- 15 minutes = 900s
```

> **Migration Rule for Existing Users:**  
> `DEFAULT 1` ensures all existing users automatically have `subscription = 1` and are unaffected right now.

> **Admin / Manual Toggle (Now):**  
> To test `subscription = 0` on any account, update the row (or expose an internal admin endpoint):
> ```sql
> UPDATE users
> SET subscription = 0, subscription_source = 'manual', call_used_seconds = 0
> WHERE id = <TEST_USER_ID>;
> ```

---

### B. REST API Changes

#### 1. Include Entitlement Fields in `GET /api/auth/me` (and Auth Login/Verify Responses)
Add the following fields to the `user` payload returned by `GET /api/auth/me` (and login/register responses) so the Flutter client (`UserModel`) always knows the user's plan immediately upon unlock:

```json
{
  "id": 42,
  "name": "John Doe",
  "subscription": 0,
  "is_pro": false,
  "ads_enabled": true,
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
```
- **Server derivation rule:**
  - `is_pro = (user.subscription === 1)`
  - `ads_enabled = (user.subscription === 0)`
  - `remaining_seconds = is_pro ? null : Math.max(0, user.call_limit_seconds - user.call_used_seconds)`

#### 2. `GET /api/subscription/status`
Dedicated endpoint to refresh plan + call quota + ad config without refetching the entire profile (called after a call ends, on socket reconnect, or when opening Vault Settings):
```json
{
  "success": true,
  "data": {
    "subscription": 0,
    "is_pro": false,
    "ads_enabled": true,
    "subscription_source": "manual",
    "expires_at": null,
    "call_quota": {
      "used_seconds": 900,
      "limit_seconds": 900,
      "remaining_seconds": 0
    },
    "ad_config": {
      "interstitial_message_threshold": 12,
      "interstitial_cooldown_seconds": 180,
      "banner_enabled": true
    }
  }
}
```

#### 3. *(Optional Internal Admin Endpoint)* `PATCH /api/admin/users/:userId/subscription`
Protected by an admin secret header so you can switch any test user between `0` and `1` (and optionally reset `call_used_seconds: 0`) without touching SQL directly, and emit `subscription_updated` to their live socket.

---

### C. Socket.IO Real-Time Sync & 15-Minute Call Enforcement

> [!IMPORTANT]
> Client timers alone can be bypassed, and iOS VoIP/CallKit calls (`AppDelegate.swift` / `CallKitService`) can connect natively before Flutter renders UI. **Call quota must be enforced on the backend during Socket.IO signaling.**

Hook into existing signaling events used by `CallService`:

1. **Real-Time Plan Push (`subscription_updated`):**
   - Whenever an admin/webhook updates `subscription` (`0 <-> 1`) or a call finishes and updates `call_used_seconds`, emit to `user_${userId}`:
     ```json
     {
       "subscription": 0,
       "is_pro": false,
       "ads_enabled": true,
       "call_quota": {
         "used_seconds": 540,
         "limit_seconds": 900,
         "remaining_seconds": 360
       }
     }
     ```

2. **On `call_invite` (Caller starts Voice or Video call):**
   - Query caller's `subscription`, `call_used_seconds`, `call_limit_seconds`.
   - If `subscription === 0` and `(call_limit_seconds - call_used_seconds) <= 0`:
     - Reject via callback ack / error with status `402` and code `CALL_QUOTA_EXCEEDED`:
       ```json
       {
         "status": 402,
         "code": "CALL_QUOTA_EXCEEDED",
         "message": "Your 15-minute free call limit has been reached.",
         "remaining_seconds": 0
       }
       ```
     - Do **not** create the call record or send VoIP/FCM push to the callee.
   - *(Callee check — optional)*: If `callee.subscription === 0` and `callee` has `0s` left, either block (`CALL_CALLEE_QUOTA_EXCEEDED` / `"User unavailable for calls"`) or allow receiving calls when caller has quota. Recommended: **enforce on the caller** (or **both**, depending on your product choice).

3. **On `call_accept` (Call connects):**
   - Store `connected_at = NOW()` on the call session.
   - Check every participant with `subscription === 0` (or caller/callee per rule) and compute `max_allowed_seconds = Math.max(0, limit_seconds - used_seconds)`.
   - If `max_allowed_seconds <= 0`, reject `call_accept` with `402 / CALL_QUOTA_EXCEEDED` and end the call.
   - Include `call_quota` in the `call_connected` / `call_accept` payload so the Flutter call UI knows the exact remaining seconds:
     ```json
     {
       "call_id": 123,
       "subscription": 0,
       "remaining_seconds": 360
     }
     ```
   - **Server Auto-Cutoff Timer:** If `subscription === 0`, schedule a server timer for `max_allowed_seconds * 1000` ms. When it fires while the call is still active:
     - Set `call_used_seconds = call_limit_seconds` (`900`).
     - Close the call and emit `call_ended` to both peers:
       ```json
       {
         "call_id": 123,
         "reason": "quota_exceeded",
         "message": "15-minute free call limit reached"
       }
       ```

4. **On `call_end` / Socket Disconnect:**
   - Cancel the server cutoff timer.
   - If `connected_at` exists and the caller/callee has `subscription === 0`:
     - `elapsed_seconds = Math.max(1, Math.ceil((Date.now() - connected_at) / 1000))`
     - Atomically update DB:
       ```sql
       UPDATE users
       SET call_used_seconds = LEAST(call_limit_seconds, call_used_seconds + ?)
       WHERE id = ? AND subscription = 0;
       ```
     - Emit updated `subscription_updated` to the user so the UI reflects the new remaining minutes immediately.

---

## 3. Flutter Frontend Implementation Plan (Phase 1 — Build Now)

### A. Dependencies (`pubspec.yaml`)
- **Add now:** `google_mobile_ads` (for `subscription == 0` messaging ads).
- **Hold for Phase 2:** `in_app_purchase` (do **not** add until payment/IAP is resumed).

### B. Native AdMob Configuration (Needed for `google_mobile_ads`)
1. **Android (`android/app/src/main/AndroidManifest.xml`):**
   - Add `<meta-data android:name="com.google.android.gms.ads.APPLICATION_ID" android:value="..."/>`.
2. **iOS (`ios/Runner/Info.plist`):**
   - Add `GADApplicationIdentifier` and Google `SKAdNetworkItems`.
   - Use **Google Test Ad Unit IDs** during development/QA (`kDebugMode`), and live AdMob Unit IDs in release builds.

### C. Model & State Updates

1. **Extend `UserModel` (`lib/src/features/chat/domain/models/server_models.dart`):**
   - Parse `subscription` (`int`, default `1` if missing for backwards compatibility until backend deploys), `isPro` (`subscription == 1`), `adsEnabled`, `callQuota` (`usedSeconds`, `limitSeconds`, `remainingSeconds`), and `adConfig`.

2. **New `EntitlementService` (`lib/src/features/monetization/domain/services/entitlement_service.dart`):**
   - Single source of truth on the client holding `ValueNotifier<EntitlementState>`.
   - Hydrates from `ServerApiService.instance.getProfile()` (`/auth/me`) + `GET /api/subscription/status` + local `SharedPreferences` cache.
   - Listens to `SocketChatService` `subscription_updated` event -> updates `EntitlementState` in real time.
   - Exposes clean getters:
     - `bool get isPro => state.subscription == 1;`
     - `bool get shouldShowAds => state.subscription == 0;`
     - `bool get canStartCall => isPro || state.remainingCallSeconds > 0;`
     - `int get remainingCallSeconds => state.remainingCallSeconds;`
   - Also reacts immediately whenever `subscription` flips (`0 -> 1` disposes all loaded ads; `1 -> 0` enables ad preloading & call quota tracking).

### D. `AdManagerService` (`lib/src/features/monetization/domain/services/ad_manager_service.dart`)
- **Zero Impact When `subscription == 1`:**
  - If `EntitlementService.instance.isPro` (`subscription == 1`), `AdManagerService` does **nothing** — does not initialize `MobileAds`, does not preload interstitials, and renders `SizedBox.shrink()` for banners.
- **Stealth & Privacy Guards When `subscription == 0`:**
  1. **Vault-Only Lazy Init:** Never initialize `MobileAds` on app cold start / `CalculatorPage`. Initialize only **after** entering the unlocked Vault when `subscription == 0`.
  2. **Never Leak Chat Content:** Always send an empty/neutral `AdRequest()` (no chat titles, usernames, or message keywords).
  3. **Hard Display Blockers:** Never show an ad if:
     - `CallService.instance.isCalculatorVisibleNotifier.value == true`
     - `CallService.instance.state != CallState.idle` (never interrupt calls)
     - Duress mode is active
     - User is actively typing inside a chat.
- **Ad Timing Rules (for `subscription == 0`):**
  - Track `_messageEventsSinceLastAd` (incremented when sending or receiving messages while in Vault) and `_lastAdShownAt`.
  - Preload an `InterstitialAd` in the background.
  - Call `AdManagerService.instance.maybeShowInterstitial()` on **natural navigation transitions** (e.g., when leaving `ChatDetailPage` back to `ConversationListPage`) **only if**:
    - `_messageEventsSinceLastAd >= threshold` (default `12`, configurable from backend `ad_config`) **AND**
    - `DateTime.now().difference(_lastAdShownAt) >= cooldown` (default `180s`).
  - Optional: Show an anchored `VaultBannerAd` at the bottom of `ConversationListPage` only when `subscription == 0`.

### E. Critical Calculator-Lock Fix in `lib/src/app.dart`
In `_SynqChatAppState.didChangeAppLifecycleState` (`lib/src/app.dart` lines 72–109), `AppLifecycleState.inactive` and `paused` immediately lock back to `CalculatorPage`.
- Showing a full-screen AdMob Interstitial (`AdActivity` on Android / `GADFullScreenPresenting` on iOS) triggers `inactive` / `paused`.
- **Required Guard:** Add `AppPreferences.isPresentingExternalOverlay` (set to `true` in `onAdShowedFullScreenContent`, cleared in `onAdDismissedFullScreenContent` / `onAdFailedToShowFullScreenContent`) so `_lockToCalculator()` does **not** kick the user back to the Calculator immediately after watching an ad.

### F. 15-Minute Call Limit Integration (`CallService` & Call Pages)
1. **Pre-Call Check (`CallService.startCall()` in `lib/src/features/chat/domain/services/call_service.dart`):**
   - If `!EntitlementService.instance.canStartCall`, throw a `CallQuotaExceededException` before emitting `'call_invite'`.
   - Also handle backend `CALL_QUOTA_EXCEEDED` (`status: 402`) returned by `_emit('call_invite', ...)` or `_emit('call_accept', ...)`.
   - When caught in `ChatDetailPage`, `ChatInfoPage`, or `CallHistoryPage`, open the **Plan Limit / Upgrade Sheet** (`PlanLimitSheet`).
2. **In-Call Timer & Auto-Cutoff:**
   - When `CallState.active` starts and `subscription == 0`, start a 1-second countdown from `remainingSeconds` (seeded from server `call_connected` / `EntitlementService`).
   - Inside `VoiceCallPage` and `VideoCallPage`, when `<= 120s` remain, show a non-intrusive warning pill (`"Free call time left: 01:59"`).
   - When server emits `call_ended` with `reason == 'quota_exceeded'` (or client timer hits `0` and calls `hangUp()`):
     - Refresh `EntitlementService.instance.refreshStatus()` and show `PlanLimitSheet` (`"15-minute free call limit reached"`).
3. **`GlobalCallOverlay` (`lib/src/features/chat/presentation/widgets/global_call_overlay.dart`):**
   - Keep completely ad-free during active/minimized calls.

### G. UI Updates (Phase 1 — Without Payment Button Yet)
1. **`SecretSettingsPage` (`lib/src/features/chat/presentation/pages/secret_settings_page.dart`):**
   - Add a **Plan & Usage** card at the top:
     - If `subscription == 1`: Shows **"Pro Plan · Active"** (Unlimited Calls & Ad-Free).
     - If `subscription == 0`: Shows **"Standard Plan"** + remaining Free call timer bar (e.g., `"08:20 / 15:00 call time left"` · `"Ads enabled"`).
2. **`PlanLimitSheet` (shown when `subscription == 0` hits 15:00 call limit):**
   - Clean sheet explaining the 15-minute Free Voice & Video limit has been used.
   - Placeholder CTA for Phase 1 (e.g., **"Pro Plan Coming Soon"** / **"Contact Support"** — easily swapped to **"Upgrade to Pro"** in Phase 2 when IAP is enabled).

---

## 4. Phase 2 Preview (When IAP / Payment Gateway Is Resumed)

When you are ready to turn on payments later, **no rewrite** of call limits or ads is needed:
1. **Backend:**
   - Change DB default `subscription` for new users from `1` -> `0`.
   - Add `POST /api/subscription/verify` + Apple/Google webhooks (`user_subscriptions` + `iap_webhook_events`) that update `users.subscription = 1` on purchase/renewal and `0` on expiration/refund, then emit `subscription_updated`.
2. **Flutter:**
   - Add `in_app_purchase` + `SubscriptionService`.
   - Swap the `PlanLimitSheet` CTA to **Upgrade to Pro** (`ProductDetails.price`) + add **Restore Purchases** button.

---

## 5. Testing Checklist (Phase 1)

1. **Default User (`subscription = 1`):**
   - Existing & new users log in -> `subscription == 1`.
   - Can call > 15 minutes with no timer/warning.
   - Zero ads initialized or shown anywhere.
2. **Manual Flip to Free (`subscription = 0` in Backend):**
   - Flip user to `0` -> `subscription_updated` (or next `/auth/me`) immediately updates client.
   - **Call Test:** Make a voice call (e.g., 10 min), hang up -> `call_used_seconds` persists as `~600`, `remaining_seconds = 300`. Start a video call -> timer starts at `05:00`, warning pill appears at `02:00`, server terminates at `00:00` (`reason: "quota_exceeded"`). Next call tap opens `PlanLimitSheet`.
   - **Ads Test:** Send/receive messages across threshold + cooldown -> interstitial shows smoothly on leaving `ChatDetailPage` without locking back to Calculator.
3. **Flip Back to Pro (`subscription = 1` in Backend):**
   - Ads dispose immediately, banner disappears, and calling becomes unlimited again.
