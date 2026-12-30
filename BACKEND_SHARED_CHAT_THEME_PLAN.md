# Shared chat themes and instant profile privacy

**Backend handoff · SecureCalc · Proposed contract**

When either participant changes a conversation’s wallpaper or bubble color, both participants should see the change immediately. It must survive a restart, a reinstall and a switch to another device. One Save action should make one request, including when both values change.

The [profile privacy section](#instant-profile-hiding-for-one-viewer) covers the separate Hide my profile action. Its access rules apply even when shared themes are disabled.

## Protect the live app first

**Deploy with shared themes disabled by default.** Keep the current API contract for every installed client. A later app release can explicitly opt in. This is a proposed capability check, not a header the live app sends today.

The current Flutter source reads `data.items` and already interprets `background_image`, `backgroundImage`, `background_url` and `backgroundUrl`. It also sends image-only PUT and DELETE requests. Simply adding a recognized key can change the wallpaper on an older client. Changing the meaning of an existing upload could share a photo the sender expected to keep private. The published binaries still need testing.

| Server flag | Client request | Required behavior |
| --- | --- | --- |
| Off | Existing client, no capability | Serve the exact legacy reads, writes and socket behavior. |
| On | Existing client, no capability | Continue serving the exact legacy contract, including the original visibility of uploads and deletes. |
| Off | New client sends `X-Chat-Theme-Version: 1` | Serve legacy reads. Reject explicitly shared writes with HTTP 409 and code `SHARED_THEME_DISABLED`. Never silently save them as personal edits. |
| On | New client sends `X-Chat-Theme-Version: 1` | Add the five fields below and enable shared writes for eligible chats. |

Apply this check consistently to list, locked list, details, PUT and DELETE. Use the existing authenticated routes. Preserve existing supported requests without the header. Reject new shared-only fields without opt-in before processing any file. Keep personal and shared storage separate. An old client deleting a personal wallpaper must never delete a shared one.

Forward the header through the gateway, isolate cached responses by authenticated viewer and capability, and avoid caching personalized responses in shared proxies. Use a server flag scoped to a conversation during pilot testing so both participants are eligible together. An opt-in header selects a contract and never grants permission.

### Exact change to the supplied Chat Head List

Keep the root `status` (integer), `message` (string) and `data` (object). Preserve `data.viewer_id`, `locked_count`, `page`, `limit`, `total`, `total_pages`, `has_more` and the `items` array in their current locations and types. Keep the same order, IDs, page boundaries and existing null values for identical data. Do not move pagination or rename `items`.

With only the theme capability enabled, append these five sibling keys to **each** `data.items[i]` object. Keep the original chat properties, `members[]` objects and `last_message` exactly as returned, including encrypted strings, file references and call fields. The fragment below shows the additions for an untouched chat, not a replacement item.

```json
{
  "background_url": null,
  "bubble_color": null,
  "theme_version": 0,
  "theme_updated_at": null,
  "theme_updated_by": null
}
```

| New item key | JSON type | Meaning |
| --- | --- | --- |
| `background_url` | string or null | Authorized media URL or path. Never use an object, base64 data, empty string or the text "null". |
| `bubble_color` | string or null | Uppercase `#RRGGBB` or null for fallback. |
| `theme_version` | nonnegative integer | Starts at 0. Serialize database BIGINT as a safe JSON integer, never a decimal string. |
| `theme_updated_at` | string or null | UTC ISO 8601 timestamp of the last shared edit. |
| `theme_updated_by` | integer or null | Authenticated editor ID, matching the existing numeric member ID type. |

Missing keys indicate a legacy response. Explicit nulls in a complete versioned response clear the corresponding shared value. A failed theme lookup must not fabricate a reset or prevent opening the chat list. Serve the unchanged legacy response if the optional theme read fails, record the failure and leave cached shared state intact. Keep ordinary chat authorization failures unchanged.

## What changes for opted-in clients

The supplied Chat Head List response has 16 entries under `data.items`. None includes wallpaper or bubble color. The app already uploads a file named `background_image` to `PUT /api/chats/:chatId/background`, removes it with `DELETE` on that path and listens for `chat_updated`. Bubble colors are currently saved on the device.

1. Store one shared theme per chat ID. Both participants read and edit that same record.
2. Extend the existing multipart PUT to accept an optional image and an optional `bubble_color`. Preserve existing image-only uploads and DELETE.
3. Include the current theme in every chat list item, chat detail response, successful update response and real-time notification. No extra request per chat is needed.
4. Deploy and verify the API with two accounts before the Flutter changes begin.

**Proposed display rule.** Each participant sees the shared color on their own outgoing bubbles. Incoming bubbles keep their normal contrast, matching the current app. The shared image fills the chat background for everyone. Global appearance settings, dimming and built-in local presets stay personal for this release. A shared value takes precedence over the corresponding personal setting. Clearing it restores that person’s fallback.

## One independent theme per chat head

Use the chat head ID from `data.items[i].id` as the theme key. The numbers 180 and 577 are member IDs. Their direct conversation in the supplied response has **chat head ID 85**. Either member can update it with `PUT /api/chats/85/background`. Both members receive the same wallpaper and bubble color for chat 85.

The following example uses the supplied chat IDs and illustrative theme values.

| Chat head ID | Members | Wallpaper | Bubble color |
| --- | --- | --- | --- |
| 85 | 180 and 577 | Beach photo | `#10B981` |
| 43 | 180 and 46 | Mountain photo | `#6366F1` |
| 77 | 180, 43 and 46 | No shared wallpaper | Default |

- If 577 changes the color in chat 85, both 180 and 577 see the new color there. Chat 85 keeps its beach photo. Chat 43 keeps its mountain photo and purple bubbles. Group 77 keeps its defaults.
- Scope every read, update, reset and version increment to one chat head ID. Use member IDs for authorization and delivery only. Never write a theme to a user profile or global appearance preference.
- Include the chat head ID in each event. Each device should update only the matching conversation, even if another chat is open. Scope the local theme cache by signed-in account and chat head ID. Compare versions only within the same chat.
- Resetting both values in chat 85 restores the personal fallbacks for that chat alone. No other chat loses its settings.

## Storage and migration

Use the existing chat head table or a one-to-one theme table with a unique foreign key to the chat head. Inspect the current background handler and schema before migrating. Reuse existing shared storage where possible.

| Stored value | PostgreSQL type | Purpose |
| --- | --- | --- |
| Background asset reference | Existing media key or nullable text | Return the authorized image path as `background_url`. |
| `bubble_color` | Nullable varchar(7) | Opaque sRGB hex such as `#6366F1`. Null uses the local default. |
| `theme_version` | BIGINT, default 0, non-null | Increases once for each committed theme change. |
| `theme_updated_at` | Nullable timestamptz | UTC timestamp for the last change. |
| `theme_updated_by` | Nullable user ID matching the users table | Set from the authenticated session. |

- Preserve existing shared backgrounds. If the current API stores personal images per user, keep them private. Never publish someone’s previous private photo to the other participant during migration. Start those chats with a null shared background until a member explicitly shares one.
- New chats start with both values null and version 0. Existing local bubble colors stay local until a user selects a shared color.
- Read the shared fields in the chat list query, using a left join if needed. Keep pagination, filtering, unread totals and locked chat visibility unchanged. Avoid a separate theme query per item.
- Keep theme timestamps independent of message ordering. Changing a theme must not move the chat, change its last message, increment unread counts or mark messages read.

## Extend the existing write endpoint

`PUT /api/chats/:chatId/background` with bearer authentication and `multipart/form-data`. The upload middleware must accept requests containing only text fields. All fields are optional individually. At least one change must be requested.

| Form field | Accepted input | Effect |
| --- | --- | --- |
| `background_image` | One image file | Replace the shared wallpaper. |
| `bubble_color` | String matching `^#[0-9A-Fa-f]{6}$` | Normalize to uppercase and replace the shared color. |
| `remove_background` | Text `true` | Clear the wallpaper only. |
| `reset_bubble_color` | Text `true` | Clear the color only. |

An omitted field preserves its current value. A false reset flag has no effect. Reject empty values, literal strings such as `"null"`, duplicate fields, invalid flags, and setting and clearing the same field together. Validate the complete request before changing either value.

| User action | Multipart fields to send |
| --- | --- |
| Change only the wallpaper | `background_image=@photo.jpg` |
| Change only the color | `bubble_color=#10B981` |
| Change both together | `background_image=@photo.jpg` and `bubble_color=#10B981` |
| Clear wallpaper, keep color | `remove_background=true` |
| Clear color, keep wallpaper | `reset_bubble_color=true` |
| Reset both | `remove_background=true` and `reset_bubble_color=true` |

For opted-in requests, keep `DELETE /api/chats/:chatId/background` equivalent to clearing the wallpaper alone. Preserve its existing 200 or 204 behavior. A 204 has no body. Emit the updated state when an actual change occurs.

### Example request

```sh
curl --request PUT "$API_BASE/chats/$CHAT_ID/background" \
  --header "Authorization: Bearer $TOKEN" \
  --header "X-Chat-Theme-Version: 1" \
  --form 'background_image=@photo.jpg' \
  --form-string 'bubble_color=#10B981'
```

Here `API_BASE` ends in `/api`. For a color-only request omit the image line.

### Successful PUT response

```json
{
  "status": 200,
  "message": "Chat theme updated",
  "data": {
    "id": 85,
    "background_url": "/api/uploads/backgrounds/unique-asset-id.jpg",
    "bubble_color": "#10B981",
    "theme_version": 7,
    "theme_updated_at": "2026-12-17T12:00:00.000Z",
    "theme_updated_by": 180
  }
}
```

The path is illustrative. Return the actual accessible media route. The image upload field remains `background_image`. Use `background_url` consistently for reading. Keep legacy aliases on legacy responses. Never mix conflicting personal and shared URL aliases on an opted-in item. If the file service returns encrypted binary data, document the existing download and decoding procedure for Flutter.

## Chat list and detail responses

Add the fields directly beside `id` on each object in `GET /api/chats` → `data.items[]`, each item in `GET /api/chats/locked`, and the object returned by `GET /api/chats/:chatId`. Keep all existing fields and response envelopes. The following abbreviated example shows a customized chat and a reset chat.

```json
{
  "status": 200,
  "message": "Chat Head List",
  "data": {
    "viewer_id": 180,
    "locked_count": 0,
    "items": [
      {
        "id": 85,
        "background_url": "/api/uploads/backgrounds/unique-asset-id.jpg",
        "bubble_color": "#10B981",
        "theme_version": 7,
        "theme_updated_at": "2026-12-17T12:00:00.000Z",
        "theme_updated_by": 180
      },
      {
        "id": 43,
        "background_url": null,
        "bubble_color": null,
        "theme_version": 3,
        "theme_updated_at": "2026-12-17T12:05:00.000Z",
        "theme_updated_by": 46
      }
    ]
  }
}
```

Always include both keys, including explicit JSON nulls after removal. For untouched chats send null metadata and version 0. The same chat ID must have the same shared values for both viewers. Keep each viewer’s lock, block and unread state independent.

## Real-time delivery and consistency

Have new clients declare `chat_theme_version: 1` in the authenticated socket handshake. After commit, emit the existing `chat_updated` event to authorized opted-in sockets for every member, including the editor’s other sessions. Filter per connection because the same account can have both old and new devices. Leave legacy socket payloads and delivery unchanged. Preserve existing event fields. Include the full current theme so recipients can apply it immediately, even if the chat is outside the first page.

```json
{
  "chat_head_id": 85,
  "change_type": "theme",
  "background_url": "/api/uploads/backgrounds/unique-asset-id.jpg",
  "bubble_color": "#10B981",
  "theme_version": 7,
  "theme_updated_at": "2026-12-17T12:00:00.000Z",
  "theme_updated_by": 180
}
```

- Update only supplied fields in one transaction. Serialize updates per chat or use an atomic partial update. Concurrent changes to different fields must both survive. The last committed edit to the same field wins.
- Return the committed snapshot and use the same version in the event. Identical updates can return the current snapshot without another version or event. Clients can ignore stale or duplicate versions and recover missed events through the normal chat list or detail fetch.
- Give replacement images unique asset paths even when the uploaded filename is unchanged. Stage the new file before committing, clean up failed uploads, and retire replaced assets only after commit and only if unreferenced.

## Access and errors

Require the existing authenticated session and enforce current chat membership and block rules for writes, media reads and event delivery. Either active direct-chat participant can edit. For groups, retain the existing group appearance permission policy and confirm the allowed roles before rollout. Personal chat locks remain private. Never accept the editor’s user ID from the request.

Reuse existing image size, format and file-content validation. Return a stable machine-readable error code and a short message. Suggested responses include 400 for conflicting fields or invalid colors, 401 for an invalid session, 403 for a disallowed editor, 404 for an inaccessible or missing chat, 413 for oversized files and 415 for unsupported media. A rejected request leaves both values and the version unchanged and sends no event.

## Deployment, compatibility tests and rollback

1. Capture sanitized responses and request behavior from the live API before migration. Include the supplied 16-item shape, page two, no chats, a group, a locked chat, null last message, a call and an attachment. Retain the actual current iOS and Android release builds for staging tests.
2. Apply an additive migration in staging first. Avoid dropping, renaming or changing types of existing columns. Deploy all API and socket nodes with the flag off before enabling any shared writes. Verify the previous backend still runs against the expanded schema.
3. Run a contract comparison on a fixed dataset. With no header, deep-compare the entire response against the baseline with the flag both off and on. With opt-in enabled, remove exactly the five additions from each item and deep-compare again. Compare parsed JSON values and types, including nulls and array ordering. Run equivalent checks for locked list and detail.
4. On both released apps, open and scroll the chat list, open direct and group chats, load messages, upload and remove a wallpaper, background and resume, then reconnect. Repeat while a newer test client edits the same chat. Verify no crash, parsing failure, leaked personal image, unexpected shared deletion or socket refresh loop.
5. Test the new requests with two authorized test accounts, including a new and an old device on the same account. Simulate a theme read failure and a failed upload. Confirm chat history remains available. Before the new app is available, use API and socket test clients for the opted-in side.
6. Deploy to production with the flag off. Enable for test conversations only after the compatibility checks pass. Monitor chat list errors and latency, theme write failures, socket volume, app crashes and parsing errors against the pre-release baseline. Expand gradually only after both platforms pass.
7. If regressions appear, disable the flag, stop shared events and reject shared writes. Keep the old routes active. Preserve shared records and assets for recovery. Roll back server code if needed without dropping new columns. Test this rollback in staging.

## Two-account acceptance checklist

- [ ] Give chats 85 and 43 distinct themes. Have 577 edit chat 85 while 180 is viewing chat 43. Verify that chat 43 stays unchanged, both participants see the new theme in chat 85, and resetting 85 leaves the values and versions of 43 and 77 unchanged after a fresh list fetch.

- [ ] A uploads an image. B receives the event while the chat is open. Both accounts can download the same image.
- [ ] B changes only the color without a file. A receives the new color and the existing image remains intact.
- [ ] A changes both fields in one PUT. Both readers see one new version and one complete event.
- [ ] Test each independent reset, reset both, and legacy DELETE. Verify explicit nulls in list, detail and socket payloads.
- [ ] Disconnect B, change the theme from A, then reconnect B. Verify the latest state after refresh, including locked chats and later pages.
- [ ] Test simultaneous edits, repeated filenames, invalid color plus valid image, unauthorized access, removed members and group permissions.
- [ ] Confirm unrelated chats, message ordering, unread counts and personal lock state remain unchanged. Verify old image-only clients still work.

**Backend handoff for Flutter.** Share redacted examples of the deployed list item, color-only PUT, combined PUT, reset and socket event. Confirm the media download route and auth requirements, allowed group roles, and whether legacy wallpapers were personal or shared. Frontend work begins after backend confirmation.

## Instant profile hiding for one viewer

**Independent of shared themes.** A hides their profile from B. B’s connected devices should immediately replace A’s profile photo and name with a generic placeholder, including in an open chat. A can still see B according to B’s own settings. A’s profile stays visible to C unless another rule restricts it. Keep the chat, history, membership and unread state intact.

### Keep the existing actions

| Action by A | Existing request | Server effect |
| --- | --- | --- |
| Hide from B | `POST /api/users/:viewerId/unshow-profile` | Set A → B hidden. |
| Show to B | `POST /api/users/:viewerId/show-profile` | Clear A → B hidden and recompute effective access. |

- Derive A from the authenticated session. The path contains B’s **user ID**. Reject self-targets, invalid IDs and unauthorized relationships. Preserve existing request bodies, response shapes and HTTP 200/201 success behavior for installed clients.
- Reuse the existing directional privacy record. Enforce uniqueness on the ordered pair of owner and viewer IDs. Persist a monotonically increasing `visibility_version` per pair across both actions, including after show. Keep B → A independent. Repeated identical requests must be safe.
- Commit the change and record a durable event in the same transaction. Invalidate viewer-specific profile and chat caches before publishing. Retry failed delivery without repeating the mutation. Never write a chat message or alert other participants.
- Apply the restriction to all clients immediately after commit, regardless of app version, theme rollout or socket support. Showing a profile must still respect blocks and other privacy settings.

### Return the right profile to each viewer

For B’s requests use the existing `profile_visible` boolean on A’s entry in `data.items[].members[]`. Hidden means explicit false, with null name and avatar. This sample uses A = 180 and B = 46. It shows only the relevant fields. Preserve all unrelated keys and their current types.

```json
{
  "id": 180,
  "name": null,
  "avatar": null,
  "role": "member",
  "profile_visible": false
}
```

A null photo alone can mean the user has no photo. Never infer privacy from a missing name or image. Suppress profile aliases and alternate identity fields such as phone, email, thumbnails and full-size image paths that could restore the hidden profile. Use the same viewer-specific filtering in chat details, locked lists, mutual groups, contacts, search, user lookups, call profiles, notifications and socket payloads. Keep presence and last-seen policy independent.

Add these two fields only for clients advertising `X-Profile-Visibility-Version: 1`. This capability is separate from the theme header. Include them on each peer’s member object and the corresponding profile/detail reads.

| Field | Meaning for the signed-in viewer |
| --- | --- |
| `profile_visibility_version` | Integer revision for this member’s profile as seen by me. Use 0 before the first change. |
| `my_profile_hidden_from_user` | Boolean indicating whether I hid my own profile from this member. Use it only for my Hide/Show menu. |

For example, after A hides from B, A’s view of B can have both `profile_visible: true` and `my_profile_hidden_from_user: true`. B’s view of A has `profile_visible: false` and, unless B also hid their profile, `my_profile_hidden_from_user: false`. Never invert one value to calculate the other. Keep the owner’s preference private to their own authenticated sessions.

### Notify only the affected devices

On authenticated sockets with handshake capability `profile_visibility_version: 1`, send `profile_visibility_changed` to **every B session** immediately after the update. Route by authenticated account, including devices outside the open chat room. Send one event per connection, independent of the number of shared groups. No name, image URL, contact information or reason for hiding belongs in this event.

```json
{
  "user_id": 180,
  "profile_visible": false,
  "profile_visibility_version": 12
}
```

For show, send the new effective visibility and a higher revision. When visible, B fetches the latest authorized profile once. If A changed their photo while hidden, B must see only the latest permitted photo. Send a separate private `my_profile_visibility_updated` event to A’s devices to synchronize the menu.

```json
{
  "target_user_id": 46,
  "my_profile_hidden_from_user": true,
  "visibility_version": 12
}
```

For legacy sockets use the existing `chat_updated` refresh signal with its established payload and only for authorized affected conversations. Never broadcast privacy events to a group room. A legacy refresh alone cannot guarantee instant removal of a photo already cached by an installed app.

### Media access, reconnect and later Flutter work

- Validate the requesting viewer’s current access on avatar and thumbnail downloads, including old URLs. Avoid public reusable links for protected media. Invalidate cached access on hide. A server cannot recall bytes already downloaded to another device.
- On reconnect, resume and sign-in, reconcile changed visibility for cached peers, including chats outside page one. Use a batched viewer-scoped refresh or replay missed revisions. Keep previously hidden profiles suppressed during a failed refresh. Never let older responses or delayed downloads undo a newer hide.
- **Flutter follow-up after backend confirmation.** The current chat merge can reuse a cached name or avatar when the server sends null. On explicit false, clear those values from memory and persisted conversation/member caches, evict the image, cancel or ignore late downloads, and refresh chat rows, headers, previews, open profile viewers, group members and search results immediately. Use a neutral placeholder with no cached initials. Key visibility by signed-in account and profile owner. Use the actual peer user ID for actions and remove any fallback that treats the chat ID as a user ID.
- A connected updated app should apply the hide event immediately without waiting for a full list fetch. An offline device can apply it only after reconnect. Keep the privacy restriction enforced if real-time delivery is rolled back.

### Acceptance tests for profile privacy

- [ ] A, B and C share a group. B has two devices, one viewing A’s full photo and one on the chat list. A hides from B. Both B devices remove A’s name and photo without navigation or manual refresh. C sees no change.
- [ ] B’s fresh list, details and group responses show the same restriction. A previously saved avatar URL cannot retrieve the image as B. B can still read and send messages under existing chat rules.
- [ ] B also hides from A. A shows their profile again. B can see A if allowed, while B’s profile remains hidden from A. Both menus show the correct independent setting.
- [ ] Test offline reconnect, later pages, app restart, failed writes, rapid hide/show/hide, stale list results, duplicate events, in-flight images and account switches. The latest authorized state wins.
- [ ] Verify legacy iOS and Android builds tolerate redacted fields and the existing refresh signal. Test with shared themes disabled. Confirm no unrelated recipient receives a privacy event.

**Profile handoff.** Provide redacted responses from both viewers after hide and show, the socket event examples, media access behavior and reconnect mechanism. Confirm which profile fields the product hides before Flutter integration.
