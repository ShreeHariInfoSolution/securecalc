# Backend Implementation Plan: Groups, QR Join Modes, Admin Roles & Media/Docs/Links APIs

**Project:** SecureCalc (`com.shis.securecalc`)  
**API Base:** `https://synqerp.com/calculatorchat/api`  
**Scope:** Backend database changes, REST APIs, strict authorization rules, Socket.IO real-time events, and push notifications for:
1. **Group Creation** (Name, Group Profile Photo, Initial Members, and QR Join Mode)
2. **Group QR Code & Invite Links** (`anyone` instant join vs `approval` admin-accepted join requests, plus QR rotation/reset)
3. **Admin Role Management** (Promote to Admin, Revoke Admin, Creator/Admin-only Group Profile & Member permissions)
4. **Group Details, Paginated Member List, and Paginated Media / Documents / Links APIs**

---

## 1. Current State & Gaps to Fix

Based on the existing app integration (`server_api_service.dart`, `chat_info_page.dart`, `deep_link_handler.dart`), the backend already has basic routes:
- `POST /api/chats/group` (creates group with `group_name`, `member_ids`, `group_avatar`)
- `GET /api/chats/:chatId` (returns group details + flat `members` + flat `media`)
- `POST /api/chats/:chatId/members` & `POST /api/chats/:chatId/members/remove`
- `DELETE /api/chats/:chatId`

### Security & Feature Gaps That Must Be Fixed
1. **Predictable Group Join Vulnerability:** Previously, group QR links used `group_id` directly (`securecalc://join?group_id=12`), allowing anyone to guess numeric IDs and call `POST /chats/:id/members` to force-join private groups.
   - **Fix:** Introduce a cryptographically random, revocable `invite_code` on each group, and restrict `POST /chats/:chatId/members` to **Group Admins only**. External users must join via `POST /chats/join` using the `invite_code`.
2. **Missing Join Approval Mode:** Groups currently have no setting for *"Anyone with QR can join"* vs *"Scan sends request -> Admin accepts/rejects"*.
3. **Missing Role & Permission Enforcement:** There is no API to promote/revoke admins, and backend permission checks are needed so **only Admins** can edit group name/photo, change join settings, manage admins, or add/remove members.
4. **Unpaginated Info & Missing Documents/Links APIs:** `GET /api/chats/:chatId` returns an unpaginated `media` list and no indexed `links` or categorized `documents` tab.

---

## 2. Role & Permission Matrix (Strict Backend Enforcement)

Every group has two member roles stored in `chat_members.role`:
- `'admin'` — Full management permissions. The user who creates the group (`chat_heads.created_by`) is automatically inserted into `chat_members` with `role = 'admin'`.
- `'member'` — Standard participant. Can read/send messages, view group details/members/media, and leave the group.

| Action | Group Creator (`admin`) | Promoted `admin` | Normal `member` | Non-member |
| :--- | :---: | :---: | :---: | :---: |
| Create group (name, photo, join_mode, initial members) | ✅ | N/A | N/A | N/A |
| Edit group name & group profile photo | ✅ | ✅ | ❌ (`403`) | ❌ (`403`) |
| Change `join_mode` (`anyone` / `approval`) | ✅ | ✅ | ❌ (`403`) | ❌ (`403`) |
| Reset / regenerate QR `invite_code` | ✅ | ✅ | ❌ (`403`) | ❌ (`403`) |
| View QR / invite link | ✅ | ✅ | Optional* | ❌ (`403`) |
| Add members directly | ✅ | ✅ | ❌ (`403`) | ❌ (`403`) |
| Remove a normal member | ✅ | ✅ | ❌ (`403`) | ❌ (`403`) |
| Promote a member to `admin` | ✅ | ✅ | ❌ (`403`) | ❌ (`403`) |
| Revoke `admin` role back to `member` | ✅ | ✅** | ❌ (`403`) | ❌ (`403`) |
| View / Approve / Reject join requests | ✅ | ✅ | ❌ (`403`) | ❌ (`403`) |
| Delete / Dissolve group for all | ✅ | ✅ (or Creator-only) | ❌ (`403`) | ❌ (`403`) |
| Leave group | ✅*** | ✅*** | ✅ | ❌ (`403`) |

> **Notes on Edge Cases:**
> - **\*Invite visibility:** By default, return `invite_code` / `invite_url` to **Admins** (and optionally to all members only when `join_mode === 'anyone'`). Recommend exposing `allow_member_invites` (boolean, default `false` when `join_mode === 'approval'`).
> - **\*\*Creator protection & Last-Admin guard:**
>   1. **Never allow a group to have 0 admins.** If the user being demoted is the only remaining `admin`, reject with `400 Bad Request` (`"Assign another admin before revoking your admin role"`).
>   2. **Creator protection (Recommended):** A newly promoted admin should **not** be able to revoke or remove the original group creator (`chat_heads.created_by`). Only the creator can step down / leave voluntarily.
> - **\*\*\*Leaving as last admin:** If the last remaining admin calls `POST /leave` and other members exist, either auto-promote the earliest-joined remaining member to `'admin'` in the same DB transaction, or require them to promote someone first (`409 Conflict`, code `LAST_ADMIN_MUST_TRANSFER`). Auto-promoting the earliest-joined member guarantees WhatsApp-like smooth UX.

---

## 3. Database Schema Changes (MySQL / PostgreSQL)

### A. Update `chat_heads` (or `chats`) table
```sql
ALTER TABLE chat_heads
  ADD COLUMN join_mode VARCHAR(20) NOT NULL DEFAULT 'anyone', -- 'anyone' | 'approval'
  ADD COLUMN invite_code VARCHAR(64) NULL,
  ADD COLUMN invite_created_at TIMESTAMP NULL,
  ADD COLUMN invite_created_by INT NULL,
  ADD COLUMN description VARCHAR(500) NULL DEFAULT NULL;

CREATE UNIQUE INDEX idx_chat_heads_invite_code ON chat_heads (invite_code);
```
- Backfill existing groups: generate a unique random `invite_code` (e.g., `crypto.randomBytes(16).toString('base64url')`) for every existing row where `is_group = 1 AND invite_code IS NULL`.

### B. Verify/Update `chat_members` table
Ensure `chat_members` has:
```sql
ALTER TABLE chat_members
  ADD COLUMN role VARCHAR(20) NOT NULL DEFAULT 'member', -- 'admin' | 'member'
  ADD COLUMN added_by INT NULL,
  ADD COLUMN joined_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP;

CREATE INDEX idx_chat_members_chat_role ON chat_members (chat_head_id, role);
```
- Backfill existing groups: set `role = 'admin'` where `chat_members.user_id = chat_heads.created_by`.

### C. Create `group_join_requests` table
```sql
CREATE TABLE group_join_requests (
  id BIGINT AUTO_INCREMENT PRIMARY KEY,
  chat_head_id INT NOT NULL,
  user_id INT NOT NULL,
  invite_code_used VARCHAR(64) NULL,
  status VARCHAR(20) NOT NULL DEFAULT 'pending', -- 'pending' | 'approved' | 'rejected' | 'cancelled'
  reviewed_by INT NULL,
  reviewed_at TIMESTAMP NULL,
  created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,

  INDEX idx_gjr_chat_status (chat_head_id, status, created_at),
  INDEX idx_gjr_user_status (user_id, status),
  CONSTRAINT fk_gjr_chat FOREIGN KEY (chat_head_id) REFERENCES chat_heads(id) ON DELETE CASCADE,
  CONSTRAINT fk_gjr_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
);
```
> **Rule:** A user may only have **one** active `'pending'` request per `(chat_head_id, user_id)` at a time. Enforce in app transaction (or via partial unique index / `pending_key`). If the user was previously rejected and scans again later, update/create a fresh `'pending'` request cleanly.

### D. Optional `chat_shared_links` table (for the Group `Links` tab)
> **Important E2EE Context:** SecureCalc encrypts message text on the client with `ENC:v1:<base64>` (`E2eCryptoService`). The server **cannot** read plaintext URLs inside `ENC:v1:...` payloads!
> Therefore, to power the **Links** tab reliably on the backend, accept an optional `links` metadata array on `POST /api/chats/:chatId/messages` (and also parse plaintext messages if `ciphertext` does not start with `ENC:v1:`).

```sql
CREATE TABLE chat_shared_links (
  id BIGINT AUTO_INCREMENT PRIMARY KEY,
  chat_head_id INT NOT NULL,
  message_id BIGINT NOT NULL,
  sender_id INT NOT NULL,
  url TEXT NOT NULL,           -- Plain URL or ENC:v1:... encrypted URL string
  domain VARCHAR(255) NULL,
  title VARCHAR(255) NULL,
  created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,

  INDEX idx_csl_chat_created (chat_head_id, created_at DESC),
  INDEX idx_csl_message (message_id)
);
```

---

## 4. QR Code & Deep Link Format

All group QR codes and share links must use the opaque `invite_code` (never raw `group_id` alone):
- **Primary QR / App Deep Link:**
  `securecalc://join?code=<invite_code>&v=1`
- **HTTPS Fallback Link:**
  `https://realragnardev-dotcom.github.io/join?code=<invite_code>&v=1`

*(Note: While rolling out, if `group_id` is passed by old app versions without `code`, you may either reject with `400` prompting an app update or treat it only if needed—do **not** allow raw `group_id` to bypass `'approval'` mode.)*

---

## 5. REST API Specifications

All endpoints require `Authorization: Bearer <jwt>` unless noted. Follow existing `{ "success": true, "data": ... }` response wrapping.

---

### 5.1 Group Creation & Profile Management

#### 1) `POST /api/chats/group` — Create Group
Support **both** `multipart/form-data` (so user can upload a group profile photo directly during creation, matching `PUT /api/users/me`) **and** `application/json`.

**Request Fields (`multipart/form-data` or JSON):**
- `group_name` (string, required, 1–80 chars)
- `join_mode` (string, optional: `'anyone'` | `'approval'`, default `'anyone'`)
- `member_ids` (JSON array of ints e.g. `[12, 18]`, or form-field JSON string `"[12, 18]"`, optional — creator is always included automatically; empty array is allowed!)
- `group_avatar` / `group_image` (file upload in multipart, or string path/URL in JSON, optional)

**Backend Logic (Single DB Transaction):**
1. Validate `group_name` non-empty and `join_mode` in `['anyone', 'approval']`.
2. Save uploaded group image (if provided) and store relative path/URL in `chat_heads.group_avatar`.
3. Generate unique `invite_code` (`24`–`32` chars URL-safe).
4. Insert `chat_heads` (`is_group = 1`, `created_by = currentUserId`, `join_mode`, `invite_code`, `invite_created_by = currentUserId`, `invite_created_at = NOW()`).
5. Insert creator into `chat_members` with `role = 'admin'`, `added_by = currentUserId`.
6. Deduplicate valid `member_ids` (excluding creator, ignoring blocked/non-existent users if any) and insert each with `role = 'member'`, `added_by = currentUserId`.
7. Insert a system message: `"{creatorName} created group \"{groupName}\""` (`msg_type = 'system'`).
8. Emit Socket.IO event `group_created` / `chat_created` to all added members so the group appears live in their chat list, and send silent/alert push notification.

**Response (`201 Created`):** Return full Group Details object (same shape as `GET /api/chats/:chatId`).

---

#### 2) `PATCH /api/chats/:chatId` (also alias `PUT /api/chats/:chatId`) — Update Group Name, Photo & Join Mode
**Authorization:** Caller must be an active member of `chatId` **AND** `role === 'admin'` (or `403 Forbidden`).

**Request (`multipart/form-data` or JSON):**
- `group_name` (string, optional, 1–80 chars)
- `join_mode` (string, optional: `'anyone'` | `'approval'`)
- `group_avatar` / `group_image` (file upload, optional)
- `remove_avatar` (`true` / `'1'`, optional — clears `group_avatar` to `NULL`)

**Backend Logic:**
1. Verify caller is `'admin'` in `chat_members`.
2. Update only the provided fields.
3. Insert system message(s) for visible changes (e.g., `"{adminName} changed the group name to \"{newName}\""`, `"{adminName} updated the group icon"`, `"{adminName} changed join setting to Admin Approval Required"`).
4. Emit Socket.IO `group_updated` + `new_message` (the system message) to all group members.

**Response (`200 OK`):** Updated Group Details object.

---

#### 3) `DELETE /api/chats/:chatId/avatar` — Remove Group Photo (Optional convenience alias)
**Authorization:** Admin only. Sets `group_avatar = NULL`, emits `group_updated`.

---

### 5.2 Group Details & Paginated Member List

#### 4) `GET /api/chats/:chatId` — Get Group Details
**Authorization:** Active group member only (`403` otherwise).

**Response (`200 OK`):**
```json
{
  "success": true,
  "data": {
    "id": 42,
    "is_group": true,
    "group_name": "Design Team",
    "group_avatar": "/uploads/groups/group_42_173374.jpg",
    "description": null,
    "created_by": 5,
    "created_at": "2026-12-09T12:15:00.000Z",
    "join_mode": "approval",
    "my_role": "admin",
    "is_creator": true,
    "invite_code": "k9XpL2mQ8vR4tZ7wN1cB5yH3",
    "invite_url": "securecalc://join?code=k9XpL2mQ8vR4tZ7wN1cB5yH3&v=1",
    "pending_requests_count": 3,
    "total_members": 14,
    "admin_count": 2,
    "media_counts": {
      "media": 28,
      "documents": 9,
      "links": 15
    },
    "media_total": 37,
    "disappear_type": 0,
    "is_locked": false,
    "members": [
      {
        "id": 5,
        "name": "Harsh Patel",
        "phone": "+91...",
        "avatar": "/uploads/avatars/u5.jpg",
        "role": "admin",
        "is_creator": true,
        "joined_at": "2026-12-09T12:15:00.000Z",
        "is_online": true,
        "last_seen_at": "2026-12-09T12:20:00.000Z"
      }
    ],
    "media": []
  }
}
```
> **Important:**
> - Only include `invite_code`, `invite_url`, and real `pending_requests_count` when `my_role === 'admin'` (or include `invite_code`/`invite_url` for members only if `join_mode === 'anyone'`; set to `null` otherwise).
> - Keep `members` sorted: **Creator/Admins first**, then by `joined_at ASC` / `name ASC`.
> - Keep `media` (recent 6–10 items) populated for backwards compatibility with existing `chat_info_page.dart`, while new UI uses the dedicated paginated `/media` endpoint below.

---

#### 5) `GET /api/chats/:chatId/members` — Paginated Group Member List
**Authorization:** Active group member only.

**Query Params:**
- `page` (default `1`)
- `limit` (default `30`, max `100`)
- `search` (optional, matches `name` or `phone`)
- `role` (optional: `'admin'` | `'member'`)

**Response (`200 OK`):**
```json
{
  "success": true,
  "data": {
    "items": [
      {
        "id": 5,
        "name": "Harsh Patel",
        "phone": "+91...",
        "avatar": "/uploads/avatars/u5.jpg",
        "role": "admin",
        "is_creator": true,
        "added_by": 5,
        "joined_at": "2026-12-09T12:15:00.000Z",
        "is_online": true,
        "last_seen_at": "2026-12-09T12:20:00.000Z"
      }
    ],
    "pagination": {
      "page": 1,
      "limit": 30,
      "total": 14,
      "has_more": false
    }
  }
}
```

---

### 5.3 Admin Role Management & Member Actions

#### 6) `PUT /api/chats/:chatId/members/:userId/role` — Promote or Revoke Admin
**Authorization:** Caller must be `'admin'` in `chatId`.

**Request Body:**
```json
{
  "role": "admin" // "admin" | "member"
}
```
**Validation & Business Rules:**
1. `targetUser` must be an active member of `chatId` (`404` if not).
2. Role must be `'admin'` or `'member'` (`400` otherwise).
3. If `role === 'member'` (revoking admin):
   - If `targetUserId === chat_heads.created_by` and `callerId !== targetUserId`: return `403` (`"Cannot revoke admin role from the group creator"`).
   - Count active admins (`SELECT COUNT(*) FROM chat_members WHERE chat_head_id = ? AND role = 'admin'`). If `count <= 1` and `targetUser` is currently `'admin'`: return `400` (`"Group must have at least one admin"`).
4. Update `chat_members.role`.
5. Insert system message (`"{callerName} made {targetName} an admin"` or `"{callerName} removed {targetName} as admin"`).
6. Emit Socket.IO `group_role_updated` + `new_message` to all members.

**Response (`200 OK`):**
```json
{
  "success": true,
  "data": {
    "chat_head_id": 42,
    "user_id": 18,
    "role": "admin"
  }
}
```

---

#### 7) `POST /api/chats/:chatId/members` — Add Members Directly
**Authorization:** **Admin only (`403` if caller is `'member'`)**.

**Request Body:** `{ "user_ids": [18, 22] }`
**Rules:**
- Skip users already in `chat_members`.
- Insert with `role = 'member'`, `added_by = callerId`.
- If any added user previously had a `'pending'` row in `group_join_requests`, mark it `'approved'` automatically.
- Insert system message (`"{adminName} added {names}"`), emit `group_members_updated` + `group_added` to newly added users + push notification.

---

#### 8) `POST /api/chats/:chatId/members/remove` (and alias `DELETE /api/chats/:chatId/members/:userId`) — Remove Member
**Authorization:**
- Caller is `'admin'` (removing someone else), OR caller is removing themselves (`userId === callerId`, same as leaving).
- **Creator guard:** A promoted admin cannot kick `chat_heads.created_by` (`403`).
- Delete from `chat_members`, insert system message (`"{adminName} removed {targetName}"`), emit `group_members_updated` to group + `group_removed` to removed user.
- **Note:** Removed user should still retain read-only local/archived history if desired, or lose ability to send/fetch new messages (`403` on `POST /messages` and `POST /chats/join` unless re-invited).

---

#### 9) `POST /api/chats/:chatId/leave` — Leave Group
**Authorization:** Any active member.
**Rules:**
1. If caller is an `'admin'`, check count of other admins in `chat_members`.
2. If caller is the **last admin** and other members remain: automatically promote the earliest-joined remaining member (`ORDER BY joined_at ASC LIMIT 1`) to `'admin'` and log a system message.
3. Delete caller from `chat_members`.
4. If `0` members remain in the group: soft-delete/archive the empty group.
5. Otherwise insert system message (`"{userName} left the group"`), emit `group_members_updated`.

---

### 5.4 Group QR Code, Join Preview, Join Execution & Approval Requests

#### 10) `GET /api/chats/join/preview?code=<invite_code>` — Preview Group Before Joining
Used right after scanning a Group QR code or opening a group invite link so the user sees the Group Name, Photo, Member Count, Join Mode (`anyone` vs `approval`), and whether they are already a member or already requested.

**Response (`200 OK`):**
```json
{
  "success": true,
  "data": {
    "chat_head_id": 42,
    "group_name": "Design Team",
    "group_avatar": "/uploads/groups/group_42_173374.jpg",
    "total_members": 14,
    "join_mode": "approval",
    "is_member": false,
    "my_request_status": "none" // "none" | "pending" | "rejected"
  }
}
```
- If `invite_code` does not exist or was reset: return `404 Not Found` (`"This invite link is invalid or has expired"`).

---

#### 11) `POST /api/chats/join` — Join Group or Send Join Request via QR / Code
**Request Body:**
```json
{
  "code": "k9XpL2mQ8vR4tZ7wN1cB5yH3"
}
```
**Backend Logic:**
1. Lookup group by `invite_code` (`is_group = 1`). Return `404` if invalid/expired.
2. Check if caller is already in `chat_members`:
   - If already a member, return `200 OK` with `{ "status": "already_member", "chat": <GroupDetails> }`.
3. **Case A: `join_mode === 'anyone'`:**
   - Insert caller into `chat_members` (`role = 'member'`, `added_by = invite_created_by`).
   - If any stale `'pending'` request existed, mark `'approved'`.
   - Insert system message: `"{userName} joined via invite link"`.
   - Emit Socket.IO `group_members_updated` + `new_message` to group members.
   - Return `200 OK`:
     ```json
     {
       "success": true,
       "data": {
         "status": "joined",
         "chat": { "...": "full group details" }
       }
     }
     ```
4. **Case B: `join_mode === 'approval'`:**
   - Check if a `'pending'` row already exists in `group_join_requests` for `(chat_head_id, callerId)`:
     - If yes, return `200 OK` `{ "status": "pending_approval", "request_id": existing.id, "already_requested": true }`.
   - Otherwise insert a new `'pending'` row into `group_join_requests`.
   - **Notify all group admins:**
     - Emit Socket.IO event `group_join_request` to every active `'admin'` of that group.
     - Send FCM / APNs push notification (`type: "group_join_request"`, `chat_head_id`, `group_name`, `requester_name`) to every `'admin'`!
   - Return `202 Accepted` (or `200 OK`):
     ```json
     {
       "success": true,
       "data": {
         "status": "pending_approval",
         "request_id": 91,
         "chat_head_id": 42,
         "group_name": "Design Team",
         "message": "Join request sent. Waiting for an admin to approve."
       }
     }
     ```

---

#### 12) `POST /api/chats/:chatId/invite/reset` — Reset / Rotate Group QR Code
**Authorization:** Admin only.
- Generates a new random `invite_code` and updates `invite_created_at`, `invite_created_by`.
- All old QR codes & links immediately become invalid (`404`).
- Emit `group_updated` to admins.
- **Response (`200 OK`):** `{ "invite_code": "...", "invite_url": "securecalc://join?code=...&v=1" }`.

---

#### 13) `GET /api/chats/:chatId/join-requests` — List Pending Join Requests
**Authorization:** Admin only (`403` for normal members).
- Query params: `status` (default `'pending'`), `page`, `limit`.
- **Response (`200 OK`):**
```json
{
  "success": true,
  "data": {
    "items": [
      {
        "id": 91,
        "chat_head_id": 42,
        "status": "pending",
        "created_at": "2026-12-09T12:25:00.000Z",
        "user": {
          "id": 31,
          "name": "Aarav Shah",
          "phone": "+91...",
          "avatar": "/uploads/avatars/u31.jpg"
        }
      }
    ],
    "pagination": { "page": 1, "limit": 30, "total": 1, "has_more": false }
  }
}
```

---

#### 14) `POST /api/chats/:chatId/join-requests/:requestId/approve` — Approve Join Request
**Authorization:** Admin only.
**Backend Logic (Transaction):**
1. Lock/verify `group_join_requests` row belongs to `chatId` and `status === 'pending'`.
2. Update request: `status = 'approved'`, `reviewed_by = adminId`, `reviewed_at = NOW()`.
3. Insert requester into `chat_members` (`role = 'member'`, `added_by = adminId`, `ON DUPLICATE KEY` safe).
4. Insert system message: `"{requesterName} joined the group (approved by {adminName})"`.
5. Emit Socket.IO:
   - `group_join_request_reviewed` (`{ chat_head_id, request_id, user_id, status: "approved", reviewed_by }`) to all admins + the requester!
   - `group_members_updated` & `new_message` to all group members.
6. Send push notification to the requester: `"Request Approved — You joined {groupName}"` (`type: "group_join_approved"`, `chat_head_id`).

---

#### 15) `POST /api/chats/:chatId/join-requests/:requestId/reject` — Reject Join Request
**Authorization:** Admin only.
**Backend Logic:**
1. Verify row belongs to `chatId` and `status === 'pending'`.
2. Update request: `status = 'rejected'`, `reviewed_by = adminId`, `reviewed_at = NOW()`.
3. Emit Socket.IO `group_join_request_reviewed` (`status: "rejected"`) to admins + requester.
4. Requester is **not** added to `chat_members`.

---

#### 16) `DELETE /api/chats/:chatId/join-requests/me` — Cancel Own Pending Request
**Authorization:** Any authenticated user with a `'pending'` request for `chatId`.
- Marks request `'cancelled'`, emits `group_join_request_reviewed` (`status: "cancelled"`) to admins so their badge count decrements immediately.

---

### 5.5 Paginated Group Media, Documents & Links API

#### 17) `GET /api/chats/:chatId/media` — Paginated Media, Documents & Links
Works identically for **both Group chats and 1-to-1 chats** (so `ChatMediaGalleryPage` can fetch real server-paginated tabs instead of scanning only in-memory messages).

**Authorization:** Caller must be an active member of `chatId`.
**Important Filtering Rule:** Exclude messages where `deleted_for_everyone = 1` OR deleted specifically for `callerId`.

**Query Params:**
- `tab` (required: `'media'` | `'documents'` | `'links'`)
- `page` (default `1`)
- `limit` (default `30`, max `100`)

**Tab Behavior:**
1. **`tab=media`** (Photos & Videos):
   - Filter messages with `msg_type IN ('image', 'video')` or MIME/extension matching image/video (`jpg, jpeg, png, webp, gif, heic, mp4, mov, m4v, mkv`).
2. **`tab=documents`** (Files, PDFs, Office Docs, Audio/Voice):
   - Filter messages with `msg_type IN ('document', 'file', 'audio', 'voice')` or non-image/video attachments (`pdf, doc, docx, xls, xlsx, ppt, pptx, txt, zip, m4a, mp3, wav, ogg`).
3. **`tab=links`** (Shared Links):
   - Query `chat_shared_links` ordered by `created_at DESC` (joined with `messages` & `users` for sender info).

**Unified Response (`200 OK`):**
```json
{
  "success": true,
  "data": {
    "tab": "media",
    "counts": {
      "media": 28,
      "documents": 9,
      "links": 15
    },
    "items": [
      {
        "id": 812,
        "message_id": 9410,
        "sender_id": 5,
        "sender_name": "Harsh Patel",
        "sender_avatar": "/uploads/avatars/u5.jpg",
        "kind": "image",
        "file_path": "/uploads/chat_42/img_9410.enc",
        "url": "https://synqerp.com/calculatorchat/uploads/chat_42/img_9410.enc",
        "thumbnail_url": null,
        "file_name": "IMG_2026.jpg",
        "file_type": "image/jpeg",
        "file_size": 482910,
        "is_saved": false,
        "created_at": "2026-12-09T11:42:00.000Z"
      }
    ],
    "pagination": {
      "page": 1,
      "limit": 30,
      "total": 28,
      "has_more": false
    }
  }
}
```
*(For `tab=links`, each item contains `id`, `message_id`, `sender_id`, `sender_name`, `sender_avatar`, `url`, `domain`, `title`, `created_at`.)*

#### Update to `POST /api/chats/:chatId/messages` (for Links Indexing with E2EE)
- Accept an optional `links` array in the send-message payload:
  ```json
  "links": [
    { "url": "ENC:v1:...", "domain": "example.com", "title": "..." }
  ]
  ```
- Also, if `ciphertext` / `message` is **not** `ENC:v1:...`-encrypted, extract `https?://...` URLs server-side on save and insert into `chat_shared_links` automatically.
- When a message is deleted (`delete_type = 2` for everyone), also delete/hide its rows in `chat_shared_links`.

---

## 6. Real-Time Socket.IO Events (Server -> Client)

Emit to each relevant member's personal Socket.IO room (`user_${userId}`) and/or chat room (`chat_${chatHeadId}`):

| Event Name | Recipients | Payload |
| :--- | :--- | :--- |
| `group_created` | All initial members | `{ chat_head_id, chat: <GroupDetails> }` |
| `group_updated` | All active members | `{ chat_head_id, group_name, group_avatar, join_mode, invite_code? }` |
| `group_members_updated` | All active members (+ newly added) | `{ chat_head_id, action: "added"\|"removed"\|"joined"\|"left", user_ids: [...], total_members }` |
| `group_role_updated` | All active members | `{ chat_head_id, user_id, role: "admin"\|"member", updated_by }` |
| `group_join_request` | All active **admins** | `{ chat_head_id, request_id, user: { id, name, avatar }, pending_requests_count, created_at }` |
| `group_join_request_reviewed` | All **admins** + requester | `{ chat_head_id, request_id, user_id, status: "approved"\|"rejected"\|"cancelled", pending_requests_count }` |
| `group_removed` | Removed user | `{ chat_head_id, removed_by }` |

---

## 7. Group Message Receipts & Deletion Consistency

Check existing `message_receipts` logic (`BACKEND_MESSAGE_STATUS_PLAN.md`) when group membership changes:
1. When a member **joins** later, do **not** retroactively add `message_receipts` for old messages sent before they joined (otherwise old messages' `is_delivered`/`is_read` counts would suddenly break).
2. When a member is **removed** or **leaves**, either keep existing receipts immutable or exclude the removed user only for future messages.
3. All new messages after join/removal must compute recipient receipts strictly from the **current** `chat_members` set at send time (excluding sender).

---

## 8. Implementation Checklist for Backend Team

1. **DB Migrations:**
   - [ ] Add `join_mode`, `invite_code`, `invite_created_at`, `invite_created_by`, `description` to `chat_heads` + backfill `invite_code` for existing groups.
   - [ ] Verify `role`, `added_by`, `joined_at` on `chat_members` + backfill creator rows to `'admin'`.
   - [ ] Create `group_join_requests` table.
   - [ ] Create `chat_shared_links` table.
2. **Auth & Permissions Middleware:**
   - [ ] Build reusable `requireGroupMember(chatId, userId)` and `requireGroupAdmin(chatId, userId)` helpers.
   - [ ] Lock `POST /chats/:chatId/members`, `PATCH /chats/:chatId`, `POST /chats/:chatId/invite/reset`, `PUT /chats/:chatId/members/:userId/role`, and all `/join-requests` review endpoints behind `requireGroupAdmin`.
3. **Endpoints:**
   - [ ] Upgrade `POST /api/chats/group` (multipart group image + `join_mode` + `invite_code` + creator `'admin'` + empty `member_ids` allowed).
   - [ ] Add `PATCH /api/chats/:chatId` (name, avatar, `remove_avatar`, `join_mode`).
   - [ ] Upgrade `GET /api/chats/:chatId` + add `GET /api/chats/:chatId/members`.
   - [ ] Add `PUT /api/chats/:chatId/members/:userId/role` & `POST /api/chats/:chatId/leave`.
   - [ ] Add `GET /api/chats/join/preview`, `POST /api/chats/join`, `POST /api/chats/:chatId/invite/reset`.
   - [ ] Add `GET /api/chats/:chatId/join-requests`, `POST .../approve`, `POST .../reject`, `DELETE .../me`.
   - [ ] Add `GET /api/chats/:chatId/media?tab=media|documents|links&page=...&limit=...` + index `links` on `POST /api/chats/:chatId/messages`.
4. **Socket.IO & Push:**
   - [ ] Emit all 7 group lifecycle socket events above.
   - [ ] Send FCM / APNs push to admins on `group_join_request` and to requester on `group_join_approved`.

---

## 9. Planned Frontend Integration (Next Phase After Backend Is Ready)

Once the backend team confirms these endpoints are live:
1. **`+` Button Menu (`conversation_list_page.dart`):** Show native Apple Liquid Glass popup menu with **New Chat** (opens Create Chat bottom sheet) and **New Group** (opens Create Group bottom sheet).
2. **Create Group Bottom Sheet:** Group photo picker + Group name + Join Mode toggle (*Anyone via QR/Link* vs *Admin Approval Required*) + member multi-select.
3. **Group QR & Scanner (`share_qr_page.dart`, `scan_qr_page.dart`, `deep_link_handler.dart`):** Render `securecalc://join?code=...`, preview group details on scan/deep-link, and either join immediately or show *"Request Sent to Admins"* confirmation.
4. **Group Info Screen (`chat_info_page.dart`) & Media/Docs/Links (`chat_media_gallery_page.dart`):** Admin-only edit group name/photo/join-mode, Pending Join Requests manager (Accept/Reject), Make Admin / Revoke Admin / Remove Member actions, Reset QR button, and backend-paginated Media / Documents / Links tabs.
