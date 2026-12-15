import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import '../../../../core/config/app_preferences.dart';
import '../../../../core/utils/keyboard_dismiss_observer.dart';
import '../../../auth/domain/services/pin_throttle_service.dart';
import '../../../auth/presentation/pages/privacy_consent_page.dart';
import '../../domain/calculator_logic.dart';
import '../widgets/calculator_button.dart';
import '../widgets/calculator_display.dart';
import '../../../chat/domain/services/call_service.dart';
import '../../../chat/domain/services/socket_chat_service.dart';
import '../../../chat/presentation/pages/vault_home_page.dart';

class _FastTap extends StatelessWidget {
  final VoidCallback onPress;
  final Widget child;
  const _FastTap({required this.onPress, required this.child});

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.opaque, // whole cell is tappable, including gaps
      onPointerDown: (_) {
        onPress();
      },
      child: child,
    );
  }
}

class CalculatorPage extends StatefulWidget {
  const CalculatorPage({super.key});

  @override
  State<CalculatorPage> createState() => _CalculatorPageState();
}

class _CalculatorPageState extends State<CalculatorPage>
    with WidgetsBindingObserver {
  late final CalculatorLogic _logic;
  final ValueNotifier<int> _tick = ValueNotifier(0);
  bool _isNavigating = false;

  void _refresh() => _tick.value++;

  @override
  void initState() {
    super.initState();
    _logic = CalculatorLogic(
      onFailedPinAttempt: () {
        debugPrint('[PIN_DEBUG][CalculatorPage] onFailedPinAttempt triggered');
        unawaited(PinThrottleService.instance.recordFailedAttempt());
      },
    );
    debugPrint(
      '[PIN_DEBUG][CalculatorPage.initState] '
      'isDeviceReadyLocally=${AppPreferences.isDeviceReadyLocally}, '
      'hasConsented=${AppPreferences.getHasConsented()}, '
      'isLockedOut=${PinThrottleService.instance.isLockedOut}, '
      'failedAttemptsInRound=${PinThrottleService.instance.failedAttempts}, '
      'stage=${PinThrottleService.instance.lockoutStage}',
    );
    WidgetsBinding.instance.addObserver(this);
    hideKeyboardNow();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      CallService.instance.isCalculatorVisibleNotifier.value = true;
      SocketChatService.instance.disconnectIfNotAllowed();
      hideKeyboardNow();
    });
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    if (WidgetsBinding.instance.platformDispatcher.views.first.viewInsets.bottom > 0) {
      hideKeyboardNow();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      hideKeyboardNow();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        hideKeyboardNow();
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tick.dispose();
    super.dispose();
  }

  void _handleButton(String symbol) {
    if (_isNavigating) {
      debugPrint(
        '[PIN_DEBUG][CalculatorPage._handleButton] ignored tap because _isNavigating=true',
      );
      return;
    }

    final trigger = _logic.input(symbol);
    _refresh();

    final isDigit = RegExp(r'^\d$').hasMatch(symbol);
    final safeSymbol = isDigit ? '<DIGIT>' : symbol;
    debugPrint(
      '[PIN_DEBUG][CalculatorPage._handleButton] symbol=$safeSymbol, '
      'displayLen=${_logic.displayValue.length}, '
      'standalone=${_logic.isStandaloneEntry}, '
      'rawOp=${_logic.rawOperator}, '
      'trigger=$trigger, '
      'isDeviceReadyLocally=${AppPreferences.isDeviceReadyLocally}',
    );

    if (trigger == CalculatorTrigger.vault) {
      unawaited(PinThrottleService.instance.resetOnSuccess());
      _triggerSecretVaultTransition(isDuress: false);
    } else if (trigger == CalculatorTrigger.duress) {
      unawaited(PinThrottleService.instance.resetOnSuccess());
      _triggerSecretVaultTransition(isDuress: true);
    }
    // CalculatorTrigger.throttled intentionally behaves as a normal calculator
    // to preserve disguise and prevent brute-force probing.
  }

  void _handleSwipeDelete() {
    if (_isNavigating) return;
    _logic.backspace();
    _refresh();
  }

  void _triggerSecretVaultTransition({bool isDuress = false}) {
    if (_isNavigating) {
      debugPrint(
        '[PIN_DEBUG][CalculatorPage._triggerSecretVaultTransition] aborted: _isNavigating=true',
      );
      return;
    }
    if (!AppPreferences.isDeviceReadyLocally) {
      debugPrint(
        '[PIN_DEBUG][CalculatorPage._triggerSecretVaultTransition] aborted: isDeviceReadyLocally=false',
      );
      return;
    }
    _isNavigating = true;

    _logic.clearAll();
    _refresh();

    final hasConsented = AppPreferences.getHasConsented();
    debugPrint(
      '[PIN_DEBUG][CalculatorPage._triggerSecretVaultTransition] '
      'navigating (isDuress=$isDuress, hasConsented=$hasConsented)',
    );

    SocketChatService.instance.isDuressModeActive = isDuress;
    CallService.instance.isCalculatorVisibleNotifier.value = false;

    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (context, animation, secondaryAnimation) {
          if (!hasConsented) {
            return const PrivacyConsentPage();
          }
          return VaultHomePage(isDuressMode: isDuress);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      resizeToAvoidBottomInset: false,
      backgroundColor: Colors.black,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth <= 0 || constraints.maxHeight <= 0) {
              return const SizedBox();
            }

            final maxWidth = constraints.maxWidth;
            final maxHeight = constraints.maxHeight;
            final isWideScreen = maxWidth >= 600;

            return ValueListenableBuilder<int>(
              valueListenable: _tick,
              builder: (context, _, _) {
                final String clearLabel = _logic.clearButtonLabel;
                final String? activeOp = _logic.activeOperator;

                if (isWideScreen) {
                  // ─── iPad / Tablet Full-Screen Native Layout ───
                  const double horizontalPadding = 20.0;
                  const double bottomPadding = 20.0;
                  const double gap = 14.0;

                  final double availableWidth = maxWidth - (horizontalPadding * 2);
                  final double buttonWidth = (availableWidth - (gap * 3)) / 4;

                  final double maxKeypadHeightAllowed = maxHeight * 0.58;
                  final double calculatedHeight =
                      (maxKeypadHeightAllowed - (gap * 4) - bottomPadding) / 5;
                  final double buttonHeight = calculatedHeight.clamp(48.0, 120.0);

                  return Column(
                    children: [
                      // Display Area
                      Expanded(
                        child: GestureDetector(
                          onHorizontalDragEnd: (details) {
                            if (details.primaryVelocity != 0) {
                              _handleSwipeDelete();
                            }
                          },
                          child: CalculatorDisplay(
                            value: _logic.displayValue,
                            expression: _logic.expression,
                            isWideScreen: true,
                          ),
                        ),
                      ),

                      // Keypad Grid
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          horizontalPadding,
                          0,
                          horizontalPadding,
                          bottomPadding,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _buildTabletRow(
                              ['⌫', clearLabel, '%', '÷'],
                              [
                                CalculatorButtonType.function,
                                CalculatorButtonType.function,
                                CalculatorButtonType.function,
                                CalculatorButtonType.operator,
                              ],
                              buttonWidth,
                              buttonHeight,
                              gap,
                              activeOp,
                            ),
                            _buildTabletRow(
                              ['7', '8', '9', '×'],
                              [
                                CalculatorButtonType.digit,
                                CalculatorButtonType.digit,
                                CalculatorButtonType.digit,
                                CalculatorButtonType.operator,
                              ],
                              buttonWidth,
                              buttonHeight,
                              gap,
                              activeOp,
                            ),
                            _buildTabletRow(
                              ['4', '5', '6', '-'],
                              [
                                CalculatorButtonType.digit,
                                CalculatorButtonType.digit,
                                CalculatorButtonType.digit,
                                CalculatorButtonType.operator,
                              ],
                              buttonWidth,
                              buttonHeight,
                              gap,
                              activeOp,
                            ),
                            _buildTabletRow(
                              ['1', '2', '3', '+'],
                              [
                                CalculatorButtonType.digit,
                                CalculatorButtonType.digit,
                                CalculatorButtonType.digit,
                                CalculatorButtonType.operator,
                              ],
                              buttonWidth,
                              buttonHeight,
                              gap,
                              activeOp,
                            ),
                            _buildTabletRow(
                              ['+/-', '0', '.', '='],
                              [
                                CalculatorButtonType.function,
                                CalculatorButtonType.digit,
                                CalculatorButtonType.digit,
                                CalculatorButtonType.operator,
                              ],
                              buttonWidth,
                              buttonHeight,
                              gap,
                              activeOp,
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                } else {
                  // ─── iPhone / Mobile Layout ───
                  const double horizontalPadding = 16.0;
                  const double gap = 12.0;

                  final double availableKeypadWidth =
                      maxWidth - (horizontalPadding * 2);
                  final double maxButtonWidth =
                      (availableKeypadWidth - (gap * 3)) / 4;

                  final double maxKeypadHeightAllowed = maxHeight * 0.65;
                  final double maxButtonHeight =
                      (maxKeypadHeightAllowed - (gap * 4) - 16.0) / 5;

                  double buttonSize = min(maxButtonWidth, maxButtonHeight);
                  buttonSize = buttonSize.clamp(32.0, 95.0);

                  return Center(
                    child: SizedBox(
                      width: maxWidth,
                      child: Column(
                        children: [
                          // Display Area
                          Expanded(
                            child: GestureDetector(
                              onHorizontalDragEnd: (details) {
                                if (details.primaryVelocity != 0) {
                                  _handleSwipeDelete();
                                }
                              },
                              child: CalculatorDisplay(
                                value: _logic.displayValue,
                                expression: _logic.expression,
                                isWideScreen: false,
                              ),
                            ),
                          ),

                          // Mobile Keypad Grid
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                              horizontalPadding,
                              0,
                              horizontalPadding,
                              16,
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _buildPhoneRow(
                                  [clearLabel, '+/-', '%', '÷'],
                                  [
                                    CalculatorButtonType.function,
                                    CalculatorButtonType.function,
                                    CalculatorButtonType.function,
                                    CalculatorButtonType.operator,
                                  ],
                                  buttonSize,
                                  gap,
                                  activeOp,
                                ),
                                _buildPhoneRow(
                                  ['7', '8', '9', '×'],
                                  [
                                    CalculatorButtonType.digit,
                                    CalculatorButtonType.digit,
                                    CalculatorButtonType.digit,
                                    CalculatorButtonType.operator,
                                  ],
                                  buttonSize,
                                  gap,
                                  activeOp,
                                ),
                                _buildPhoneRow(
                                  ['4', '5', '6', '-'],
                                  [
                                    CalculatorButtonType.digit,
                                    CalculatorButtonType.digit,
                                    CalculatorButtonType.digit,
                                    CalculatorButtonType.operator,
                                  ],
                                  buttonSize,
                                  gap,
                                  activeOp,
                                ),
                                _buildPhoneRow(
                                  ['1', '2', '3', '+'],
                                  [
                                    CalculatorButtonType.digit,
                                    CalculatorButtonType.digit,
                                    CalculatorButtonType.digit,
                                    CalculatorButtonType.operator,
                                  ],
                                  buttonSize,
                                  gap,
                                  activeOp,
                                ),
                                _buildPhoneBottomRow(buttonSize, gap, activeOp),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }
              },
            );
          },
        ),
      ),
    );
  }

  Widget _buildTabletRow(
    List<String> labels,
    List<CalculatorButtonType> types,
    double buttonWidth,
    double buttonHeight,
    double gap,
    String? activeOp,
  ) {
    final cellWidth = buttonWidth + gap;
    final cellHeight = buttonHeight + gap;

    return SizedBox(
      height: cellHeight,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: List.generate(4, (index) {
          final label = labels[index];
          final isSelected = activeOp != null && activeOp == label;

          return _FastTap(
            onPress: () => _handleButton(label),
            child: SizedBox(
              width: cellWidth,
              height: cellHeight,
              child: CalculatorButton(
                label: label,
                type: types[index],
                isSelected: isSelected,
                buttonSize: buttonWidth,
                buttonHeight: buttonHeight,
                isTablet: true,
                onTap: () {},
              ),
            ),
          );
        }),
      ),
    );
  }

  Widget _buildPhoneRow(
    List<String> labels,
    List<CalculatorButtonType> types,
    double buttonSize,
    double gap,
    String? activeOp,
  ) {
    final cellWidth = buttonSize + (gap * 0.75);
    final cellHeight = buttonSize + gap;

    return SizedBox(
      height: cellHeight,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: List.generate(4, (index) {
          final label = labels[index];
          final isSelected = activeOp != null && activeOp == label;

          return _FastTap(
            onPress: () => _handleButton(label),
            child: SizedBox(
              width: cellWidth,
              height: cellHeight,
              child: CalculatorButton(
                label: label,
                type: types[index],
                isSelected: isSelected,
                buttonSize: buttonSize,
                isTablet: false,
                onTap: () {},
              ),
            ),
          );
        }),
      ),
    );
  }

  Widget _buildPhoneBottomRow(double buttonSize, double gap, String? activeOp) {
    final cellWidth = buttonSize + (gap * 0.75);
    final zeroCellWidth = cellWidth * 2;
    final cellHeight = buttonSize + gap;

    return SizedBox(
      height: cellHeight,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _FastTap(
            onPress: () => _handleButton('0'),
            child: SizedBox(
              width: zeroCellWidth,
              height: cellHeight,
              child: CalculatorButton(
                label: '0',
                isZero: true,
                type: CalculatorButtonType.digit,
                buttonSize: buttonSize,
                isTablet: false,
                onTap: () {},
              ),
            ),
          ),
          _FastTap(
            onPress: () => _handleButton('.'),
            child: SizedBox(
              width: cellWidth,
              height: cellHeight,
              child: CalculatorButton(
                label: '.',
                type: CalculatorButtonType.digit,
                buttonSize: buttonSize,
                isTablet: false,
                onTap: () {},
              ),
            ),
          ),
          _FastTap(
            onPress: () => _handleButton('='),
            child: SizedBox(
              width: cellWidth,
              height: cellHeight,
              child: CalculatorButton(
                label: '=',
                type: CalculatorButtonType.operator,
                isSelected: activeOp == '=',
                buttonSize: buttonSize,
                isTablet: false,
                onTap: () {},
              ),
            ),
          ),
        ],
      ),
    );
  }
}
