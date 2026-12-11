import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/config/app_preferences.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../calculator/presentation/pages/calculator_page.dart';
import '../../domain/models/device_auth_models.dart';
import '../controllers/pin_setup_controller.dart';
import '../widgets/pin_dots_field.dart';

/// First-time (or legacy account) Vault PIN setup screen.
class PinSetupPage extends StatefulWidget {
  final PinSetupMode mode;

  const PinSetupPage({
    super.key,
    this.mode = PinSetupMode.newDevice,
  });

  @override
  State<PinSetupPage> createState() => _PinSetupPageState();
}

class _PinSetupPageState extends State<PinSetupPage> {
  late final PinSetupController _controller;
  final TextEditingController _pinController = TextEditingController();
  final TextEditingController _confirmPinController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _controller = PinSetupController(mode: widget.mode);
  }

  @override
  void dispose() {
    _pinController.dispose();
    _confirmPinController.dispose();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _onSubmit() async {
    FocusScope.of(context).unfocus();
    HapticFeedback.mediumImpact();

    final result = await _controller.submit(
      pin: _pinController.text,
      confirmPin: _confirmPinController.text,
    );

    if (!mounted || result == null) return;

    if (result.phase == AuthBootstrapPhase.calculator) {
      if (widget.mode == PinSetupMode.newDevice) {
        await AppPreferences.setPendingFirstTimeConnectGuide(true);
      }
      if (!mounted) return;
      AppToast.show('Vault PIN saved. Enter your PIN in the calculator to unlock.');
      Navigator.of(context).pushAndRemoveUntil(
        PageRouteBuilder(
          transitionDuration: Duration.zero,
          reverseTransitionDuration: Duration.zero,
          pageBuilder: (_, _, _) => const CalculatorPage(),
        ),
        (route) => false,
      );
    }
  }

  void _showPrivacyDetails() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Privacy & Security'),
        content: const SingleChildScrollView(
          child: Text(
            '• End-to-End Encryption: Messages, photos, videos, and files are encrypted before leaving your device.\n\n'
            '• Calculator Disguise: Type your secret numeric PIN on the calculator keypad (and optionally tap "=") to access your private vault.\n\n'
            '• Zero Plain-Text PIN Storage: Only a salted cryptographic hash of your PIN is stored.',
            style: TextStyle(fontSize: 13, height: 1.45),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        return Scaffold(
          backgroundColor:
              isDark ? AppTheme.darkBackground : AppTheme.lightBackground,
          body: SafeArea(
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 28, 20, 16),
                    children: [
                      Center(
                        child: Container(
                          width: 72,
                          height: 72,
                          decoration: BoxDecoration(
                            color:
                                AppTheme.primaryColor.withValues(alpha: 0.12),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.lock_person_rounded,
                            size: 36,
                            color: AppTheme.primaryColor,
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        widget.mode == PinSetupMode.legacySetPin
                            ? 'Secure Your Vault PIN'
                            : 'Set Your Secret Vault PIN',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                          letterSpacing: -0.4,
                          color: isDark ? Colors.white : Colors.black,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        widget.mode == PinSetupMode.legacySetPin
                            ? 'Please set a 4–8 digit PIN to protect your existing account on this device.'
                            : 'Create a 4–8 digit numeric PIN. Entering this PIN on the calculator screen unlocks your private vault.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppTheme.subtitleGrey,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 24),
                      Container(
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: isDark ? AppTheme.darkSurface : Colors.white,
                          borderRadius: BorderRadius.circular(20),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black
                                  .withValues(alpha: isDark ? 0.25 : 0.04),
                              blurRadius: 10,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            PinInputField(
                              controller: _pinController,
                              label: 'Create PIN (4–8 digits)',
                              hint: 'Enter numeric PIN',
                              icon: Icons.pin_outlined,
                              onChanged: (_) => _controller.clearError(),
                            ),
                            const SizedBox(height: 16),
                            PinInputField(
                              controller: _confirmPinController,
                              label: 'Confirm PIN',
                              hint: 'Re-enter numeric PIN',
                              icon: Icons.lock_outline_rounded,
                              textInputAction: TextInputAction.done,
                              onChanged: (_) => _controller.clearError(),
                            ),
                            if (_controller.errorMessage != null) ...[
                              const SizedBox(height: 14),
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: Colors.redAccent
                                      .withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(
                                      Icons.error_outline_rounded,
                                      size: 18,
                                      color: Colors.redAccent,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        _controller.errorMessage!,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: Colors.redAccent,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      Material(
                        color: isDark ? AppTheme.darkSurface : Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        clipBehavior: Clip.antiAlias,
                        child: CheckboxListTile(
                          value: _controller.acceptedTerms,
                          activeColor: AppTheme.primaryColor,
                          controlAffinity: ListTileControlAffinity.leading,
                          onChanged: _controller.isSubmitting
                              ? null
                              : (val) =>
                                  _controller.setAcceptedTerms(val ?? false),
                          title: Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                'I agree to the ',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: isDark ? Colors.white : Colors.black,
                                ),
                              ),
                              GestureDetector(
                                onTap: _showPrivacyDetails,
                                child: const Text(
                                  'Privacy Policy & Terms',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: AppTheme.primaryColor,
                                    decoration: TextDecoration.underline,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                  child: SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryColor,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: _controller.isSubmitting ? null : _onSubmit,
                      child: _controller.isSubmitting
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                valueColor:
                                    AlwaysStoppedAnimation<Color>(Colors.white),
                              ),
                            )
                          : const Text(
                              'Save PIN & Continue',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
