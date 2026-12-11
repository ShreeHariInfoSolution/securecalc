# Backend Plan: WhatsApp-Style Sent / Delivered / Seen & Notification-Triggered Delivery (iOS & Android)

## 1. Goal & Problem Statement
Implement reliable **Sent (`✓`) → Delivered (`✓✓` grey) → Seen (`✓✓` blue)** message status tracking across **both Android and iOS**, triggered immediately when a recipient device receives a push notification (even when the app is killed, in Calculator disguise, or has notifications turned off/muted) or reconnects via Socket/REST.

---

## 2. Architecture Overview (WhatsApp Flow)

```
Sender App                      Backend (REST + Socket + Push)                  Recipient Device
   │                                         │                                         │
   ├─ 1. Send message ──────────────────────►│ Save DB (status='sent', created_at)     │
   │◄─ 2. Ack {id, status:'sent'} ───────────┤                                         │
   │    (Shows single grey tick ✓)           ├─ 3a. Emit 'new_message' (if socket on)  │
   │                                         ├─ 3b. Send Push (Android FCM / iOS APNs) ┼─► Android DeliveryAckReceiver /
   │                                         │     Normal alert OR Silent data push    │   iOS NSE or AppDelegate
   │                                         │                                         │
   │                                         │◄─ 4. POST /api/chats/delivered ─────────┤   (Immediate background ACK)
   │                                         │     Set delivered_at (if NULL)          │
   │◄─ 5. Socket 'messages_delivered' ───────┤     (Do NOT wait for chat open)         │
   │    (Shows double grey tick ✓✓)          │                                         │
   │                                         │                                         │   User opens chat in foreground
   │                                         │◄─ 6. PUT /api/chats/:id/read ───────────┤
   │                                         │     Set read_at & COALESCE(delivered_at)│
   │◄─ 7. Socket 'messages_read' ────────────┤                                         │
   │    (Shows double blue tick ✓✓)          │                                         │
```

---

## 3. Database Schema Requirements

Maintain per-recipient receipts (`message_receipts`) so **1-on-1**, **Group** chats, and `GET /api/chats/:chatId/messages/:messageId/info` stay completely consistent.

### `message_receipts` table (one row per `(message_id, user_id)` for every non-sender member)
- `id` (PK)
- `message_id` (FK -> `messages.id`, indexed)
- `chat_head_id` (indexed)
- `user_id` (recipient user ID, indexed)
- `delivered_at` (`TIMESTAMP NULL`)
- `read_at` (`TIMESTAMP NULL`)
- `UNIQUE (message_id, user_id)`
- Composite indexes: `(chat_head_id, user_id, delivered_at)` and `(chat_head_id, user_id, read_at)`

> **Important on message creation:** Insert the `message_receipts` row(s) in the **same DB transaction** as the `messages` row, before sending FCM/APNs or emitting `new_message`. That prevents race conditions where the device calls `POST /api/chats/delivered` 100ms later before receipt rows exist.

### Summary rules on `messages` (when serializing for sender/viewer)
- **Direct (1-on-1) chat:**
  - `is_delivered`: recipient's `delivered_at IS NOT NULL` (or `read_at IS NOT NULL`)
  - `delivered_at`: recipient's `delivered_at`
  - `is_read`: recipient's `read_at IS NOT NULL`
  - `read_at`: recipient's `read_at`
- **Group chat (`N` recipients excluding sender):**
  - `is_delivered`: `COUNT(delivered_at IS NOT NULL) == N` (grey `✓✓` once all members received it; partial deliveries still show in `/info` under `delivered_to`)
  - `delivered_at`: `MAX(delivered_at)` once all `N` delivered (else `NULL`)
  - `is_read`: `COUNT(read_at IS NOT NULL) == N` (blue `✓✓` once all members read it; partial reads show in `/info` under `read_by`)
  - `read_at`: `MAX(read_at)` once all `N` read (else `NULL`)

---

## 4. Push Notification Strategy for Both iOS & Android (Including Notifications Off / Muted)

Because Android & iOS close WebSocket connections shortly after backgrounding or app kill, **Push Notifications are the real-time trigger for `Delivered`**.

### Critical Rule: NEVER Skip Sending the Push When Notifications Are Off or Chat Is Muted
If the recipient disabled notifications in-app, muted the chat, or turned off OS notifications:
- **Do NOT skip sending the push.**
- Instead, send a **silent / data-only push** so the recipient device still wakes up silently to call `POST /api/chats/delivered` without showing a banner or playing sound.
- **Never** send any chat message push to the sender's own `user_id` or sender's own device token.

---

### A. Android (FCM HTTP v1) — Works Even When App Is Killed OR OS Notifications Are OFF

1. **Normal Message Push (Notifications ON & Chat Unmuted):**
   - **Must set `android.priority = "HIGH"`** (normal priority is delayed by Android Doze mode even with internet!).
   - **Must include string fields inside `data`** so Android's native `DeliveryAckReceiver` receives them directly from the FCM intent even when the Flutter app is killed:
   ```json
   {
     "message": {
       "token": "<fcm_token>",
       "android": {
         "priority": "HIGH",
         "ttl": "2419200s"
       },
       "data": {
         "type": "chat_message",
         "chat_head_id": "99",
         "chat_id": "99",
         "message_id": "47739",
         "sender_id": "12",
         "title": "Ragnar Lothbrok",
         "body": "New message",
         "silent": "false",
         "muted": "false",
         "created_at": "2026-12-03T05:07:58.920Z"
       }
     }
   }
   ```
   > Avoid sending FCM `notification`-only payloads without `data`. Put all routing/ACK IDs inside `data` as strings.

2. **Android Silent Push (When App Notifications Are OFF or Chat Is Muted):**
   - Send a **data-only** FCM message (`android.priority = "HIGH"`, **NO `notification` block**) with `"silent": "true"` (and/or `"muted": "true"`):
   ```json
   {
     "message": {
       "token": "<fcm_token>",
       "android": {
         "priority": "HIGH",
         "ttl": "2419200s"
       },
       "data": {
         "type": "chat_message",
         "chat_head_id": "99",
         "chat_id": "99",
         "message_id": "47739",
         "sender_id": "12",
         "silent": "true",
         "muted": "true",
         "created_at": "2026-12-03T05:07:58.920Z"
       }
     }
   }
   ```
   - **Why this works on Android:** High-priority `data`-only FCM still wakes `DeliveryAckReceiver` silently even if the app is killed **and** even if the user disabled **Allow Notifications** in Android System Settings. No banner or sound is shown, and `POST /api/chats/delivered` still fires immediately.

---

### B. iOS (APNs via FCM or Direct APNs) — Normal Alert + Silent Background Fallback

iOS behaves differently from Android depending on whether notifications are enabled or silent. Handle **both** cases explicitly:

1. **Normal Message Push (Notifications ON & Chat Unmuted):**
   - **Must set `aps.mutable-content = 1`** AND include **`aps.alert`** (with `title` & `body`) + **`aps.sound`**.
   - **APNs Headers:**
     - `apns-push-type: alert`
     - `apns-priority: 10`
   - **Payload:**
   ```json
   {
     "apns": {
       "headers": {
         "apns-push-type": "alert",
         "apns-priority": "10"
       },
       "payload": {
         "aps": {
           "alert": {
             "title": "Ragnar Lothbrok",
             "body": "New message"
           },
           "sound": "sound_1.wav",
           "mutable-content": 1,
           "badge": 1
         },
         "type": "chat_message",
         "chat_head_id": "99",
         "message_id": "47739",
         "sender_id": "12",
         "silent": "false"
       }
     }
   }
   ```
   - **Why this works on iOS:** `mutable-content: 1` + `alert` causes iOS to launch `NotificationServiceExtension` (`NotificationService.swift`) even when the app is completely terminated, allowing immediate `POST /api/chats/delivered`.
   - **Never** send `mutable-content: 1` without `alert` — iOS will NOT invoke `NotificationServiceExtension` if `alert` is missing.

2. **iOS Silent Push (When In-App Notifications Are OFF, Chat Is Muted, or OS Notifications Disabled):**
   - Send a **background/silent APNs push** with **`aps.content-available = 1` ONLY** (must NOT contain `alert`, `sound`, `badge`, or `mutable-content`):
   - **APNs Headers (Required by Apple):**
     - `apns-push-type: background`
     - `apns-priority: 5` *(Apple rejects or fails background pushes sent with priority 10!)*
   - **Payload:**
   ```json
   {
     "apns": {
       "headers": {
         "apns-push-type": "background",
         "apns-priority": "5"
       },
       "payload": {
         "aps": {
           "content-available": 1
         },
         "type": "chat_message",
         "chat_head_id": "99",
         "message_id": "47739",
         "sender_id": "12",
         "silent": "true",
         "muted": "true"
       }
     }
   }
   ```
   - **Why this works on iOS (and the one Apple OS limit to know):**
     - When the app is in foreground or suspended in background (not force-swiped away), iOS wakes `AppDelegate` (`didReceiveRemoteNotification`) silently to call `POST /api/chats/delivered` with zero banner/sound.
     - **Apple OS Limitation:** If the user **force-killed** the iOS app from the App Switcher **AND** turned **Allow Notifications = OFF** in iOS Settings (or in-app notifications off with silent push), Apple itself prevents waking force-killed apps without a visible alert. In that case, the backend **must still keep `delivered_at = NULL`** until the app opens (or socket connects), at which point `GET /api/chats` (`has_undelivered_incoming: true`) immediately reconciles `Delivered`!

3. **FCM Token & Platform Tracking:**
   - Store device `platform` (`"android"` | `"ios"`), `fcm_token` (or `apns_token`), and `notifications_enabled` (boolean) per user/device so the backend knows whether to send an Android `data`-only high-priority push or an iOS `alert` (`mutable-content: 1`) vs `background` (`content-available: 1`) push.
   - If FCM/APNs returns `UNREGISTERED` / `NotRegistered` / `BadDeviceToken`, remove that dead token cleanly (do not crash the loop for other tokens).

---

## 5. REST & Socket API Contracts

### A. Delivery ACK — `POST /api/chats/delivered` (and Socket `mark_delivered`)
Called automatically by:
- Android `DeliveryAckReceiver` / `DeliveryAckWorker` on FCM arrival (normal & silent)
- iOS `NotificationServiceExtension` (`NotificationService.swift`) on alert push arrival
- iOS `AppDelegate` (`didReceiveRemoteNotification`) on silent `content-available: 1` push arrival
- Flutter `PushService` foreground listener, Socket `new_message` receiver handler, & `syncChats()` catch-up

**Request body:**
```json
{
  "chat_head_id": 99,
  "message_id": 47739
}
```
(`message_id` is optional; if omitted, mark all undelivered messages in `chat_head_id` where `sender_id != current_user_id`.)

**Required Server Behavior (Idempotent & Atomic):**
1. Identify `recipientId = req.user.id`. Verify `recipientId` is a member of `chat_head_id`.
2. Update `message_receipts` for `chat_head_id` and `user_id = recipientId` where `delivered_at IS NULL` (and if `message_id` is passed, `message_id <= :message_id` so earlier missed messages in the same chat are also caught up):
   ```sql
   UPDATE message_receipts
   SET delivered_at = NOW()
   WHERE chat_head_id = :chatId
     AND user_id = :recipientId
     AND delivered_at IS NULL
     AND (:messageId IS NULL OR message_id <= :messageId)
   RETURNING message_id, delivered_at;
   ```
3. For every newly updated `message_id`, check whether the message is now fully delivered for the sender (1-on-1: immediately true; group: all `N` recipients have `delivered_at IS NOT NULL`).
4. Group newly delivered `message_id`s by `sender_id` and emit Socket.IO event `messages_delivered` to **`user:<senderId>`** AND **`chat:<chatId>`**:
   ```json
   {
     "chat_head_id": 99,
     "message_ids": [47738, 47739],
     "delivered_by": 180,
     "delivered_at": "2026-12-03T05:08:47.256Z",
     "all_delivered": true
   }
   ```
5. **Offline Sender Persistence:** Even if the sender's socket is disconnected when `POST /api/chats/delivered` runs, `delivered_at` is saved in DB so when the sender reconnects or calls `GET /api/chats` / `GET /api/chats/:id/messages`, they immediately receive the updated `delivered_at`.
6. **HTTP Response:**
   ```json
   {
     "status": 200,
     "message": "Messages marked delivered",
     "data": {
       "chat_head_id": 99,
       "delivered": [47738, 47739],
       "delivered_at": "2026-12-03T05:08:47.256Z"
     }
   }
   ```

### B. Read / Seen ACK — `PUT /api/chats/:chatId/read` (and Socket `mark_read`)
Called **only** when the recipient actually views the chat screen in the foreground (never from background push or Calculator disguise).

**Required Server Behavior:**
1. Update `message_receipts` for `chat_head_id = :chatId` and `user_id = req.user.id`:
   ```sql
   UPDATE message_receipts
   SET delivered_at = COALESCE(delivered_at, NOW()),
       read_at = NOW()
   WHERE chat_head_id = :chatId
     AND user_id = :readerId
     AND read_at IS NULL
   RETURNING message_id, delivered_at, read_at;
   ```
   > Always backfill `delivered_at = COALESCE(delivered_at, NOW())` so `delivered_at` is never `NULL` when a message is read.
2. Reset `unread_count` to `0` for `(chat_head_id, readerId)`.
3. Emit `messages_read` to **both `user:<senderId>` and `chat:<chatId>`** for each affected sender:
   ```json
   {
     "chat_head_id": 99,
     "reader_id": 180,
     "message_ids": [47738, 47739],
     "read_at": "2026-12-03T05:08:52.100Z",
     "all_read": true
   }
   ```

### C. Socket Room Architecture (Fixes Missed Real-Time Ticks)
On WebSocket authentication (`io.use` / `connection`):
1. Automatically join the socket to personal room **`user:${userId}`** (in addition to chat rooms).
2. Always emit `messages_delivered` and `messages_read` to **`user:${senderId}`** (and `chat:${chatId}`).
   - Reason: If the sender is on the Conversation List, in another chat, or just reconnected after backgrounding, emitting only to `chat:${chatId}` misses the sender if they haven't rejoined every chat room.

### D. Chat List Watermarks in `GET /api/chats` (Fixes Stale Ticks After Reconnect)
Right now, `GET /api/chats` only exposes `last_message`'s `is_delivered`/`is_read`. If User A sends a message, goes offline, User B receives & replies, and User A comes back online, `last_message` is now User B's reply — so User A never learns from `GET /api/chats` that User A's previous message was delivered/read!

**Add three chat-level fields per chat in `GET /api/chats` (scoped to `viewerId`):**
```json
{
  "id": 99,
  "last_message": { "...": "..." },
  "last_outgoing_delivered_at": "2026-12-03T05:08:47.256Z",
  "last_outgoing_read_at": "2026-12-03T05:08:52.100Z",
  "has_undelivered_incoming": false
}
```
- `last_outgoing_delivered_at`: max `created_at` of messages sent by `viewerId` in this chat that are fully delivered (all recipients have `delivered_at IS NOT NULL`).
- `last_outgoing_read_at`: max `created_at` of messages sent by `viewerId` in this chat that are fully read (all recipients have `read_at IS NOT NULL`).
- `has_undelivered_incoming`: `true` if any message in this chat from another sender still has `delivered_at IS NULL` for `viewerId`.

### E. Message Serialization (`GET /api/chats/:chatId/messages` & `POST /api/chats/:chatId/messages`)
Every serialized message object must consistently return:
- `id`
- `sender_id`
- `status`: `"sent"` | `"delivered"` | `"read"`
- `is_delivered`: boolean
- `delivered_at`: ISO-8601 UTC timestamp or `null`
- `is_read`: boolean
- `read_at`: ISO-8601 UTC timestamp or `null`
- `created_at`: ISO-8601 UTC timestamp

### F. Message Info Endpoint (`GET /api/chats/:chatId/messages/:messageId/info`)
- Returns `message`, `read_at`, `delivered_at`, `read_by`, `delivered_to`, `remaining` derived from `message_receipts` joined with `users`:
  - `read_by`: recipients where `read_at IS NOT NULL`
  - `delivered_to`: recipients where `delivered_at IS NOT NULL AND read_at IS NULL`
  - `remaining`: recipients where `delivered_at IS NULL AND read_at IS NULL`

---

## 6. Backend Verification Checklist (iOS & Android)
1. **Android — App Killed & Notifications ON:**
   - High-priority FCM (`data` + `priority: HIGH`) wakes `DeliveryAckReceiver` → `POST /api/chats/delivered` runs in ~1–2s → sender gets `messages_delivered` on `user:<senderId>` (`✓✓` grey).
2. **Android — App Killed & Notifications OFF (or Chat Muted):**
   - High-priority **data-only** FCM (`priority: HIGH`, no `notification` block, `silent: "true"`) still wakes `DeliveryAckReceiver` → `POST /api/chats/delivered` succeeds silently (`✓✓` grey, zero banner/sound).
3. **iOS — App Killed & Notifications ON:**
   - APNs alert push (`mutable-content: 1`, `alert`, `apns-push-type: alert`, `apns-priority: 10`) wakes `NotificationServiceExtension` → `POST /api/chats/delivered` succeeds (`✓✓` grey).
4. **iOS — Backgrounded & In-App Notifications OFF (or Chat Muted):**
   - Silent APNs push (`content-available: 1`, `apns-push-type: background`, `apns-priority: 5`, no `alert`/`sound`) wakes `AppDelegate` → `POST /api/chats/delivered` succeeds silently (`✓✓` grey, zero banner/sound).
5. **Sender Offline When Delivered, Then Reconnects:**
   - `GET /api/chats` returns `last_outgoing_delivered_at` / `last_outgoing_read_at` and `GET /api/chats/:id/messages` returns `is_delivered: true` / `is_read: true`.
6. **Recipient Offline (or iOS Force-Killed + OS Notifications OFF), Then Reopens App:**
   - `GET /api/chats` returns `has_undelivered_incoming: true` → client calls `POST /api/chats/delivered` → backend emits `messages_delivered` to `user:<senderId>`.
7. **Seen Flow & Group Chats:**
   - Opening chat calls `PUT /api/chats/:id/read` → backfills `delivered_at = COALESCE(delivered_at, NOW())` and sets `read_at = NOW()`, emits `messages_read` to `user:<senderId>`.
   - Group message stays single tick until all `N` recipients deliver (`all_delivered: true`), then turns blue once all `N` read (`all_read: true`).
