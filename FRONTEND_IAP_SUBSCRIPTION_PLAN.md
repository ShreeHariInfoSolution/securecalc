# Frontend In-App Purchase (IAP) Subscription Plan — Android & iOS

**Project:** SecureCalc (`com.shis.securecalc`)  
**API Base:** `https://synqerp.com/calculatorchat/api`  
**Scope:** Flutter client, Google Play Billing (Android), Apple StoreKit 2 (iOS), Paywall UI, Stealth Lifecycle Guards, and Integration with Existing Phase-1 Subscription/Ads/Quota Engine.

---

## 1. Current Foundation Already Built (Do Not Rewrite)

The app already has the Phase-1 entitlement, quota, and monetization architecture wired up:

| Component | Current Location | Status & Role |
| :--- | :--- | :--- |
| **`SubscriptionPlan` / `CallQuota` / `AdConfig`** | `lib/src/features/subscription/domain/models/subscription_plan.dart` | Parses `subscription` (`0`/`1`), `is_pro`, `ads_enabled`, `subscription_source`, `subscription_expires_at`, `call_quota`, `ad_config` |
| **`SubscriptionService`** | `lib/src/features/subscription/domain/services/subscription_service.dart` | Single source of truth (`planNotifier` + `stream`), persists cache, handles Socket `subscription_updated`, `refreshStatus()` |
| **`AdManagerService`** | `lib/src/features/subscription/domain/services/ad_manager_service.dart` | Automatically disposes banners & interstitials immediately when `isPro` flips `true` |
| **`CallService`** | `lib/src/features/chat/domain/services/call_service.dart` | Enforces 15-min Free quota (`ensureQuotaCountdownStarted`) and lifts cap automatically when `isPro == true` |
| **`PlanStatusCard`** | `lib/src/features/subscription/presentation/widgets/plan_status_card.dart` | Already includes `onUpgradeTap` hook (renders `"Upgrade"` CTA when non-null) |
| **`CallLimitDialog`** | `lib/src/features/subscription/presentation/widgets/call_limit_dialog.dart` | Already includes `onUpgradeTap` hook (renders `"Upgrade to Pro"` CTA when non-null) |
| **Pro Group Gate** | `lib/src/features/chat/presentation/pages/conversation_list_page.dart`, `create_group_sheet.dart` | Shows muted **New Group** option + toast for Free users; unlocks instantly when `isPro == true` |
| **Stealth Lifecycle Guard** | `lib/src/app.dart` (`AppPreferences.isPresentingExternalOverlay`) | Prevents native OS sheets from locking the Vault back to `CalculatorPage` |

**Phase-2 Goal:** Connect native **Google Play Billing** (Android) and **StoreKit 2** (iOS) to `SubscriptionService` and wire `ProPaywallSheet` into every upgrade hook.

---

## 2. Store Console & Native Configuration Checklist

### A. Shared Product Catalog Naming (Recommended)
Keep product IDs consistent across both stores where possible:

| Plan | Product ID (Android & iOS) | Billing Period | Notes |
| :--- | :--- | :--- | :--- |
| **Pro Monthly** | `securecalc_pro_monthly` | 1 Month (Auto-Renewing) | Optional 3-day or 7-day Free Trial offer |
| **Pro Yearly** | `securecalc_pro_yearly` | 1 Year (Auto-Renewing) | Best value badge (e.g. `Save 35%`) |

*(Keep exact product IDs configurable from backend `GET /api/subscription/plans` with local fallback constants so IDs can be updated or A/B tested safely.)*

---

### B. Google Play Console Setup (Android — `com.shis.securecalc`)
1. **Enable Billing:** Ensure `com.android.vending.BILLING` permission is merged (automatically included by `in_app_purchase_android`).
2. **Create Subscriptions (`Monetize -> Products -> Subscriptions`):**
   - Create subscription `securecalc_pro_monthly` with auto-renewing base plan (`monthly-base`).
   - Create subscription `securecalc_pro_yearly` with auto-renewing base plan (`yearly-base`).
   - Optionally attach an introductory Free Trial offer (`free-trial-3d` / `free-trial-7d`).
   - **Important:** Activate both Base Plans so `queryProductDetails()` returns them.
3. **License Testing (`Setup -> License testing`):**
   - Add QA & developer Gmail accounts so test purchases use Google Play's accelerated test cycle (5-minute renewals, no real charge).
4. **Upload Signed Build to Internal Testing Track:**
   - Google Play Billing **will not return products** in debug APKs unless the package + signing key matches an active build uploaded to at least the **Internal Testing** track (even draft/closed).
5. **Android ProGuard Check (`android/app/proguard-rules.pro`):**
   - Verify Google Play Billing classes are kept if `isMinifyEnabled = true` is later enabled (`in_app_purchase_android` bundles consumer ProGuard rules).

---

### C. App Store Connect & Xcode Setup (iOS — `com.shis.securecalc`)
1. **Agreements, Tax, and Banking:**
   - Complete the **Paid Apps Agreement**, tax forms, and bank details in App Store Connect (required before StoreKit returns any products, even in Sandbox).
2. **Create Subscription Group (`App -> Monetization -> Subscriptions`):**
   - Group Name: `SecureCalc Pro`
   - Add `securecalc_pro_monthly` (Level 2) and `securecalc_pro_yearly` (Level 1 — highest level so upgrades/downgrades behave cleanly).
   - Provide localized display names, descriptions, and a review screenshot for Apple Review.
3. **Xcode Capabilities (`ios/Runner.xcodeproj`):**
   - Open `ios/Runner.xcworkspace` in Xcode -> `Runner` target -> **Signing & Capabilities** -> `+ Capability` -> **In-App Purchase**.
4. **Local StoreKit Testing File (`ios/Runner/Products.storekit`):**
   - Add a `Products.storekit` configuration in Xcode for instant offline testing in iOS Simulator (renewals, failures, refunds, Ask-to-Buy, restore) before Sandbox testing on a physical device.
5. **Sandbox Apple Accounts (`App Store Connect -> Users and Access -> Sandbox`):**
   - Create dedicated Sandbox Tester Apple IDs (never sign in on iOS Settings main iCloud — sign in only when prompted by the StoreKit Sandbox sheet, or under `Settings -> App Store -> Sandbox Account`).

---

## 3. Flutter Dependencies (`pubspec.yaml`)

Add the official Flutter IAP plugins:

```yaml
dependencies:
  in_app_purchase: ^3.2.0
  in_app_purchase_android: ^0.4.0
  in_app_purchase_storekit: ^0.4.0
```

> **Note:** Check exact latest compatible versions with `dart pub outdated` / `flutter pub add in_app_purchase` so they align with Dart SDK `>=3.13.2` and `com.android.billingclient:billing` v7+ (required by Google Play Policy).

---

## 4. Flutter Architecture & File Plan

### Directory Structure (`lib/src/features/subscription/`)

```text
lib/src/features/subscription/
├── domain/
│   ├── models/
│   │   ├── subscription_plan.dart          (existing)
│   │   └── iap_product.dart                (NEW)
│   └── services/
│       ├── subscription_service.dart         (existing + verify/restore sync)
│       ├── ad_manager_service.dart           (existing)
│       └── iap_purchase_service.dart         (NEW)
└── presentation/
    ├── pages/
    │   └── pro_paywall_sheet.dart            (NEW)
    └── widgets/
        ├── call_limit_dialog.dart            (existing -> wire onUpgradeTap)
        ├── call_quota_countdown_pill.dart    (existing)
        ├── plan_status_card.dart             (existing -> wire onUpgradeTap)
        └── vault_banner_ad.dart              (existing)
```

---

### A. New Model: `IapProduct` (`domain/models/iap_product.dart`)
Normalized cross-platform product model merging backend catalog metadata with native store `ProductDetails`:
- `String productId`
- `String title`
- `String description`
- `String formattedPrice` (from `ProductDetails.price`, localized by Google Play / App Store)
- `String currencyCode`
- `double rawPrice`
- `String billingPeriod` (`monthly` | `yearly`)
- `String? badgeText` (e.g. `"MOST POPULAR"`, `"SAVE 35%"`)
- `String? introOfferText` (e.g. `"3 days free, then ₹299/month"`)
- `ProductDetails? storeDetails` (native handle required for `buyNonConsumable`)
- `String? androidOfferToken` (extracted from `GooglePlayProductDetails` subscription offer details when selecting base plan / intro offer)

---

### B. New Service: `IapPurchaseService` (`domain/services/iap_purchase_service.dart`)

#### 1. Lifecycle & Global `purchaseStream` Listener
- Initialize **once** after authentication/Vault bootstrap (`init()`), NOT inside a modal UI `initState()`, so interrupted purchases, pending approvals (Ask-to-Buy / UPI / slow card), and app restarts never drop paid transactions.
- Subscribe to `InAppPurchase.instance.purchaseStream`:
  - Listen continuously until app disposal.
  - Maintain `ValueNotifier<IapUiState>` (`idle`, `loadingProducts`, `purchasing`, `verifying`, `restoring`, `error`, `success`) so the Paywall UI reacts smoothly.

#### 2. Loading Store Products (`loadCatalog()`)
1. Optionally fetch configured product IDs & copy from `GET /api/subscription/plans` (fallback to hardcoded `['securecalc_pro_monthly', 'securecalc_pro_yearly']`).
2. Verify `await InAppPurchase.instance.isAvailable()`.
3. Call `await InAppPurchase.instance.queryProductDetails(productIds)`.
4. On Android (`GooglePlayProductDetails`):
   - A subscription product can contain multiple `subscriptionOfferDetails` (e.g., intro trial offer + standard base plan).
   - Select the eligible introductory offer token first (if user qualifies), otherwise select the base plan `offerToken`.
5. Sort products deterministically (`yearly` + `monthly`) and notify UI.

#### 3. Starting a Purchase (`purchasePlan(IapProduct product)`)
1. Guard against duplicate taps (`if (_isBusy) return`).
2. **Stealth Calculator Lock Guard (CRITICAL):**
   ```dart
   AppPreferences.isPresentingExternalOverlay = true;
   ```
   - Buying via Google Play Billing sheet or Apple StoreKit sheet triggers `AppLifecycleState.inactive` / `paused`.
   - Without `AppPreferences.isPresentingExternalOverlay = true`, `_SynqChatAppState` in `lib/src/app.dart` would lock the user back to `CalculatorPage` mid-checkout!
   - Clear `isPresentingExternalOverlay = false` once the transaction moves out of the OS sheet (`purchased`, `restored`, `canceled`, `error`) or with a defensive `resumed` safety reset if needed.
3. **Bind Purchase to SecureCalc User Account (Anti-Fraud):**
   - Compute deterministic obfuscated account identifier (e.g., `user_${userId}` or UUID v5 derived from `userId` for StoreKit 2 `appAccountToken` / `applicationUserName`).
   - Pass `GooglePlayPurchaseParam(productDetails: ..., changeSubscriptionParam: ...)` on Android (with `applicationUserName` / `obfuscatedAccountId` if supported, and `changeSubscriptionParam` when upgrading/downgrading between Monthly <-> Yearly!) and `PurchaseParam(productDetails: ..., applicationUserName: ...)` on iOS.
4. Invoke `await InAppPurchase.instance.buyNonConsumable(purchaseParam: param)`.

#### 4. Handling `purchaseStream` Updates (`_onPurchaseUpdates`)
For each `PurchaseDetails` item:
- **`PurchaseStatus.pending`:**
  - Set UI state to `purchasing` / show non-blocking status (`"Payment pending store confirmation..."`).
  - Do **not** grant Pro locally yet.
- **`PurchaseStatus.canceled`:**
  - Clear `isPresentingExternalOverlay = false`, set UI state back to `idle`, do not show error toast.
- **`PurchaseStatus.error`:**
  - Clear `isPresentingExternalOverlay = false`, map store errors cleanly (e.g., `"Payment declined"`, `"Store unavailable"`, `"Already owned — tap Restore Purchases"`).
  - If `purchaseDetails.pendingCompletePurchase` is true for terminal error/stale state where appropriate, avoid completing unverified valid purchases.
- **`PurchaseStatus.purchased` or `PurchaseStatus.restored`:**
  - Extract platform-specific proof:
    - **Android (`GooglePlayPurchaseDetails`):**
      - `purchaseToken = details.billingClientPurchase.purchaseToken`
      - `orderId = details.billingClientPurchase.orderId`
      - `productId = details.productID`
    - **iOS (`AppStorePurchaseDetails`):**
      - `transactionId = details.purchaseID`
      - `verificationData = details.verificationData.serverVerificationData`
      - `localVerificationData = details.verificationData.localVerificationData`
      - `productId = details.productID`
  - Call backend `POST /api/subscription/verify` (or `/subscription/restore` for `restored`) via `ServerApiService`.
  - **ONLY AFTER Backend Returns `200 OK` (or idempotent already-verified success):**
    1. Apply returned `SubscriptionPlan` via `SubscriptionService.instance.applyPlan(plan)` (which immediately sets `isPro = true`, disposes all ads via `AdManagerService`, stops 15-min call quota limits in `CallService`, and unlocks **New Group**).
    2. Call `await InAppPurchase.instance.completePurchase(details)` (acknowledges Android purchase + finishes iOS StoreKit transaction).
    3. Clear `AppPreferences.isPresentingExternalOverlay = false`.
  - **If Backend Verification Fails (Network / 5xx):**
    - Do **NOT** call `completePurchase(details)`! Leave the transaction pending in the store queue so it automatically retries on next app launch / reconnect (`verifyPendingTransactions()`), preventing lost money and avoiding Google Play's 3-day auto-refund!
  - **If Backend Returns `409 RECEIPT_BELONGS_TO_OTHER_ACCOUNT`:**
    - Show clear message (`"This store subscription is already linked to a different SecureCalc account."`) and call `completePurchase(details)` only if required so the queue doesn't spin infinitely (after showing explanation).

#### 5. Restoring Purchases (`restorePurchases()`)
- Mandatory for Apple App Store approval.
- Triggered by **"Restore Purchases"** button in `ProPaywallSheet` and `PlanStatusCard`.
- Calls `await InAppPurchase.instance.restorePurchases(applicationUserName: ...)`.
- Handles timeout (e.g., if StoreKit returns 0 restored items, `purchaseStream` may emit nothing — use a 6–8s fallback check or query backend `POST /api/subscription/restore` + `refreshStatus()` so the loading indicator never hangs forever).

#### 6. Upgrade / Downgrade Handling (Monthly <-> Yearly)
- **iOS:** Handled natively by StoreKit inside the same Subscription Group (`SecureCalc Pro`).
- **Android:** Pass `ChangeSubscriptionParam(oldPurchaseDetails: ..., replacementMode: ReplacementMode.withTimeProration)` when switching between `securecalc_pro_monthly` and `securecalc_pro_yearly` if user already has an active Google Play purchase on device.

---

### C. Paywall & Management UI (`presentation/pages/pro_paywall_sheet.dart`)

Design matching SecureCalc's Apple Liquid Glass aesthetic (dark & light mode aware, safe-area compliant, keyboard/scroll safe):

1. **Header & Value Proposition:**
   - Gradient badge / icon + `"Upgrade to SecureCalc Pro"`
   - Clear bullet list of benefits:
     - **Unlimited Voice & Video Calls** *(remove 15-min Free cap)*
     - **100% Ad-Free Vault** *(removes top banner & all full-screen ads)*
     - **Create & Manage Groups** *(unlocks New Group creation)*
2. **Plan Selector Cards:**
   - **Yearly Plan** (pre-selected by default, `"BEST VALUE"` / `"Save 35%"` pill, localized price + equivalent monthly price).
   - **Monthly Plan** (localized price).
   - If eligible for intro offer/free trial, show `"3 Days Free, then ..."` directly on the CTA & subtitle.
3. **Store Compliance Footer (Required by Apple & Google Play):**
   - Plainly state billing frequency, auto-renewal notice, and how to cancel (`Cancel anytime in Google Play / App Store settings at least 24 hours before renewal`).
   - Actionable links:
     - **Restore Purchases** button
     - **Terms of Use (EULA)** link (opens `url_launcher`)
     - **Privacy Policy** link (opens `url_launcher`)
4. **Subscription Management for Active Pro Users (`PlanStatusCard`):**
   - Show current tier (`Monthly` / `Yearly`), renewal/expiry date (`subscriptionExpiresAt`), source (`App Store` / `Google Play` / `Complimentary`), and a **"Manage Subscription"** link opening:
     - Android: `https://play.google.com/store/account/subscriptions?package=com.shis.securecalc`
     - iOS: `https://apps.apple.com/account/subscriptions`

---

### D. Wiring Existing Upgrade Hooks Across the App

| Screen / Widget | File | Update Needed |
| :--- | :--- | :--- |
| **Vault Settings** | `lib/src/features/chat/presentation/pages/secret_settings_page.dart` | Pass `onUpgradeTap: () => ProPaywallSheet.show(context)` into `PlanStatusCard` |
| **Call Limit Dialog** | `chat_detail_page.dart`, `call_history_view.dart`, `global_call_overlay.dart` | Pass `onUpgradeTap: () => ProPaywallSheet.show(dialogCtx)` into `CallLimitDialog.show(...)` |
| **New Group Muted Option** | `conversation_list_page.dart`, `create_group_sheet.dart` | Keep muted `0.42` opacity style for `!isPro`; on tap show toast `"You don't have a Pro plan. Buy Pro to get full features"` (and optionally offer `"Upgrade"` action on toast or open `ProPaywallSheet`) |
| **App Bootstrap / Auth** | `lib/src/app.dart` / Vault unlock flow | Call `IapPurchaseService.instance.init()` once authenticated so pending/renewed receipts auto-sync |
| **API Client** | `lib/src/core/constants/api_constants.dart`, `server_api_service.dart` | Add `/subscription/plans`, `/subscription/verify`, `/subscription/restore` methods |

---

## 5. Edge Cases & Stealth Security Rules

1. **Stealth Privacy:** Paywall & receipts must live strictly inside the **unlocked non-duress Vault**. Never expose subscription UI, purchase prompts, or paywalls on `CalculatorPage` or inside **Duress Mode**!
2. **Calculator Lock During Checkout:** Verify `AppPreferences.isPresentingExternalOverlay = true` protects Android Google Play Billing bottom sheets, Android 3DS/UPI bank redirect flows, and iOS Face ID / Password StoreKit sheets from locking the app to `CalculatorPage` when returning.
3. **Offline / Interrupted Checkout Recovery:** If the user pays and loses internet before `POST /subscription/verify` completes, keep the unacknowledged purchase in the store queue and automatically re-verify on the next `resumed` / Vault unlock / socket reconnect.
4. **Pro -> Free Expiry Mid-Session:** When backend webhook or expiry sweeper emits `subscription_updated` (`is_pro: false`), `SubscriptionService` updates immediately -> `AdManagerService` enables banner/interstitials, `New Group` returns to muted state, and `CallService` applies quota checks on the next/active call.
5. **Account Switching on Same Device:** When a user logs out / deletes account / swaps account, clear local plan cache (`SubscriptionService.instance.clear()`) and bind purchases with `userId` so Account A cannot accidentally unlock Account B unless explicitly restored.

---

## 6. Frontend QA & Release Verification Checklist

- [ ] **iOS Local (`Products.storekit`):** Purchase monthly, purchase yearly, verify `isPro` flips `true`, ads disappear immediately, `New Group` unlocks, 15-min call timer disappears.
- [ ] **iOS Sandbox:** Test on physical iPhone with Sandbox Apple ID (including Face ID confirmation without triggering Calculator lock).
- [ ] **Android Internal Testing Track:** Test with Play License Tester account (normal purchase, slow/pending test card, declined card, subscription upgrade Monthly -> Yearly, cancel + expiry).
- [ ] **Restore Purchases:** Uninstall & reinstall app, sign into the same account, tap **Restore Purchases** -> verifies with backend and restores Pro without double-charging.
- [ ] **Store Review Compliance:** Verify Paywall displays localized price, auto-renewal disclosure, Restore Purchases button, Terms of Use link, and Privacy Policy link on both iOS and Android.
