import 'package:flutter/material.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../calculator/presentation/pages/calculator_page.dart';
import '../../domain/models/device_auth_models.dart';
import '../controllers/auth_bootstrap_controller.dart';
import 'pin_setup_page.dart';

/// Launch gate shown ONLY when no local `pin_hash` is cached yet
/// (brand-new device install or reinstall after uninstall).
///
/// Never falls back to any default PIN or PIN setup when offline.
class DeviceBootstrapPage extends StatefulWidget {
  final AuthBootstrapController? controller;

  const DeviceBootstrapPage({super.key, this.controller});

  @override
  State<DeviceBootstrapPage> createState() => _DeviceBootstrapPageState();
}

class _DeviceBootstrapPageState extends State<DeviceBootstrapPage> {
  late final AuthBootstrapController _controller;
  late final bool _ownsController;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? AuthBootstrapController();
    _controller.initialize();
  }

  @override
  void dispose() {
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final state = _controller.state;
        switch (state.phase) {
          case AuthBootstrapPhase.calculator:
            return const CalculatorPage();

          case AuthBootstrapPhase.pinSetup:
            return PinSetupPage(mode: state.pinSetupMode);

          case AuthBootstrapPhase.checking:
            return const Scaffold(
              backgroundColor: Colors.black,
              body: Center(
                child: CircularProgressIndicator(color: Colors.white),
              ),
            );

          case AuthBootstrapPhase.offlineRetry:
          case AuthBootstrapPhase.rateLimited:
            final isRateLimit = state.phase == AuthBootstrapPhase.rateLimited;
            final isDark = Theme.of(context).brightness == Brightness.dark;
            return Scaffold(
              backgroundColor:
                  isDark ? AppTheme.darkBackground : AppTheme.lightBackground,
              body: SafeArea(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 72,
                          height: 72,
                          decoration: BoxDecoration(
                            color: AppTheme.primaryColor.withValues(alpha: 0.12),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            isRateLimit
                                ? Icons.hourglass_top_rounded
                                : Icons.wifi_off_rounded,
                            size: 36,
                            color: AppTheme.primaryColor,
                          ),
                        ),
                        const SizedBox(height: 20),
                        Text(
                          isRateLimit
                              ? 'Too Many Attempts'
                              : 'Connect to Continue',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                            color: isDark ? Colors.white : Colors.black,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          state.errorMessage ??
                              'An internet connection is required to verify device setup.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 13,
                            color: AppTheme.subtitleGrey,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 24),
                        SizedBox(
                          width: double.infinity,
                          height: 48,
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppTheme.primaryColor,
                              foregroundColor: Colors.white,
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            onPressed: _controller.retry,
                            icon: const Icon(Icons.refresh_rounded, size: 20),
                            label: const Text(
                              'Retry',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                              ),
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
      },
    );
  }
}
