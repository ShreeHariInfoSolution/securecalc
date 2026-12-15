# Backend In-App Purchase (IAP) Subscription Plan — Android & iOS

**Project:** SecureCalc (`com.shis.securecalc`)  
**API Base:** `https://synqerp.com/calculatorchat/api`  
**Scope:** Backend Database Ledger, Google Play Developer API v3 Verification, Apple App Store Server API v2 Verification, Real-Time Webhooks (RTDN & App Store Server Notifications V2), Expiry Sweeper, and Pro Feature Enforcement.

---

## 1. Transition Strategy from Phase 1 to Phase 2

Phase 1 already established:
- `users.subscription` (`1` = Pro, `0` = Free)
- `users.subscription_source`, `users.subscription_expires_at`
- `users.call_used_seconds`, `users.call_limit_seconds` (`900`)
- `GET /api/auth/me` & `GET /api/subscription/status` returning `{ subscription, is_pro, ads_enabled, call_quota, ad_config }`
- Socket.IO event `subscription_updated` pushed to `user_${userId}`
- Server-side 15-minute call cutoff enforcement (`call_invite`, `call_accept`, `call_end`, `CALL_QUOTA_EXCEEDED`)

### Safe Rollout Flip (`1 -> 0` Default)
When IAP goes live:
1. **New Users:** Change default on signup so new accounts start at `subscription = 0`, `subscription_source = 'free'`.
2. **Existing Users (Choose Policy):**
   - **Option A (Clean Launch):** Migrate non-paid users (`subscription_source = 'default_pro'`) to `subscription = 0` (leaving `manual` VIP/admin grants at `1`).
   - **Option B (Grandfathered):** Keep users registered before `<LAUNCH_DATE>` at `subscription = 1` (`default_pro`), and start all signups after `<LAUNCH_DATE>` at `0`.
3. **Paid Users:** Verified IAP purchases set `subscription = 1`, `subscription_source = 'apple_iap' | 'google_iap'`, and `subscription_expires_at = <store_expiry>`.

---

## 2. Database Schema Changes (MySQL / PostgreSQL)

### A. `subscription_plans` Table (Catalog)
Stores store product IDs and plan metadata so products can be configured cleanly without app updates:

```sql
CREATE TABLE subscription_plans (
  id INT AUTO_INCREMENT PRIMARY KEY,
  plan_code VARCHAR(64) NOT NULL UNIQUE,         -- 'pro_monthly', 'pro_yearly'
  name VARCHAR(128) NOT NULL,                    -- 'SecureCalc Pro Monthly'
  billing_period ENUM('monthly', 'yearly') NOT NULL,
  apple_product_id VARCHAR(128) NOT NULL,        -- 'securecalc_pro_monthly'
  google_product_id VARCHAR(128) NOT NULL,       -- 'securecalc_pro_monthly'
  google_base_plan_id VARCHAR(128) NOT NULL,     -- 'monthly-base'
  badge_text VARCHAR(64) NULL,                   -- 'SAVE 35%'
  sort_order INT NOT NULL DEFAULT 0,
  is_active TINYINT(1) NOT NULL DEFAULT 1,
  created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
);
```

---

### B. `user_subscriptions` Table (Authoritative Store Ledger)
Tracks every Apple & Google subscription lifecycle state, prevents duplicate/hijacked receipts, and supports cross-device restore:

```sql
CREATE TABLE user_subscriptions (
  id BIGINT AUTO_INCREMENT PRIMARY KEY,
  user_id BIGINT NOT NULL,
  platform ENUM('apple', 'google') NOT NULL,
  product_id VARCHAR(128) NOT NULL,
  base_plan_id VARCHAR(128) NULL,

  -- Store Identifiers (CRITICAL for idempotency & anti-fraud)
  store_transaction_id VARCHAR(255) NULL,         -- Latest iOS transactionId / Google orderId
  original_transaction_id VARCHAR(255) NULL,      -- Apple persistent subscription chain ID
  purchase_token VARCHAR(512) NULL,               -- Google Play purchaseToken (unique per subscription instance)
  linked_purchase_token VARCHAR(512) NULL,        -- Google Play previous token on upgrade/downgrade
  app_account_token VARCHAR(128) NULL,            -- Optional UUID bound to user_id

  status ENUM(
    'active',
    'in_grace_period',
    'on_hold',
    'paused',
    'canceled',        -- Auto-renew off, still entitled until expires_at
    'expired',
    'revoked'          -- Refunded / chargeback -> immediate revoke
  ) NOT NULL DEFAULT 'active',

  auto_renew_enabled TINYINT(1) NOT NULL DEFAULT 1,
  is_trial TINYINT(1) NOT NULL DEFAULT 0,
  environment ENUM('sandbox', 'production') NOT NULL DEFAULT 'production',

  started_at DATETIME NOT NULL,
  expires_at DATETIME NOT NULL,
  grace_expires_at DATETIME NULL DEFAULT NULL,
  canceled_at DATETIME NULL DEFAULT NULL,
  revoked_at DATETIME NULL DEFAULT NULL,
  raw_latest_payload JSON NULL,

  created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,

  INDEX idx_user_sub_user (user_id, status, expires_at),
  INDEX idx_user_sub_expiry (status, expires_at),
  UNIQUE KEY uq_apple_orig_tx (platform, original_transaction_id),
  UNIQUE KEY uq_google_token (purchase_token(255))
);
```

> **Entitlement Rule:** A `user_subscriptions` row grants Pro access **if and only if**:
> - `status IN ('active', 'canceled')` AND `expires_at > NOW()`
> - OR `status = 'in_grace_period'` AND `(grace_expires_at IS NULL OR grace_expires_at > NOW())`
> - `on_hold`, `paused`, `expired`, and `revoked` **must immediately set `users.subscription = 0`** (unless another active subscription row exists for that user, e.g. user switched platforms).

---

### C. `iap_webhook_events` Table (Idempotency & Audit Trail)
Prevents duplicate processing when Apple or Google retries webhook deliveries:

```sql
CREATE TABLE iap_webhook_events (
  id BIGINT AUTO_INCREMENT PRIMARY KEY,
  platform ENUM('apple', 'google') NOT NULL,
  event_id VARCHAR(255) NOT NULL,                -- Apple notificationUUID / Google Pub/Sub messageId
  event_type VARCHAR(128) NOT NULL,
  external_ref VARCHAR(512) NULL,                -- originalTransactionId or purchaseToken
  process_status ENUM('processed', 'ignored', 'failed') NOT NULL DEFAULT 'processed',
  error_message TEXT NULL,
  raw_payload JSON NOT NULL,
  created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,

  UNIQUE KEY uq_platform_event (platform, event_id)
);
```

---

## 3. REST API Specifications

### A. `GET /api/subscription/plans`
**Auth:** Bearer token  
**Purpose:** Returns active plans & legal URLs so the Flutter paywall always loads current product IDs.

**Response (`200 OK`):**
```json
{
  "success": true,
  "data": {
    "plans": [
      {
        "plan_code": "pro_yearly",
        "name": "SecureCalc Pro Yearly",
        "billing_period": "yearly",
        "apple_product_id": "securecalc_pro_yearly",
        "google_product_id": "securecalc_pro_yearly",
        "google_base_plan_id": "yearly-base",
        "badge_text": "SAVE 35%"
      },
      {
        "plan_code": "pro_monthly",
        "name": "SecureCalc Pro Monthly",
        "billing_period": "monthly",
        "apple_product_id": "securecalc_pro_monthly",
        "google_product_id": "securecalc_pro_monthly",
        "google_base_plan_id": "monthly-base",
        "badge_text": null
      }
    ],
    "terms_url": "https://synqerp.com/terms",
    "privacy_url": "https://synqerp.com/privacy"
  }
}
```

---

### B. `GET /api/subscription/status` (Enhanced from Phase 1)
Keep all Phase-1 fields intact (`subscription`, `is_pro`, `ads_enabled`, `call_quota`, `ad_config`) and add `active_subscription` details for Settings / Manage Subscription UI:

```json
{
  "success": true,
  "data": {
    "subscription": 1,
    "is_pro": true,
    "ads_enabled": false,
    "subscription_source": "google_iap",
    "subscription_expires_at": "2027-01-11T09:00:00.000Z",
    "active_subscription": {
      "platform": "google",
      "product_id": "securecalc_pro_monthly",
      "status": "active",
      "auto_renew_enabled": true,
      "is_trial": false,
      "expires_at": "2027-01-11T09:00:00.000Z"
    },
    "call_quota": {
      "used_seconds": 300,
      "limit_seconds": 900,
      "remaining_seconds": null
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

### C. `POST /api/subscription/verify`
**Auth:** Bearer token (`req.user.id`)  
**Purpose:** Verifies a purchase directly with Apple or Google servers, persists the subscription row, activates `users.subscription = 1`, and emits `subscription_updated`.

#### Request Body
```json
{
  "platform": "android",
  "product_id": "securecalc_pro_monthly",
  "purchase_token": "opaque_google_play_purchase_token...",
  "transaction_id": "GPA.3312-...",
  "verification_data": "..."
}
```
*(For iOS, client sends `platform: "ios"`, `product_id`, `transaction_id`, and `verification_data` / JWS or StoreKit receipt.)*

#### Step-by-Step Verification Logic

##### Path 1: Android (`platform === 'android'`)
1. Authenticate with Google Service Account (`https://www.googleapis.com/auth/androidpublisher`).
2. Call **Google Play Developer API v3 (Subscriptions V2)**:
   `GET https://androidpublisher.googleapis.com/androidpublisher/v3/applications/com.shis.securecalc/purchases/subscriptionsv2/tokens/{purchaseToken}`
3. Inspect the verified response (`SubscriptionPurchaseV2`):
   - Confirm `subscriptionState` is `SUBSCRIPTION_STATE_ACTIVE` or `SUBSCRIPTION_STATE_IN_GRACE_PERIOD` (or `SUBSCRIPTION_STATE_CANCELED` with `expiryTime > NOW()`).
   - Extract `lineItems[0].productId`, `lineItems[0].expiryTime`, `lineItems[0].autoRenewingPlan.autoRenewEnabled`, `latestOrderId`, `testPurchase` (`sandbox` vs `production`), and `linkedPurchaseToken`.
4. **Anti-Fraud Ownership Check:**
   - Check if `purchase_token` already exists in `user_subscriptions` for a **different** `user_id`.
   - If owned by another `user_id` and active -> return `409 Conflict` (`code: "RECEIPT_BELONGS_TO_OTHER_ACCOUNT"`).
5. **Handle `linkedPurchaseToken` (Upgrades / Downgrades / Resubscribes):**
   - If Google returns `linkedPurchaseToken`, mark the old `user_subscriptions` row matching `linkedPurchaseToken` as `expired` (do not delete history!).
6. **Acknowledge Purchase Server-Side (Recommended):**
   - If `acknowledgementState === 'ACKNOWLEDGEMENT_STATE_PENDING'`, call:
     `POST .../purchases/subscriptions/{productId}/tokens/{purchaseToken}:acknowledge`
   - *(Note: Flutter will also call `completePurchase` upon receiving `200 OK`; doing it or checking idempotency prevents the 3-day Google Play auto-refund even if the user closes the app immediately.)*

##### Path 2: iOS (`platform === 'ios'`)
1. Use **Apple App Store Server API v2** (recommended over deprecated `/verifyReceipt`) using an ES256-signed App Store Connect JWT (`iss`, `iat`, `exp`, `aud: 'appstoreconnect-v1'`, `bid: 'com.shis.securecalc'`).
2. Call Production first:
   `GET https://api.storekit.itunes.apple.com/inApps/v1/transactions/{transactionId}`
   - **CRITICAL FOR APP REVIEW:** If Production returns `404` / `4040010` (`TransactionIdNotFoundError`), **automatically retry against Sandbox**:
     `GET https://api.storekit-sandbox.itunes.apple.com/inApps/v1/transactions/{transactionId}`
   - *(Apple App Review runs production-signed App Store binaries against Apple's Sandbox servers! Automatic Prod -> Sandbox fallback is mandatory to pass App Review.)*
3. Verify the returned `signedTransactionInfo` JWS signature against Apple's certificate chain (`@apple/app-store-server-library` official Node SDK handles JWS verification, root certs, andProd/Sandbox decoding cleanly!).
4. Verify decoded fields:
   - `bundleId === 'com.shis.securecalc'`
   - `productId` matches an active plan in `subscription_plans`
   - `revocationDate == null`
   - `expiresDate > Date.now()`
5. Optionally call `/inApps/v1/subscriptions/{originalTransactionId}` to read `autoRenewStatus` (`1` or `0`) and `gracePeriodExpiresDate`.
6. **Anti-Fraud Ownership Check:**
   - Look up `original_transaction_id` in `user_subscriptions`.
   - If already bound to another `user_id`, return `409 Conflict` (`code: "RECEIPT_BELONGS_TO_OTHER_ACCOUNT"`).

#### Commit & Real-Time Sync (Both Platforms)
Inside a DB transaction:
1. Upsert `user_subscriptions`.
2. Recompute user's effective entitlement (`syncUserEntitlement(userId)`):
   - Updates `users.subscription = 1` (or `0`), `users.subscription_source = 'apple_iap' | 'google_iap'`, `users.subscription_expires_at = expiresAt`.
3. Emit Socket.IO `subscription_updated` to `user_${userId}`.
4. Return `200 OK` with full `SubscriptionPlan` JSON (`data` matching `GET /api/subscription/status`).

---

### D. `POST /api/subscription/restore`
**Auth:** Bearer token (`req.user.id`)  
**Purpose:** Re-validates restored store token(s) / transaction(s) sent from **Restore Purchases** on the client.

- Accepts array of receipts/tokens (or single latest receipt/token) from client.
- Runs the same Apple/Google API verification logic above.
- Rejects receipts owned by a different `user_id` (or logs warning and skips), activates valid receipts belonging to `req.user.id` (or unassigned `user_subscriptions`), recomputes `users.subscription`, emits `subscription_updated`, and returns the latest `SubscriptionPlan` state.

---

## 4. Real-Time Store Webhooks (Critical for Renewals, Refunds & Expiry)

### A. Apple App Store Server Notifications V2 (`POST /api/webhooks/apple`)
Configure this URL in **App Store Connect -> App Information -> App Store Server Notifications (Production & Sandbox)**:
`https://synqerp.com/calculatorchat/api/webhooks/apple`

1. Verify JWS `signedPayload` using `@apple/app-store-server-library` (`SignedDataVerifier`).
2. Extract `notificationUUID` and insert into `iap_webhook_events` (if duplicate `notificationUUID`, return `200 OK` immediately — idempotent).
3. Decode `data.signedTransactionInfo` + `data.signedRenewalInfo`.
4. Map `notificationType` + `subtype`:

| Apple `notificationType` / `subtype` | `user_subscriptions.status` | `users.subscription` |
| :--- | :--- | :--- |
| `SUBSCRIBED` (`INITIAL_BUY`, `RESUBSCRIBE`) | `active` | `1` |
| `DID_RENEW` | `active` (update `expires_at`) | `1` |
| `DID_CHANGE_RENEWAL_STATUS` (`AUTO_RENEW_DISABLED`) | `canceled` (`auto_renew_enabled = 0`) | `1` *(until `expires_at`)* |
| `DID_CHANGE_RENEWAL_STATUS` (`AUTO_RENEW_ENABLED`) | `active` (`auto_renew_enabled = 1`) | `1` |
| `DID_FAIL_TO_RENEW` (`GRACE_PERIOD`) | `in_grace_period` | `1` *(until `grace_expires_at`)* |
| `DID_FAIL_TO_RENEW` (no grace / billing retry) | `on_hold` | `0` |
| `EXPIRED` | `expired` | `0` |
| `REFUND` / `REVOKE` | `revoked` (set `revoked_at`) | **`0` immediately** |
| `TEST` | *(Log & ack)* | *(No change)* |

5. Recompute `syncUserEntitlement(userId)` and emit `subscription_updated` over Socket.IO immediately.
6. Return `200 OK` within 5 seconds.

---

### B. Google Play Real-Time Developer Notifications (`POST /api/webhooks/google`)
Configure Google Cloud Pub/Sub Push Subscription pointing to:
`https://synqerp.com/calculatorchat/api/webhooks/google`

1. **Authenticate Pub/Sub Push Request:**
   - Verify the Google OIDC Bearer token in `Authorization: Bearer <token>` (`aud` matches webhook URL, issuer is `https://accounts.google.com` or `accounts.google.com`, email matches your Pub/Sub push service account).
2. Extract `message.messageId` for idempotency in `iap_webhook_events`.
3. Base64-decode `message.data` -> parse `subscriptionNotification` (`purchaseToken`, `notificationType`, `subscriptionId`). *(If `testNotification`, return `200 OK`.)*
4. **Always fetch authoritative state from Google Play Developer API (`subscriptionsv2.get`):**
   - Never rely solely on the Pub/Sub `notificationType` integer; inspect `subscriptionState` & `expiryTime` returned by `subscriptionsv2.get`.
5. Map `subscriptionState`:

| Google `subscriptionState` | `user_subscriptions.status` | `users.subscription` |
| :--- | :--- | :--- |
| `SUBSCRIPTION_STATE_ACTIVE` | `active` | `1` |
| `SUBSCRIPTION_STATE_IN_GRACE_PERIOD` | `in_grace_period` | `1` *(until `grace_expires_at`)* |
| `SUBSCRIPTION_STATE_CANCELED` | `canceled` (`auto_renew_enabled = 0`) | `1` *(until `expiryTime`)* |
| `SUBSCRIPTION_STATE_ON_HOLD` | `on_hold` | **`0`** |
| `SUBSCRIPTION_STATE_PAUSED` | `paused` | **`0`** |
| `SUBSCRIPTION_STATE_EXPIRED` | `expired` | **`0`** |
| `SUBSCRIPTION_STATE_REVOKED` (or `canceledReason: USER_REQUESTED_STOP_RENEWAL` vs refund) | `revoked` | **`0` immediately** |

6. Upsert `user_subscriptions`, run `syncUserEntitlement(userId)`, emit `subscription_updated` to `user_${userId}`, and return `200 OK`.

---

## 5. Background Expiry Sweeper Job (Safety Net)

Even with webhooks, network hiccups or missed notifications can happen. Run a cron job every **5–10 minutes**:

```sql
SELECT id, user_id, platform, product_id, original_transaction_id, purchase_token, status, expires_at, grace_expires_at
FROM user_subscriptions
WHERE status IN ('active', 'canceled', 'in_grace_period')
  AND (
    (status IN ('active', 'canceled') AND expires_at < NOW())
    OR (status = 'in_grace_period' AND grace_expires_at IS NOT NULL AND grace_expires_at < NOW())
  )
LIMIT 100;
```

For each expired row:
1. Re-query Apple `/inApps/v1/subscriptions/{originalTransactionId}` or Google `subscriptionsv2.get` **before** expiring (in case a renewal succeeded and the webhook was delayed).
2. If store confirms still expired -> mark `status = 'expired'`, run `syncUserEntitlement(userId)` -> flips `users.subscription = 0` -> emits `subscription_updated` via Socket.IO.

---

## 6. Pro Feature Enforcement on Backend

Verify server-side enforcement across all paid features so tampered clients cannot bypass paywalls:

| Feature | Free (`subscription = 0`) | Pro (`subscription = 1`) | Server Enforcement Point |
| :--- | :--- | :--- | :--- |
| **Voice & Video Calls** | 15-min (`900s`) shared quota + cutoff | Unlimited | `call_invite`, `call_accept`, `call_end` Socket handlers *(Phase 1 active)* |
| **Ads Config** | `ads_enabled = true` | `ads_enabled = false` | `GET /api/auth/me`, `GET /api/subscription/status`, `subscription_updated` |
| **Create New Group** | **Blocked** (`403 PRO_REQUIRED`) | Allowed | `POST /api/chats/group` (and any Socket group-create event): check `user.subscription === 1` before creating group! |

> **Important Note on `POST /api/chats/group`:**  
> Add a backend guard rejecting group creation when `req.user.subscription !== 1` with HTTP `403` (`{ "status": 403, "code": "PRO_REQUIRED", "message": "You don't have a Pro plan. Buy Pro to get full features." }`). Existing group chats remain readable for everyone, and admin/manual `subscription = 1` grants still work cleanly.

---

## 7. Required Credentials & `.env` Configuration

### Apple (App Store Connect)
- `APPLE_BUNDLE_ID=com.shis.securecalc`
- `APPLE_APP_ID=<Numeric App Store Apple ID>`
- `APPLE_ISSUER_ID=<UUID from App Store Connect -> Users and Access -> Integrations -> In-App Purchase>`
- `APPLE_KEY_ID=<10-char Key ID>`
- `APPLE_PRIVATE_KEY_P8=<Base64 or PEM contents of SubscriptionKey_XXXX.p8>`
- *(Recommended Node library)*: `@apple/app-store-server-library`

### Google (Google Cloud + Play Console)
- `GOOGLE_PLAY_PACKAGE_NAME=com.shis.securecalc`
- `GOOGLE_SERVICE_ACCOUNT_JSON=<JSON credentials with Google Play Android Developer API enabled>`
- `GOOGLE_PUBSUB_WEBHOOK_AUDIENCE=https://synqerp.com/calculatorchat/api/webhooks/google`
- `GOOGLE_PUBSUB_SERVICE_ACCOUNT_EMAIL=<push-invoker@project.iam.gserviceaccount.com>`
- **Play Console Access:** In Google Play Console -> **Users and permissions**, invite the Google Service Account email and grant **View financial data** + **Manage orders and subscriptions** for `com.shis.securecalc` (wait up to 24h after enabling for permissions to propagate!).
- *(Recommended Node library)*: `googleapis` (`google.androidpublisher('v3')`) & `google-auth-library`

---

## 8. Backend Testing & Verification Checklist

- [ ] **Mock/Sandbox Verify (`POST /api/subscription/verify`):** Verify Google `purchaseToken` and Apple `transactionId` against Sandbox, assert `users.subscription` flips `0 -> 1` and `subscription_updated` emits over Socket.IO within 1s.
- [ ] **Production Binary + Apple Sandbox Fallback:** Confirm `POST /api/subscription/verify` automatically falls back from `api.storekit.itunes.apple.com` to `api.storekit-sandbox.itunes.apple.com` on `4040010` (essential for Apple App Review).
- [ ] **Anti-Hijack Check:** Attempt to verify Account A's active `purchase_token` / `original_transaction_id` while logged in as Account B -> returns `409 Conflict`.
- [ ] **Apple Webhook V2 (`POST /api/webhooks/apple`):** Trigger Apple `TEST` notification from App Store Connect, plus simulated `DID_RENEW`, `EXPIRED`, and `REFUND` -> verify DB & `subscription_updated` socket push.
- [ ] **Google RTDN (`POST /api/webhooks/google`):** Trigger Play Console test notification and test-card 5-minute renewal/cancellation/revocation -> verify `subscriptionsv2.get` updates `user_subscriptions` and `users.subscription`.
- [ ] **Group Creation Server Guard:** With `subscription = 0`, call `POST /api/chats/group` -> returns `403 PRO_REQUIRED`; flip to `1` -> succeeds `200/201`.
- [ ] **Expiry Sweeper:** Force `expires_at` into the past on an expired test record -> sweeper sets `users.subscription = 0` and emits `subscription_updated`.
