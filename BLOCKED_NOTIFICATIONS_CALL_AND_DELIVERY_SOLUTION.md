# Frontend-Only Solution & Task Plan: Incoming Calls & Delivery Receipts When Device Notifications Are Blocked

**Project:** SecureCalc (`com.shis.securecalc`)  
**Scope:** **100% Client-Side (Flutter + Android Native + iOS Native)** — **Zero Backend Changes Required**  
**Works With Existing Backend:**
- Existing Android FCM `data`-only payloads (`new_message`, `incoming_call`, `call_ended`)
- Existing iOS APNs VoIP PushKit (`voip_token` / `apns_env` on `POST /devices`)
- Existing REST APIs (`POST /chats/delivered`, `GET /chats`, `POST /devices`, `POST /calls/:id/reject`)

---

## 1. What Works Client-Side When Device Notifications Are Blocked

| Scenario (OS Notifications = OFF) | Android (Frontend-Only Solution) | iOS (Frontend-Only Solution) |
| :--- | :--- | :--- |
| **Chat Delivery ACK (`✓✓`) — App Open / Background / Killed** | **100% Working.** Existing backend sends `data`-only high-priority FCM (`priority: "high"`), which **still wakes** `DeliveryAckReceiver` & `firebaseMessagingBackgroundHandler` even when notifications are blocked. Client fixes ensure ACK runs first & retries with expedited WorkManager. | **Foreground / App Open (even on Calculator):** Works via REST catch-up (`GET /chats` + `POST /chats/delivered` without opening Socket.IO) + `BGAppRefreshTask` periodic background sync. *(Note: while app is killed/suspended with iOS Notifications OFF, iOS drops `apns-push-type: alert` before `NotificationService.swift` can run—only a backend `content-available: 1` push can wake a suspended iOS app without alert permission.)* |
| **Incoming Call — App Open (Foreground on Vault or Calculator)** | **100% Working.** Client detects `!notificationsEnabled` / `!callChannelEnabled` and triggers **in-app ringtone + vibration + `GlobalCallOverlay` incoming call UI** instead of letting `NotificationManager` drop the CallKit notification. | **100% Working.** VoIP PushKit + CallKit bypasses notification permissions, and foreground fallback rings via CallKit/CallService. |
| **Incoming Call — App Backgrounded or Killed** | **Working with Optional Overlay Permission (`SYSTEM_ALERT_WINDOW`) + Guided Setup.** `DeliveryAckReceiver` intercepts `incoming_call` natively even when notifications are OFF and launches a native `IncomingCallActivity` (`showWhenLocked` + `turnScreenOn` + ringtone) if `SYSTEM_ALERT_WINDOW` is granted; otherwise guides user with 1-tap buttons to enable OS Notifications / Call Channel / Full-Screen Intent / Overlay. | **100% Working.** Apple PushKit (`.voIP`) + CallKit (`CXProvider`) does **not** require `UNUserNotificationCenter` permission. Client fixes eliminate the early `voip_token` registration race so `POST /devices` always registers `voip_token` reliably. |

---

## 2. Root Causes in Current Frontend Code

### A. Message Delivery (`✓✓`) Issues on Client
1. **Flutter background handler order (`lib/src/features/chat/domain/services/push_service.dart`):**
   - In `firebaseMessagingBackgroundHandler`, `_ensureLocalInit()` and `_showLocal(message)` run **before** `DeliveryAckService.instance.ackInBackground(...)`. When notifications are blocked, `_showLocal` still initializes `flutter_local_notifications`, checks local storage/prefs, and triggers badge/channel calls before the delivery ACK HTTP request even starts.
2. **Android WorkManager retry deferral (`android/app/src/main/kotlin/com/shis/securecalc/DeliveryAckReceiver.kt`):**
   - `enqueueRetryWorker` creates a standard `OneTimeWorkRequest` without `.setExpedited(OutOfQuotaPolicy.RUN_AS_NON_EXPEDITED_WORK_REQUEST)`, allowing Android Doze/battery saver to delay `DeliveryAckWorker` retries.
3. **No Socket-Free REST Delivery Catch-Up When Locked on Calculator (`lib/src/app.dart` / `server_chat_manager.dart`):**
   - Currently `ServerChatManager.instance.syncChats()` is only triggered on `resumed` when `canConnectSocket()` is `true` (vault unlocked). When the user opens the app onto `CalculatorPage` (e.g., on iOS where NSE was skipped because notifications were OFF), pending messages are not ACKed until they enter their PIN.

### B. Incoming Call Issues on Client
1. **Android `NotificationManager` silently drops `flutter_callkit_incoming` (`lib/src/features/chat/domain/services/call_kit_service.dart`):**
   - `CallKitService.showIncomingCall` posts a notification via `NotificationManager` + `FullScreenIntent`. When Android OS notifications are OFF (`areNotificationsEnabled() == false`), the call channel is muted/blocked, or Android 14+ `canUseFullScreenIntent()` is `false`, Android silently drops the call UI and ringtone.
   - `DeliveryAckReceiver.kt` currently ignores `incoming_call` payloads (`if (isCallEvent) return;`), so there is no native fallback when notifications are disabled.
   - In foreground (`FirebaseMessaging.onMessage`), `PushService` still delegates to `CallKitService.showIncomingCall`, and `GlobalCallOverlay` (`lib/src/features/chat/presentation/widgets/global_call_overlay.dart`) ignores `CallState.incomingRinging`—producing total silence and no UI when notifications are blocked.
2. **iOS early `voip_token` registration race (`lib/main.dart`, `call_kit_service.dart`, `push_service.dart`, `AppDelegate.swift`):**
   - `main.dart` calls `CallKitService.instance.initListener()` **before** `_initBackgroundServices()` calls `PushService.init()` (where `onVoipTokenUpdated` is assigned). An early PushKit `didUpdateDevicePushTokenVoip` event is lost.
   - `PushService.init()` awaits `getAPNSToken()` (up to 15s) + `getToken()` (up to 10s) **before** calling `_register()`, delaying `voip_token` upload; if the user backgrounds the app quickly, `voip_token` never reaches `POST /devices`.
   - `AppDelegate.swift` has no `getVoipToken` MethodChannel fallback reading `UserDefaults.standard.string(forKey: "DevicePushTokenVoIP")`.
3. **No OS Notification / Call Permission Readiness Detection:**
   - The app never checks `areNotificationsEnabled`, `callkit_incoming_channel_id` importance, `canUseFullScreenIntent`, `canDrawOverlays`, or iOS `UNAuthorizationStatus` to warn the user or offer 1-tap Settings recovery.

---

## 3. Frontend-Only Solution Architecture

### Part 1: Reliable Delivery Receipts (`✓✓`) Without Backend Changes

1. **Prioritize Delivery ACK in Background Handler (`push_service.dart`):**
   - In `firebaseMessagingBackgroundHandler`, extract `chatId` / `messageId` / `senderId` and run `DeliveryAckService.instance.ackInBackground(...)` **immediately first** (before any notification plugin work).
   - Check native notification permission status before calling `_ensureLocalInit()` / `_showLocal(message)`; if Android OS notifications are disabled, skip local banner creation completely so background execution finishes fast and cleanly.
2. **Expedited Native Android Retry (`DeliveryAckReceiver.kt` & `DeliveryAckWorker.kt`):**
   - Add `.setExpedited(OutOfQuotaPolicy.RUN_AS_NON_EXPEDITED_WORK_REQUEST)` to `OneTimeWorkRequestBuilder<DeliveryAckWorker>()` and implement `getForegroundInfo()` safely (returning a silent fallback or catching on API < 31 if needed) so retries fire immediately even under Doze.
   - Ensure `MainActivity.configureFlutterEngine` / `Application` also syncs `auth_token` when already stored in `SecureStorage` / `FlutterSharedPreferences`, so `DeliveryAckReceiver` always has credentials even on first wake.
3. **Stealth Socket-Free Delivery Catch-Up (`server_chat_manager.dart` + `app.dart` + `main.dart`):**
   - Add `ServerChatManager.instance.syncDeliveryReceiptsRestOnly()`:
     - Calls `ServerApiService.instance.getChats()` via HTTP **only** and dispatches `DeliveryAckService.instance.ackDelivered(...)` for any chat with `hasUndeliveredIncoming`, `unreadCount > 0`, or undelivered incoming `lastMessage`.
     - **Never connects `SocketChatService`**, preserving strict offline presence when locked on Calculator or in background.
   - Trigger `syncDeliveryReceiptsRestOnly()` in `SynqChatApp.didChangeAppLifecycleState(AppLifecycleState.resumed)` when `authToken != null` and `!canConnectSocket()` (throttle to e.g. once per 10 seconds), and on `BGAppRefreshTask` (iOS) / `WorkManager` periodic fallback if enabled.
4. **iOS `BGAppRefreshTask` Periodic Delivery Sync (`AppDelegate.swift` + `Info.plist`):**
   - Register `BGTaskScheduler` identifier `com.shis.securecalc.deliverySync` (`UIBackgroundModes` -> `fetch` is already present in `ios/Runner/Info.plist`).
   - When iOS wakes the app via Background App Refresh (even with Notifications OFF), natively fetch `GET /chats` -> `POST /chats/delivered` for undelivered chats using `URLSession` + App Group/Keychain credentials (no Flutter UI, no Socket.IO!).

---

### Part 2: Reliable Incoming Calls Without Backend Changes

#### 2.1 iOS — Zero-Failure PushKit VoIP Registration (Works With Notifications OFF)
1. **Buffer & Expose `voip_token` Reliably:**
   - In `CallKitService`, store `_pendingVoipToken` whenever `Event.actionDidUpdateDevicePushTokenVoip` fires; immediately replay it when `PushService` sets `onVoipTokenUpdated` (or replace callback with a getter/setter).
   - In `ios/Runner/AppDelegate.swift` (`setupSecurityChannel`), add `"getVoipToken"` returning `UserDefaults.standard.string(forKey: "DevicePushTokenVoIP")`.
2. **Immediate `voip_token` Upload in `PushService.init()` & `resumed`:**
   - Load `_voipToken` from `FlutterCallkitIncoming.getDevicePushTokenVoIP()` **and** `"getVoipToken"` fallback **before** the 15-second `_safeGetFcmToken()` loop.
   - If `_voipToken` is non-empty and `jwt` is present, call `_register(_token)` **immediately** with `voip_token` + `apns_env`, and call `_register` again once `_token` (FCM) resolves.
   - Re-verify registration on `AppLifecycleState.resumed` if `_voipToken` was not yet registered for the active user session.

#### 2.2 Android — Foreground Fallback + Native `IncomingCallActivity` + Telecom + Permission Guard
1. **Expose Native Permission & Channel Status (`MainActivity.kt`):**
   - Add `"getNotificationStatus"` on `com.shis.securecalc/security` returning:
     - `notificationsEnabled`: `NotificationManagerCompat.from(this).areNotificationsEnabled()`
     - `callChannelEnabled`: checks `callkit_incoming_channel_id` and `incoming_calls` channel (`importance != IMPORTANCE_NONE`)
     - `canUseFullScreenIntent`: `NotificationManager.canUseFullScreenIntent()` on API 34+ (`true` on < 34)
     - `canDrawOverlays`: `Settings.canDrawOverlays(this)`
   - Add `"openNotificationSettings"` / `"openFullScreenIntentSettings"` / `"openOverlaySettings"` to deep-link directly to the exact Android OS Settings screen (`ACTION_APP_NOTIFICATION_SETTINGS`, `ACTION_CHANNEL_NOTIFICATION_SETTINGS`, `ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT`, `ACTION_MANAGE_OVERLAY_PERMISSION`).
2. **Foreground In-App Incoming Call Fallback (`push_service.dart`, `call_service.dart`, `global_call_overlay.dart`):**
   - When `FirebaseMessaging.onMessage` (or Socket `incoming_call`) receives an incoming call while app is in foreground (`resumed`):
     - Query `getNotificationStatus`.
     - If `notificationsEnabled && callChannelEnabled` -> keep existing CallKit path.
     - **If `!notificationsEnabled || !callChannelEnabled`:**
       - Do **not** rely on CallKit's dropped notification.
       - Call `CallService.instance.setupIncomingFromBackground(...)` (setting state = `CallState.incomingRinging`), start `CallService` ringtone + vibration, and allow `GlobalCallOverlay` to render a full-screen **Incoming Call Overlay** (with **Accept** and **Decline** buttons) when inside Vault (or over Calculator if `allowInAppIncomingCallWhenNotifBlocked` is active).
3. **Background / Killed Incoming Call Recovery on Android (`DeliveryAckReceiver.kt` + `IncomingCallActivity.kt` + `SecureCallConnectionService.kt`):**
   - In `DeliveryAckReceiver.kt`, when an `incoming_call` / `call` FCM arrives:
     - Check if notifications are blocked (`!areNotificationsEnabled || !callChannelEnabled || !canUseFullScreenIntent`).
     - If blocked AND `Settings.canDrawOverlays(appContext)` is `true` (or app process is foreground):
       - Start native `IncomingCallActivity` (`FLAG_ACTIVITY_NEW_TASK`, `setShowWhenLocked(true)`, `setTurnScreenOn(true)`, `excludeFromRecents="true"` in `AndroidManifest.xml`) + play native ringtone (`RingtoneManager` / `MediaPlayer` with `USAGE_NOTIFICATION_RINGTONE`) + `VibrationEffect`.
       - On **Accept**: stop ringtone, bring `MainActivity` forward with the accepted call extras (handled by existing `extractAcceptedCallFromIntent` -> `CallKitService.checkAndProcessInitialCall()`).
       - On **Decline**: stop ringtone and hit `POST /calls/{callId}/reject` natively in Kotlin (using `DeliveryAckWorker.readNativeSession` + token refresh!).
     - On `call_ended` / `cancelled` / `missed` FCM: send local broadcast to close `IncomingCallActivity` and stop native ringtone immediately.
   - Register a self-managed Telecom `PhoneAccount` (`CAPABILITY_SELF_MANAGED`, `MANAGE_OWN_CALLS` already in `AndroidManifest.xml`) via `SecureCallConnectionService` for proper OS call audio/Bluetooth routing.
4. **Separate `incoming_calls` Channel & Stealth Readiness Banner (`push_service.dart`, `secret_settings_page.dart`, `conversation_list_page.dart`):**
   - Create dedicated `incoming_calls` `NotificationChannel` (`IMPORTANCE_MAX` / `IMPORTANCE_HIGH`, ringtone audio attributes) in `_ensureLocalInit`.
   - Inside Vault Home (dismissible banner) & Vault Settings ("Notifications & Calls Status" section):
     - **Android:** Detect if Notifications, Call Channel, or Full-Screen Intent (API 34+) are disabled. Show clear status + 1-tap **"Enable Call Notifications"** button, plus an optional **"Enable Ring Over Other Apps (Backup when Notifications OFF)"** toggle (`ACTION_MANAGE_OVERLAY_PERMISSION`) that lets `IncomingCallActivity` work even with OS Notifications disabled!
     - **iOS:** Detect `UNAuthorizationStatus.denied` via `AppDelegate.swift` (`getNotificationStatus`). Inform user that **incoming calls still ring via CallKit**, while **message banners and instant delivery ticks (`✓✓`) when the app is closed** require enabling Notifications in iOS Settings (with 1-tap Settings deep link).

---

## 4. Frontend-Only Implementation Task List

### Phase 1 — Android Native (`android/app/src/main/...`)
- [ ] **AND-FE-1 (`DeliveryAckReceiver.kt` & `DeliveryAckWorker.kt`):**
  - Mark `OneTimeWorkRequestBuilder<DeliveryAckWorker>()` as `.setExpedited(OutOfQuotaPolicy.RUN_AS_NON_EXPEDITED_WORK_REQUEST)` so delivery ACKs do not wait for Doze maintenance windows.
- [ ] **AND-FE-2 (`MainActivity.kt` & `AndroidManifest.xml`):**
  - Add `getNotificationStatus`, `openNotificationSettings`, `openFullScreenIntentSettings`, and `openOverlaySettings` to `com.shis.securecalc/security` MethodChannel.
  - Ensure `SYSTEM_ALERT_WINDOW` permission is declared in `AndroidManifest.xml` (user-granted optionally via Settings for background call fallback when OS notifications are OFF).
- [ ] **AND-FE-3 (`IncomingCallActivity.kt` + Native Ringtone Controller):**
  - Build lightweight native `IncomingCallActivity` (`showWhenLocked`, `turnScreenOn`, `excludeFromRecents=true`) with Caller Name, Voice/Video badge, **Accept** (hands off to `MainActivity` via `pendingAcceptedCall` flow), and **Decline** (calls `POST /calls/{id}/reject` natively in Kotlin).
  - Trigger `IncomingCallActivity` from `DeliveryAckReceiver` on `incoming_call` FCM when OS notifications/full-screen intents are blocked and `Settings.canDrawOverlays` is granted (and dismiss it cleanly on `call_ended`).
- [ ] **AND-FE-4 (`SecureCallConnectionService.kt`):**
  - Implement self-managed Telecom `ConnectionService` (`PhoneAccount.CAPABILITY_SELF_MANAGED`) using existing `MANAGE_OWN_CALLS` permission for OS call audio & Bluetooth focus.

### Phase 2 — iOS Native (`ios/Runner/AppDelegate.swift` & `Info.plist`)
- [ ] **IOS-FE-1 (`AppDelegate.swift` Security Channel):**
  - Add `getVoipToken` (returns `UserDefaults.standard.string(forKey: "DevicePushTokenVoIP")`).
  - Add `getNotificationStatus` (queries `UNUserNotificationCenter.current().getNotificationSettings` -> returns `authorizationStatus` & `notificationsEnabled`).
  - Add `openNotificationSettings` (opens `UIApplication.openNotificationSettingsURLString` / `UIApplication.openSettingsURLString`).
- [ ] **IOS-FE-2 (`AppDelegate.swift` Background App Refresh Delivery Catch-Up):**
  - Register `BGTaskScheduler` task (`com.shis.securecalc.deliverySync`) in `didFinishLaunchingWithOptions` and add `BGTaskSchedulerPermittedIdentifiers` to `ios/Runner/Info.plist`.
  - In the task handler, run pure-HTTP `GET /chats` -> `POST /chats/delivered` via `URLSession` using App Group/Keychain credentials (no Socket.IO connection) so pending delivery receipts catch up in background even when iOS Notifications are OFF.

### Phase 3 — Flutter Services (`lib/src/features/chat/...`)
- [ ] **FLT-FE-1 (`call_kit_service.dart`):**
  - Buffer early `Event.actionDidUpdateDevicePushTokenVoip` tokens into `_pendingVoipToken` and flush immediately once `onVoipTokenUpdated` is assigned by `PushService.init()`.
- [ ] **FLT-FE-2 (`push_service.dart`):**
  - Reorder `firebaseMessagingBackgroundHandler` to execute `DeliveryAckService.instance.ackInBackground(...)` **before** `_ensureLocalInit()` / `_showLocal()`.
  - Skip `_showLocal()` when Android notifications are blocked (`!notificationsEnabled`).
  - Load `_voipToken` (including native `getVoipToken` fallback) and upload to `POST /devices` **immediately** in `PushService.init()` and `registerAfterLogin()` without waiting for the 15s APNs/FCM token timeout.
  - Create dedicated `incoming_calls` channel (`IMPORTANCE_MAX` / `IMPORTANCE_HIGH`) in `_ensureLocalInit()`.
  - In `FirebaseMessaging.onMessage`, check `getNotificationStatus` for incoming calls; if OS notifications or call channel are disabled while app is in foreground, trigger in-app ringing via `CallService` instead of letting CallKit silently fail.
- [ ] **FLT-FE-3 (`call_service.dart` & `global_call_overlay.dart`):**
  - Add foreground incoming-call ringing presentation in `GlobalCallOverlay` (when `CallService.state == CallState.incomingRinging` and `inAppIncomingCallFallbackActive == true`) with Accept/Decline controls, ringtone, and vibration.
- [ ] **FLT-FE-4 (`server_chat_manager.dart` & `app.dart`):**
  - Add `ServerChatManager.instance.syncDeliveryReceiptsRestOnly()` (HTTP-only `GET /chats` + `POST /chats/delivered`, zero socket connection).
  - Invoke `syncDeliveryReceiptsRestOnly()` (throttled) on app startup & `AppLifecycleState.resumed` even while locked on `CalculatorPage`.

### Phase 4 — Flutter UI Readiness Guard (`secret_settings_page.dart` & `conversation_list_page.dart`)
- [ ] **UI-FE-1 (Stealth Readiness Banner & Settings Section):**
  - Build a reusable `NotificationReadinessService` polling `getNotificationStatus` on startup and `AppLifecycleState.resumed`.
  - Add a dismissible warning banner in `ConversationListPage` and a status card in `SecretSettingsPage` ("Call & Delivery Reliability") showing:
    - Android: OS Notifications status, Incoming Call Channel status, Full-Screen Intent status (API 34+), and optional "Display Over Other Apps" backup toggle—each with a 1-tap button to open the exact Android Settings page.
    - iOS: OS Notifications status (explaining PushKit VoIP calls still ring while message banners/closed-app ACKs need Notifications enabled) with 1-tap iOS Settings link.

### Phase 5 — Client QA Verification Matrix
- [ ] **QA-1 (Android — Notifications OFF, App Killed):** Send chat message -> `DeliveryAckReceiver` hits `POST /chats/delivered` immediately -> sender sees `✓✓` ticks and recipient stays Offline.
- [ ] **QA-2 (Android — Notifications OFF, App in Foreground on Vault/Calculator):** Send incoming call -> in-app ringtone + vibration + Answer/Decline UI appears immediately without relying on `NotificationManager`.
- [ ] **QA-3 (Android — Notifications OFF + "Display Over Other Apps" ON, App Killed/Locked):** Send incoming call -> native `IncomingCallActivity` wakes screen, rings, and connects WebRTC on Accept or calls `POST /calls/:id/reject` on Decline.
- [ ] **QA-4 (iOS — Notifications OFF, App Killed/Locked):** Place voice & video calls -> `voip_token` registered reliably via `PushService` immediate sync -> PushKit rings native CallKit full-screen.
- [ ] **QA-5 (iOS — Notifications OFF, App Opened onto Calculator):** Send chat message while closed -> open app onto Calculator (without entering PIN) -> `syncDeliveryReceiptsRestOnly()` sends `POST /chats/delivered` -> sender gets `✓✓` ticks while recipient remains Offline.
