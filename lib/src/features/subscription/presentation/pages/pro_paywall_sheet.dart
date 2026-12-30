import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../chat/domain/services/call_service.dart';
import '../../../chat/domain/services/socket_chat_service.dart';
import '../../domain/models/iap_product.dart';
import '../../domain/services/ad_manager_service.dart';
import '../../domain/services/iap_purchase_service.dart';
import '../../domain/services/subscription_service.dart';

/// Store-compliant subscription paywall presented strictly inside the unlocked
/// non-duress Vault. Styled to match the app's iOS Liquid Glass aesthetic.
class ProPaywallSheet extends StatefulWidget {
  final IapPurchaseService? iapService;
  final SubscriptionService? subscriptionService;
  final bool disableStealthGuardForTest;

  const ProPaywallSheet({
    super.key,
    this.iapService,
    this.subscriptionService,
    this.disableStealthGuardForTest = false,
  });

  static bool _isShowing = false;

  static Future<void> show(
    BuildContext context, {
    IapPurchaseService? iapService,
    SubscriptionService? subscriptionService,
  }) async {
    if (_isShowing) return;
    if (SocketChatService.instance.isDuressModeActive ||
        CallService.instance.isCalculatorVisibleNotifier.value) {
      return;
    }
    if (!context.mounted) return;

    _isShowing = true;
    HapticFeedback.selectionClick();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Colors.transparent,
        barrierColor: AppTheme.overlayScrim(isDark),
        constraints: const BoxConstraints(maxWidth: 540),
        builder: (_) => ProPaywallSheet(
          iapService: iapService,
          subscriptionService: subscriptionService,
        ),
      );
    } finally {
      _isShowing = false;
    }
  }

  @override
  State<ProPaywallSheet> createState() => _ProPaywallSheetState();
}

class _ProPaywallSheetState extends State<ProPaywallSheet> {
  late final IapPurchaseService _iap;
  late final SubscriptionService _sub;

  String? _selectedProductId;
  bool _wasProOnOpen = false;
  bool _didCloseAfterUpgrade = false;

  @override
  void initState() {
    super.initState();
    _iap = widget.iapService ?? IapPurchaseService.instance;
    _sub = widget.subscriptionService ?? SubscriptionService.instance;
    _wasProOnOpen = _sub.isPro;

    if (!widget.disableStealthGuardForTest) {
      AdManagerService.instance.setPaywallVisible(true);
    }

    _iap.clearTransientMessage();
    _iap.stateNotifier.addListener(_onIapStateChanged);
    _sub.planNotifier.addListener(_onPlanChanged);
    _syncDefaultSelection(_iap.state.products);

    if (!_iap.state.hasAttemptedLoad || _iap.state.products.isEmpty) {
      unawaited(_iap.loadCatalog());
    }
  }

  @override
  void dispose() {
    _iap.stateNotifier.removeListener(_onIapStateChanged);
    _sub.planNotifier.removeListener(_onPlanChanged);
    if (!widget.disableStealthGuardForTest) {
      AdManagerService.instance.setPaywallVisible(false);
    }
    super.dispose();
  }

  void _onIapStateChanged() {
    if (!mounted) return;
    _syncDefaultSelection(_iap.state.products);
    setState(() {});
  }

  void _onPlanChanged() {
    if (!mounted || _didCloseAfterUpgrade) return;
    if (!_wasProOnOpen && _sub.isPro) {
      _didCloseAfterUpgrade = true;
      HapticFeedback.mediumImpact();
      AppToast.show('Pro activated! Enjoy unlimited calls, groups, and no ads.');
      Navigator.of(context).maybePop();
    }
  }

  void _syncDefaultSelection(List<IapProduct> products) {
    if (products.isEmpty) {
      _selectedProductId = null;
      return;
    }
    final exists = products.any((p) => p.productId == _selectedProductId);
    if (exists) return;
    final yearly = products.where((p) => p.isYearly);
    _selectedProductId = yearly.isNotEmpty
        ? yearly.first.productId
        : products.first.productId;
  }

  IapProduct? _selectedProduct(List<IapProduct> products) {
    if (products.isEmpty) return null;
    for (final p in products) {
      if (p.productId == _selectedProductId) return p;
    }
    return products.first;
  }

  Future<void> _onContinuePressed(IapProduct product) async {
    HapticFeedback.mediumImpact();
    await _iap.purchasePlan(product);
  }

  Future<void> _onRestorePressed() async {
    HapticFeedback.selectionClick();
    await _iap.restorePurchases();
    if (!mounted) return;
    final msg = _iap.state.message;
    if (msg != null && msg.isNotEmpty && _iap.state.status != IapUiState.success) {
      AppToast.show(msg, isError: _iap.state.status == IapUiState.error);
    }
  }

  Future<void> _openLegal(String url) async {
    HapticFeedback.selectionClick();
    final ok = await _iap.openExternalLegalUrl(url);
    if (!ok && mounted) {
      AppToast.show('Could not open link right now.', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final media = MediaQuery.of(context);
    final isWide = media.size.width >= 600;
    final sheetBg = isDark ? const Color(0xFF141416) : const Color(0xFFF2F2F7);
    final cardBg = isDark ? const Color(0xFF1C1C1E) : Colors.white;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.black.withValues(alpha: 0.06);

    final iapState = _iap.state;
    final selected = _selectedProduct(iapState.products);
    final isIOS = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    final storeName = isIOS ? 'App Store' : 'Google Play';

    return Padding(
      padding: EdgeInsets.fromLTRB(
        isWide ? 16 : 0,
        0,
        isWide ? 16 : 0,
        isWide ? 16 : 0,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: media.size.height * 0.92),
        child: Container(
          decoration: BoxDecoration(
            color: sheetBg,
            borderRadius: isWide
                ? BorderRadius.circular(28)
                : const BorderRadius.vertical(top: Radius.circular(28)),
            border: Border.all(color: borderColor),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.55 : 0.18),
                blurRadius: 32,
                offset: const Offset(0, -4),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Handle & close button
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 12, 0),
                  child: Row(
                    children: [
                      const SizedBox(width: 36),
                      Expanded(
                        child: Center(
                          child: Container(
                            width: 38,
                            height: 4.5,
                            decoration: BoxDecoration(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.24)
                                  : Colors.black.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(99),
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: iapState.isBusy
                            ? null
                            : () => Navigator.of(context).maybePop(),
                        tooltip: 'Close',
                        style: IconButton.styleFrom(
                          backgroundColor: isDark
                              ? Colors.white.withValues(alpha: 0.08)
                              : Colors.black.withValues(alpha: 0.06),
                          minimumSize: const Size(32, 32),
                          padding: EdgeInsets.zero,
                        ),
                        icon: Icon(
                          CupertinoIcons.xmark,
                          size: 16,
                          color: AppTheme.primaryText(isDark),
                        ),
                      ),
                    ],
                  ),
                ),

                Flexible(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildHero(isDark),
                        const SizedBox(height: 14),
                        _buildBenefitsCard(isDark, cardBg, borderColor),
                        const SizedBox(height: 14),
                        _buildPlansSection(
                          isDark: isDark,
                          cardBg: cardBg,
                          borderColor: borderColor,
                          iapState: iapState,
                        ),
                        if (iapState.message != null &&
                            iapState.message!.isNotEmpty &&
                            iapState.products.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          _buildStatusBanner(isDark, iapState),
                        ],
                        const SizedBox(height: 14),
                        _buildPrimaryButton(
                          isDark: isDark,
                          iapState: iapState,
                          selected: selected,
                        ),
                        const SizedBox(height: 10),
                        _buildComplianceFooter(
                          isDark: isDark,
                          storeName: storeName,
                          iapState: iapState,
                          selected: selected,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHero(bool isDark) {
    return Column(
      children: [
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF0A84FF), Color(0xFF30D158)],
            ),
            boxShadow: [
              BoxShadow(
                color: AppTheme.primaryColor.withValues(alpha: 0.30),
                blurRadius: 16,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          child: const Icon(
            CupertinoIcons.checkmark_seal_fill,
            color: Colors.white,
            size: 26,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Upgrade to Pro',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.6,
            color: AppTheme.primaryText(isDark),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Unlimited calling, zero ads, and full group access.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13.5,
            height: 1.3,
            color: AppTheme.secondaryText(isDark),
          ),
        ),
      ],
    );
  }

  Widget _buildBenefitsCard(bool isDark, Color cardBg, Color borderColor) {
    const items = [
      (
        icon: CupertinoIcons.phone_fill_arrow_up_right,
        color: Color(0xFF0A84FF),
        title: 'Unlimited Voice & Video Calls',
        subtitle: 'Remove the 15-minute Free call quota',
      ),
      (
        icon: CupertinoIcons.nosign,
        color: Color(0xFF30D158),
        title: 'Ad-Free & Instant Calls',
        subtitle: 'No banners, interstitials, or pre-call ads',
      ),
      (
        icon: CupertinoIcons.person_2_fill,
        color: Color(0xFFFF9F0A),
        title: 'Create & Manage Groups',
        subtitle: 'Start private group chats anytime',
      ),
    ];

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0)
              Divider(
                height: 14,
                thickness: 0.6,
                color: AppTheme.listDivider(isDark),
              ),
            Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: items[i].color.withValues(alpha: isDark ? 0.20 : 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(items[i].icon, size: 17, color: items[i].color),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        items[i].title,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.2,
                          color: AppTheme.primaryText(isDark),
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        items[i].subtitle,
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.secondaryText(isDark),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                const Icon(
                  CupertinoIcons.checkmark_circle_fill,
                  size: 18,
                  color: AppTheme.onlineGreen,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPlansSection({
    required bool isDark,
    required Color cardBg,
    required Color borderColor,
    required IapState iapState,
  }) {
    if (iapState.status == IapUiState.loadingProducts &&
        iapState.products.isEmpty) {
      return Container(
        height: 132,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: borderColor),
        ),
        child: const CupertinoActivityIndicator(radius: 13),
      );
    }

    if (iapState.products.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: borderColor),
        ),
        child: Column(
          children: [
            Icon(
              CupertinoIcons.wifi_exclamationmark,
              size: 26,
              color: AppTheme.secondaryText(isDark),
            ),
            const SizedBox(height: 8),
            Text(
              iapState.message ??
                  'Subscription plans are unavailable right now.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                color: AppTheme.secondaryText(isDark),
              ),
            ),
            const SizedBox(height: 12),
            TextButton.icon(
              onPressed: () => _iap.loadCatalog(forceRefresh: true),
              icon: const Icon(CupertinoIcons.refresh, size: 16),
              label: const Text('Try Again'),
            ),
          ],
        ),
      );
    }

    return Column(
      children: [
        for (var i = 0; i < iapState.products.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          _buildPlanCard(
            product: iapState.products[i],
            isSelected: iapState.products[i].productId == _selectedProductId,
            isDark: isDark,
            cardBg: cardBg,
            borderColor: borderColor,
            disabled: iapState.isBusy,
          ),
        ],
      ],
    );
  }

  Widget _buildPlanCard({
    required IapProduct product,
    required bool isSelected,
    required bool isDark,
    required Color cardBg,
    required Color borderColor,
    required bool disabled,
  }) {
    final accent = AppTheme.primaryColor;
    final equivalent = product.equivalentMonthlyPriceLabel;

    return Semantics(
      selected: isSelected,
      button: true,
      child: GestureDetector(
        onTap: disabled
            ? null
            : () {
                HapticFeedback.selectionClick();
                setState(() => _selectedProductId = product.productId);
              },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: isSelected
                ? accent.withValues(alpha: isDark ? 0.16 : 0.08)
                : cardBg,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: isSelected ? accent : borderColor,
              width: isSelected ? 1.8 : 1.0,
            ),
          ),
          child: Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isSelected ? accent : Colors.transparent,
                  border: Border.all(
                    color: isSelected
                        ? accent
                        : (isDark ? Colors.white38 : Colors.black26),
                    width: 1.8,
                  ),
                ),
                child: isSelected
                    ? const Icon(Icons.check, size: 14, color: Colors.white)
                    : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            product.isYearly ? 'Yearly' : 'Monthly',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.3,
                              color: AppTheme.primaryText(isDark),
                            ),
                          ),
                        ),
                        if (product.badgeText != null) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2.5,
                            ),
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                colors: [Color(0xFF0A84FF), Color(0xFF30D158)],
                              ),
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              product.badgeText!.toUpperCase(),
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.4,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      product.introOfferText ??
                          (equivalent != null
                              ? 'Just $equivalent, billed annually'
                              : 'Flexible billing, cancel anytime'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: product.hasFreeTrial
                            ? AppTheme.onlineGreen
                            : AppTheme.secondaryText(isDark),
                        fontWeight: product.hasFreeTrial
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    product.formattedPrice,
                    style: TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.3,
                      color: AppTheme.primaryText(isDark),
                    ),
                  ),
                  Text(
                    product.periodShortLabel,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: AppTheme.secondaryText(isDark),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStatusBanner(bool isDark, IapState iapState) {
    final (Color bg, Color fg, IconData icon) = switch (iapState.status) {
      IapUiState.error => (
        const Color(0xFFFF453A).withValues(alpha: isDark ? 0.16 : 0.10),
        const Color(0xFFFF453A),
        CupertinoIcons.exclamationmark_circle_fill,
      ),
      IapUiState.pending => (
        const Color(0xFFFF9F0A).withValues(alpha: isDark ? 0.16 : 0.12),
        const Color(0xFFFF9F0A),
        CupertinoIcons.clock_fill,
      ),
      IapUiState.success => (
        AppTheme.onlineGreen.withValues(alpha: isDark ? 0.16 : 0.12),
        AppTheme.onlineGreen,
        CupertinoIcons.checkmark_circle_fill,
      ),
      _ => (
        AppTheme.primaryColor.withValues(alpha: isDark ? 0.14 : 0.08),
        AppTheme.primaryColor,
        CupertinoIcons.info_circle_fill,
      ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: fg),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              iapState.message ?? '',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPrimaryButton({
    required bool isDark,
    required IapState iapState,
    required IapProduct? selected,
  }) {
    final isBusy = iapState.isBusy;
    final enabled = !isBusy && selected != null && iapState.storeAvailable;

    final String label = switch (iapState.status) {
      IapUiState.purchasing => 'Opening Store...',
      IapUiState.verifying => 'Activating Pro...',
      IapUiState.restoring => 'Restoring...',
      _ => selected == null
          ? 'Continue'
          : (selected.hasFreeTrial
                ? 'Start Free Trial'
                : 'Continue — ${selected.formattedPrice}${selected.periodShortLabel}'),
    };

    return SizedBox(
      height: 52,
      child: ElevatedButton(
        onPressed: enabled ? () => _onContinuePressed(selected) : null,
        style: ElevatedButton.styleFrom(
          backgroundColor: AppTheme.primaryColor,
          foregroundColor: Colors.white,
          disabledBackgroundColor: AppTheme.primaryColor.withValues(
            alpha: isDark ? 0.35 : 0.40,
          ),
          disabledForegroundColor: Colors.white70,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
        child: isBusy
            ? Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              )
            : Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.2,
                ),
              ),
      ),
    );
  }

  Widget _buildComplianceFooter({
    required bool isDark,
    required String storeName,
    required IapState iapState,
    required IapProduct? selected,
  }) {
    final disclosure = selected != null
        ? 'Auto-renewing ${selected.isYearly ? 'annual' : 'monthly'} subscription '
            '(${selected.formattedPrice}${selected.periodShortLabel}). '
            'Payment is charged to your $storeName account upon confirmation. '
            'Renews automatically unless canceled in $storeName settings at least '
            '24 hours before the end of the current period.'
        : 'Subscriptions auto-renew unless canceled in $storeName settings at '
            'least 24 hours before the end of the current billing period.';

    final linkStyle = TextStyle(
      fontSize: 12.5,
      fontWeight: FontWeight.w600,
      color: AppTheme.primaryColor,
    );

    return Column(
      children: [
        Text(
          disclosure,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 11,
            height: 1.4,
            color: AppTheme.secondaryText(isDark),
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          runSpacing: 4,
          children: [
            TextButton(
              onPressed: iapState.isBusy ? null : _onRestorePressed,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              ),
              child: Text('Restore Purchases', style: linkStyle),
            ),
            Text(
              '·',
              style: TextStyle(color: AppTheme.secondaryText(isDark)),
            ),
            TextButton(
              onPressed: () => _openLegal(iapState.termsUrl),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              ),
              child: Text('Terms of Use', style: linkStyle),
            ),
            Text(
              '·',
              style: TextStyle(color: AppTheme.secondaryText(isDark)),
            ),
            TextButton(
              onPressed: () => _openLegal(iapState.privacyUrl),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              ),
              child: Text('Privacy Policy', style: linkStyle),
            ),
          ],
        ),
      ],
    );
  }
}
