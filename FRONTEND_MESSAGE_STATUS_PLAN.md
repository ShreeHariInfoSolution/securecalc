# Frontend Plan: Reliable Sent / Delivered / Seen & Notification-Triggered Delivery

## 1. Root Causes Identified in Current Frontend Codebase
Audit of the current Flutter + Android + iOS implementation revealed **6 specific causes** for missing `Delivered` (`✓✓`) or `Seen` (`✓✓` blue) ticks even when the devices have internet:

1. **Background FCM Isolate Reads Removed Token Key ([push_service.dart](file:///Users/harshpatel/StudioProjects/securecalc/lib/src/features/chat/domain/services/push_service.dart#L504)):**
   - `_firebaseMessagingBackgroundHandler` reads `prefs.getString('PREF_SERVER_AUTH_TOKEN')` from `SharedPreferences`, which is now removed by [`ServerApiService.saveSession`](file:///Users/harshpatel/StudioProjects/securecalc/lib/src/features/chat/domain/services/server_api_service.dart#L151) because tokens live in [`SecureStorageService`](file:///Users/harshpatel/StudioProjects/securecalc/lib/src/core/storage/secure_storage_service.dart).
   - **Impact:** Background Flutter FCM isolate silently skips `POST /chats/delivered` when `token == null`.
2. **Native Android Delivery ACK Drops Expired-Token `401` & Lacks Foreground/Push Fallback ([DeliveryAckReceiver.kt](file:///Users/harshpatel/StudioProjects/securecalc/android/app/src/main/kotlin/com/shis/securecalc/DeliveryAckReceiver.kt), [DeliveryAckWorker.kt](file:///Users/harshpatel/StudioProjects/securecalc/android/app/src/main/kotlin/com/shis/securecalc/DeliveryAckWorker.kt)):**
   - If the app has not been unlocked for a while and the JWT expired, `DeliveryAckReceiver` gets HTTP `401`, treats `400..499` as non-retriable, and drops the ACK.
   - `DeliveryAckWorker.readNativeSession` falls back to removed `flutter.PREF_SERVER_AUTH_TOKEN` if `securecalc_push_native` hasn't been synced yet.
   - `DeliveryAckReceiver` uses `ExistingWorkPolicy.REPLACE` on `delivery_ack_$chatId`, which can overwrite an earlier message ID if two pushes arrive closely.
3. **iOS Silent/Background Push & `NotificationServiceExtension` Fallback ([NotificationService.swift](file:///Users/harshpatel/StudioProjects/securecalc/ios/NotificationServiceExtension/NotificationService.swift), [AppDelegate.swift](file:///Users/harshpatel/StudioProjects/securecalc/ios/Runner/AppDelegate.swift)):**
   - `NotificationServiceExtension` only runs for `mutable-content: 1` alert pushes. If a silent/data-only APNs push arrives, `AppDelegate` has no `application(_:didReceiveRemoteNotification:fetchCompletionHandler:)` native fallback to call `POST /chats/delivered`.
4. **Sender Missed Socket Event While Reconnecting / In Calculator Disguise ([server_chat_manager.dart](file:///Users/harshpatel/StudioProjects/securecalc/lib/src/features/chat/domain/services/server_chat_manager.dart#L220-L265), [chat_detail_page.dart](file:///Users/harshpatel/StudioProjects/securecalc/lib/src/features/chat/presentation/pages/chat_detail_page.dart)):**
   - `ServerChatManager.syncChats()` only reconciles `sc.lastMessageIsDelivered` / `sc.lastMessageIsRead` when the **last message** in the chat was sent by `currentUserId`. If the recipient replied right after, or multiple messages were sent, earlier outgoing messages never get promoted from `sent` → `delivered` during sync.
   - `ChatDetailPage` only updates `_messages` from live `SocketChatService.onDelivered` / `onRead` streams — it does **not** refresh from `LocalChatStorage` when `syncChats()` updates statuses in the background, nor does it re-fetch `GET /chats/:id/messages` on `SocketChatService.onReconnected` or `AppLifecycleState.resumed`.
5. **Group Chat `onRead` Bug ([server_chat_manager.dart](file:///Users/harshpatel/StudioProjects/securecalc/lib/src/features/chat/domain/services/server_chat_manager.dart#L1544)):**
   - `peerUserId` falls back to `int.tryParse(chatId)`. For group chats (`isGroup == true`), `chatId` is the group room ID, so `readerId != peerUserId` drops group read events!
6. **Socket Disconnects/Reconnects & Delayed ACKs:**
   - When `SocketChatService` reconnects after network drop or app resume, neither `ServerChatManager` nor `ChatDetailPage` automatically triggers a catch-up delivery/read sync.

---

## 2. Target Frontend State Machine & Folder Structure

### Message Delivery State Machine (Monotonic: never downgrades)
```
sending (clock icon)
   │  REST POST /chats/:id/messages or socket ack returns server id
   ▼
sent (1 grey check ✓)
   │  Recipient device receives push/socket -> POST /chats/delivered -> server emits 'messages_delivered' (or sync catch-up)
   ▼
delivered (2 grey checks ✓✓)
   │  Recipient views chat -> PUT /chats/:id/read -> server emits 'messages_read' (or sync catch-up)
   ▼
read / seen (2 blue checks ✓✓)
```

### Clean Module Placement (`lib/src/features/chat/`)
- **Domain Services:**
  - `lib/src/features/chat/domain/services/delivery_ack_service.dart` (NEW — single deduplicated service for queuing/retrying recipient `POST /chats/delivered` ACKs from foreground, background FCM isolate, and catch-up sync)
  - `lib/src/features/chat/domain/services/push_service.dart` (updated background isolate token lookup via `SecureStorageService` + unified `DeliveryAckService`)
  - `lib/src/features/chat/domain/services/server_chat_manager.dart` (fix group `onRead`, use `last_outgoing_delivered_at` / `last_outgoing_read_at` + `has_undelivered_incoming`, auto-sync on `onReconnected`)
  - `lib/src/features/chat/domain/services/local_chat_storage.dart` (emit message-status change stream/notifier per `chatId` so open `ChatDetailPage` updates immediately whenever `syncChats()` or `ServerChatManager` promotes `isDelivered`/`isRead`)
- **Presentation / State Management:**
  - `lib/src/features/chat/presentation/pages/chat_detail_page.dart` (subscribe to `LocalChatStorage` status updates, refresh messages on `onReconnected` / `resumed`, ensure `markChatRead` only fires when chat screen is actively visible & resumed)

---

## 3. Detailed Implementation Steps

### Step 1: Fix Background FCM Isolate Auth & Delivery ACK (`push_service.dart` + `DeliveryAckService`)
1. In `_firebaseMessagingBackgroundHandler`:
   - Initialize `await SecureStorageService.instance.init()` (or read from native channel/MethodChannel fallback if in background isolate) so the JWT `token` is always available, instead of reading removed `PREF_SERVER_AUTH_TOKEN`.
   - Call `DeliveryAckService.instance.ackDelivered(chatId: chatId, messageId: messageId)` with short retry/backoff.
   - If `"silent": "true"` or `"muted": "true"` is present in FCM `data`, still send the delivery ACK and suppress any local notification display/sound.
2. When `ServerApiService.instance.saveSession(...)` runs (including after silent `401` refresh or login), immediately call `PushService.instance.syncNativeSession(...)` so Android `securecalc_push_native` and iOS App Group `UserDefaults` always hold the latest valid JWT.
3. Also store `device_key` in native push prefs/App Group if needed, or ensure Android `DeliveryAckWorker` calls `POST /auth/device-login` to refresh JWT on `401` (only if `device_key` is present & local PIN is set) and retries the delivery ACK once.

### Step 2: Harden Native Android Delivery ACK (`DeliveryAckReceiver.kt`, `DeliveryAckWorker.kt`)
1. In `DeliveryAckReceiver.kt`:
   - Change WorkManager policy from `ExistingWorkPolicy.REPLACE` to `ExistingWorkPolicy.APPEND_OR_REPLACE` (or unique per `delivery_ack_${chatId}_${messageId ?: "all"}`) so back-to-back messages aren't dropped.
   - Ensure `DeliveryAckWorker` also checks `MainActivity` keystore-backed `securecalc_keystore_prefs` (or receives synced token via `syncNativeSession`) so it never relies on old `FlutterSharedPreferences`.
2. In `DeliveryAckWorker.kt`:
   - On `401 Unauthorized`, refresh the token silently if `device_key` is available in native secure prefs (using `POST /auth/device-login`), persist the new token, and retry `POST /chats/delivered` once before failing.
   - Verify HTTP `200`/`201` logs and cleanly completes `Result.success()`.

### Step 3: Harden Native iOS Delivery ACK (`NotificationService.swift` & `AppDelegate.swift`)
1. In `AppDelegate.swift`:
   - Implement `application(_:didReceiveRemoteNotification:fetchCompletionHandler:)` for background/silent APNs pushes (`content-available: 1`) so if iOS delivers a silent push without invoking `NotificationServiceExtension`, `AppDelegate` still executes `POST /api/chats/delivered` using the App Group `auth_token` before calling `completionHandler(.newData)`.
2. Keep `NotificationServiceExtension` (`NotificationService.swift`) handling alert pushes (`mutable-content: 1`) with `chat_head_id` & `message_id` and `8s` timeout.
3. Ensure `PushService.syncNativeSession` writes `auth_token`, `current_user_id`, and `base_url` into App Group `group.com.shis.securecalc` at app startup and on every token refresh.

### Step 4: Fix `ServerChatManager` Reconciliation & Group Read Handling
1. **Fix Group `onRead` Bug (`server_chat_manager.dart`):**
   - When `convMatch?.isGroup == true`, do **not** treat `int.tryParse(chatId)` as `peerUserId`! Accept read events from any group member where `readerId != currentUserId`.
   - For group chats, check whether the payload indicates all members read (or check `all_read == true` / inspect `message_ids`) before turning sender ticks blue.
2. **Reconcile Watermarks from `GET /api/chats` (`server_chat_manager.dart`):**
   - Parse `sc.lastOutgoingDeliveredAt` and `sc.lastOutgoingReadAt` (from the updated `GET /api/chats` response) and call:
     - `LocalChatStorage.instance.markAllOutgoingMessagesAsRead(chatId, readThrough: sc.lastOutgoingReadAt)`
     - `LocalChatStorage.instance.markAllOutgoingMessagesAsDelivered(chatId, deliveredThrough: sc.lastOutgoingDeliveredAt)`
   - This guarantees sender ticks update even when the recipient has already sent a reply!
3. **Auto-Sync on Socket Reconnect:**
   - Listen to `SocketChatService.instance.onReconnected` in `ServerChatManager` and immediately call `syncChats()` so any deliveries/reads that occurred during a brief drop are reconciled right away.
4. **Recipient Catch-Up ACK:**
   - In `syncChats()`, check `sc.hasUndeliveredIncoming == true || sc.unreadCount > 0 || sc.lastMessageIsDelivered == false` and send `POST /chats/delivered` + socket `markDelivered` for any missed incoming messages.

### Step 5: Live UI Synchronization in `ChatDetailPage` & `LocalChatStorage`
1. **Broadcast Message Status Updates from `LocalChatStorage`:**
   - Add a lightweight `Stream<String> onChatUpdated` (emitting `chatId`) in `LocalChatStorage` fired whenever `markAllOutgoingMessagesAsDelivered`, `markAllOutgoingMessagesAsRead`, or `saveMessage` updates stored statuses.
2. **Subscribe in `ChatDetailPage`:**
   - Listen to `LocalChatStorage.instance.onChatUpdated` filtered to `widget.conversation.id` and merge `isDelivered` / `isRead` / `status` into `_messages` via `setState()`.
   - Listen to `SocketChatService.instance.onReconnected` and `didChangeAppLifecycleState(AppLifecycleState.resumed)`:
     - Re-fetch the latest page from `GET /chats/:id/messages` (silently reconciling `isDelivered`, `deliveredAt`, `isRead`, `readAt` on `_messages`).
     - Re-emit `markChatRead` ONLY if `mounted`, the app is in `AppLifecycleState.resumed`, and the user is actively viewing `ChatDetailPage` (never when Calculator lock is active).

### Step 6: Foreground vs. Disguise Guard for `Seen` (`read`)
- Never call `markChatRead` when `AppPreferences.isDeviceReadyLocally` is locking back to `CalculatorPage` or during `AppLifecycleState.inactive`/`paused`.
- Only trigger `markChatRead` on `ChatDetailPage` when:
  - Initial messages load and app is `resumed`, OR
  - A new incoming socket message arrives while `ChatDetailPage` is visible and `resumed`, OR
  - User scrolls to bottom / resumes directly inside `ChatDetailPage`.
- This guarantees **Delivered (`✓✓` grey)** happens on notification/background arrival, and **Seen (`✓✓` blue)** happens strictly when the recipient views the chat.

---

## 4. Verification & Test Plan
1. **Unit Tests:**
   - `ServerChatManager` reconciles `lastOutgoingDeliveredAt` / `lastOutgoingReadAt` even when the last message in the chat is from the peer.
   - `ServerChatManager` processes group `onRead` events without dropping them via `chatId` == `peerUserId` check.
   - `LocalChatStorage` status transitions are strictly monotonic (`sending -> sent -> delivered -> read`).
   - `ChatMessage` / `MessageInfoModel` parses `delivered_at` and `read_at` properly.
2. **End-to-End Device Scenarios (iOS + Android):**
   - Recipient app killed + connected to Wi-Fi/cellular → Sender sends message → Recipient receives push → Sender switches from `✓` to `✓✓` (grey) within 1–3 seconds without recipient opening the app.
   - Recipient opens app to Calculator screen (does NOT unlock vault) → ticks stay `✓✓` (grey), **not** blue.
   - Recipient unlocks vault and opens the chat → ticks immediately switch to `✓✓` (blue) on sender's screen and `MessageInfoPage` displays exact `Delivered` and `Read` timestamps.
   - Sender turns airplane mode on after sending, recipient delivers & reads, sender turns internet back on → sender automatically catches up to `✓✓` (blue) on reconnect.
