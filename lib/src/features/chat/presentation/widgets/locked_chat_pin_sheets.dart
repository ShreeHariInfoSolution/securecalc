import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/config/app_preferences.dart';
import '../../../../core/network/network_exceptions.dart';
import '../../../../core/storage/secure_storage_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/app_toast.dart';
import '../../domain/models/server_models.dart';
import '../../domain/services/server_api_service.dart';
import '../../domain/services/server_chat_manager.dart';
import '../pages/locked_chats_page.dart';

/// Orchestrates all Locked Chat PIN flows:
/// - Check status (`GET /users/me/lock-pin/status`)
/// - Setup and change with salted credentials when supported
/// - Verify / Lock / Unlock / Open Locked Chats with inline error & 429 handling
/// - Forgot PIN reset via Vault Passcode (`AppPreferences.verifyPin` + `POST /users/me/lock-pin/reset`)
class LockedChatPinFlow {
  LockedChatPinFlow._();

  static final RegExp _pinRegex = RegExp(r'^\d{4,6}$');

  static String? validateNewLockPin(String pin, {String? currentPin}) {
    final clean = pin.trim();
    if (!_pinRegex.hasMatch(clean)) {
      return 'PIN must be 4 to 6 digits.';
    }
    if (clean == '1234') {
      return 'PIN cannot be 1234. Please choose a stronger PIN.';
    }
    if (currentPin != null && clean == currentPin.trim()) {
      return 'New PIN must be different from your current PIN.';
    }
    return null;
  }

  /// Locks [chatId], automatically checking whether a custom Locked Chat PIN
  /// is set, prompting to create or enter it if needed, and updating local state.
  static Future<bool> lockChatWithFlow(
    BuildContext context, {
    required int chatId,
    String? chatName,
  }) async {
    final api = ServerApiService.instance;
    final cached = api.cachedLockPin;
    if (cached != null && cached.hasCustomPin) {
      try {
        final ok = await ServerChatManager.instance.lockChat(chatId);
        if (ok) AppToast.show('Chat locked');
        return ok;
      } on ApiException catch (e) {
        if (api.cachedLockPin?.isDefault != true) {
          AppToast.show(e.message, isError: true);
          return false;
        }
      } catch (e) {
        AppToast.show(AppToast.userFriendlyMessage(e), isError: true);
        return false;
      }
    }
    if (!context.mounted) return false;
    final sessionPin = ServerChatManager.instance.sessionLockPin;
    if (sessionPin != null && sessionPin.isNotEmpty) {
      final result = await _tryLockWithPin(context, chatId, sessionPin);
      if (result == _PinAttemptOutcome.success) {
        AppToast.show('Chat locked');
        return true;
      }
      if (result == _PinAttemptOutcome.abort) {
        return false;
      }
      // Incorrect/stale session PIN -> clear and fall through to status + prompt.
      ServerChatManager.instance.clearSessionLockPin();
    }

    if (!context.mounted) return false;
    final status = await _runWithLoading<LockPinStatusModel>(
      context,
      () => ServerApiService.instance.getLockPinStatus(),
    );
    if (status == null || !context.mounted) return false;

    if (status.supportsTokenOnly && status.hasCustomPin) {
      final ok = await _runWithLoading<bool>(
        context, () => ServerChatManager.instance.lockChat(chatId),
      );
      if (ok == true) AppToast.show('Chat locked');
      return ok == true;
    }

    if (status.isLockedOut) {
      AppToast.show(
        'Too many incorrect PIN attempts. Please try again later.',
        isError: true,
      );
      return false;
    }

    if (status.isDefault) {
      final newPin = await _showSetPinSheet(
        context,
        title: 'Set Locked Chat PIN',
        subtitle:
            'Create a 4–6 digit PIN to lock ${chatName != null && chatName.isNotEmpty ? chatName : "this chat"}.',
        confirmButtonLabel: 'Set PIN & Lock Chat',
      );
      if (newPin == null || !context.mounted) return false;

      final locked = await _runWithLoading<bool>(
        context,
        () => ServerChatManager.instance.lockChat(chatId, pin: newPin),
      );
      if (locked == true) {
        AppToast.show('Chat locked');
        return true;
      }
      return false;
    }

    final targetLabel =
        chatName != null && chatName.isNotEmpty ? chatName : 'this chat';
    final confirmed = await _showEnterPinSheet(
      context,
      title: 'Lock Chat',
      subtitle: 'Enter your 4–6 digit Locked Chat PIN to lock $targetLabel.',
      actionLabel: 'Lock Chat',
      onVerifyPin: (pin) async {
        await ServerChatManager.instance.lockChat(chatId, pin: pin);
      },
    );

    if (confirmed) {
      AppToast.show('Chat locked');
    }
    return confirmed;
  }

  /// Unlocks [chatId], prompting for the Locked Chat PIN if not already verified
  /// in memory, or guiding first-time PIN setup if `is_default == true`.
  static Future<bool> unlockChatWithFlow(
    BuildContext context, {
    required int chatId,
    String? chatName,
    String? knownPin,
  }) async {
    final candidatePin =
        knownPin ?? ServerChatManager.instance.sessionLockPin;
    if (candidatePin != null && candidatePin.isNotEmpty) {
      final result = await _tryUnlockWithPin(context, chatId, candidatePin);
      if (result == _PinAttemptOutcome.success) {
        AppToast.show(
          chatName != null && chatName.isNotEmpty
              ? 'Chat with $chatName unlocked'
              : 'Chat unlocked',
        );
        return true;
      }
      if (result == _PinAttemptOutcome.abort) {
        return false;
      }
      ServerChatManager.instance.clearSessionLockPin();
    }

    if (!context.mounted) return false;
    final status = await _runWithLoading<LockPinStatusModel>(
      context,
      () => ServerApiService.instance.getLockPinStatus(),
    );
    if (status == null || !context.mounted) return false;

    if (status.isLockedOut) {
      AppToast.show(
        'Too many incorrect PIN attempts. Please try again later.',
        isError: true,
      );
      return false;
    }

    if (status.isDefault) {
      final newPin = await _showSetPinSheet(
        context,
        title: 'Set Locked Chat PIN',
        subtitle:
            'Create a 4–6 digit Locked Chat PIN to manage and unlock your chats.',
        confirmButtonLabel: 'Set PIN & Unlock',
      );
      if (newPin == null || !context.mounted) return false;

      final unlocked = await _runWithLoading<bool>(
        context,
        () => ServerChatManager.instance.unlockChat(chatId, pin: newPin),
      );
      if (unlocked == true) {
        AppToast.show(
          chatName != null && chatName.isNotEmpty
              ? 'Chat with $chatName unlocked'
              : 'Chat unlocked',
        );
        return true;
      }
      return false;
    }

    final targetLabel =
        chatName != null && chatName.isNotEmpty ? chatName : 'this chat';
    final confirmed = await _showEnterPinSheet(
      context,
      title: 'Unlock Chat',
      subtitle: 'Enter your 4–6 digit Locked Chat PIN to unlock $targetLabel.',
      actionLabel: 'Unlock Chat',
      onVerifyPin: (pin) async {
        await ServerChatManager.instance.unlockChat(chatId, pin: pin);
      },
    );

    if (confirmed) {
      AppToast.show(
        chatName != null && chatName.isNotEmpty
            ? 'Chat with $chatName unlocked'
            : 'Chat unlocked',
      );
    }
    return confirmed;
  }

  /// Opens [LockedChatsPage] after verifying the Locked Chat PIN (or prompting
  /// first-time setup if `is_default == true`).
  static Future<void> openLockedChats(
    BuildContext context, {
    bool isDuressMode = false,
    String? prefilledPin,
    ServerChatListPageModel? preloadedPage,
  }) async {
    if (isDuressMode) {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => const LockedChatsPage(
            lockPin: '',
            isDuressMode: true,
          ),
        ),
      );
      return;
    }

    final candidatePin =
        prefilledPin ?? ServerChatManager.instance.sessionLockPin;
    if (candidatePin != null && candidatePin.isNotEmpty &&
        ServerApiService.instance.cachedLockPin?.canVerifyLocally == true) {
      try {
        await ServerApiService.instance.verifyLockPin(candidatePin);
      } on ApiException catch (e) {
        ServerChatManager.instance.clearSessionLockPin();
        AppToast.show(e.message, isError: true);
        return;
      }
      if (!context.mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => LockedChatsPage(lockPin: candidatePin, initialPage: preloadedPage),
        ),
      );
      return;
    }

    if (candidatePin != null && candidatePin.isNotEmpty) {
      try {
        final page = await _runWithLoadingRaw<ServerChatListPageModel>(
          context,
          () => ServerApiService.instance.getLockedChats(
            pin: candidatePin,
            page: 1,
            limit: 20,
          ),
        );
        ServerChatManager.instance.setSessionLockPin(candidatePin);
        if (!context.mounted) return;
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => LockedChatsPage(
              lockPin: candidatePin,
              initialPage: page,
            ),
          ),
        );
        return;
      } on ApiException catch (e) {
        if (e.isRateLimited) {
          AppToast.show(e.message, isError: true);
          return;
        }
        if (e.statusCode == 401 || e.statusCode == 403) {
          if (prefilledPin == null) {
            ServerChatManager.instance.clearSessionLockPin();
          }
        } else {
          AppToast.show(e.message, isError: true);
          return;
        }
      } catch (e) {
        AppToast.show(AppToast.userFriendlyMessage(e), isError: true);
        return;
      }
    }

    if (!context.mounted) return;
    final status = await _runWithLoading<LockPinStatusModel>(
      context,
      () => ServerApiService.instance.getLockPinStatus(),
    );
    if (status == null || !context.mounted) return;

    if (status.isLockedOut) {
      AppToast.show(
        'Too many incorrect PIN attempts. Please try again later.',
        isError: true,
      );
      return;
    }

    if (status.isDefault) {
      final newPin = await _showSetPinSheet(
        context,
        title: 'Set Locked Chat PIN',
        subtitle:
            'Create a 4–6 digit Locked Chat PIN before opening Locked Chats.',
        confirmButtonLabel: 'Set PIN & Open',
      );
      if (newPin == null || !context.mounted) return;

      final initialPage = await _runWithLoading<ServerChatListPageModel>(
        context,
        () => ServerApiService.instance.getLockedChats(
          pin: newPin,
          page: 1,
          limit: 20,
        ),
      );
      if (initialPage == null || !context.mounted) return;

      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => LockedChatsPage(
            lockPin: newPin,
            initialPage: initialPage,
          ),
        ),
      );
      return;
    }

    String? verifiedPin;
    ServerChatListPageModel? initialPage;

    final confirmed = await _showEnterPinSheet(
      context,
      title: 'Locked Chats',
      subtitle: 'Enter your 4–6 digit Locked Chat PIN to view hidden chats.',
      actionLabel: 'Open Locked Chats',
      onVerifyPin: (pin) async {
        final page = await ServerApiService.instance.getLockedChats(
          pin: pin,
          page: 1,
          limit: 20,
        );
        ServerChatManager.instance.setSessionLockPin(pin);
        verifiedPin = pin;
        initialPage = page;
      },
    );

    if (confirmed && verifiedPin != null && context.mounted) {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => LockedChatsPage(
            lockPin: verifiedPin!,
            initialPage: initialPage,
          ),
        ),
      );
    }
  }

  /// Opens Set PIN (if `is_default == true`) or Change PIN (if already set,
  /// with an option to Reset via Vault Passcode if forgotten).
  static Future<bool> showManagePinFlow(BuildContext context) async {
    final status = await _runWithLoading<LockPinStatusModel>(
      context,
      () => ServerApiService.instance.getLockPinStatus(),
    );
    if (status == null || !context.mounted) return false;

    if (status.isDefault) {
      final newPin = await _showSetPinSheet(
        context,
        title: 'Set Locked Chat PIN',
        subtitle:
            'Choose a 4–6 digit PIN to protect your locked conversations.',
        confirmButtonLabel: 'Save PIN',
      );
      return newPin != null;
    }

    final updated = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppTheme.overlayScrim(
        Theme.of(context).brightness == Brightness.dark,
      ),
      constraints: const BoxConstraints(maxWidth: 540),
      builder: (_) => const _ChangeLockedChatPinSheet(),
    );
    return updated == true;
  }

  /// Resets the Locked Chat PIN after verifying the user's real Vault Passcode,
  /// then prompts them to set a new custom 4–6 digit PIN.
  /// Returns the newly set PIN on success, or `null` if cancelled.
  static Future<String?> showForgotResetFlow(BuildContext context) async {
    final verifiedReset = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppTheme.overlayScrim(
        Theme.of(context).brightness == Brightness.dark,
      ),
      constraints: const BoxConstraints(maxWidth: 540),
      builder: (_) => const _ForgotLockedChatPinSheet(),
    );

    if (verifiedReset != true || !context.mounted) return null;

    final newPin = await _showSetPinSheet(
      context,
      title: 'Create New Locked Chat PIN',
      subtitle:
          'Your Locked Chat PIN has been reset. Set a new 4–6 digit PIN now.',
      confirmButtonLabel: 'Save New PIN',
    );
    if (newPin == null) {
      AppToast.show('PIN was reset. You will be asked to set a new PIN when locking a chat.');
    }
    return newPin;
  }

  static Future<_PinAttemptOutcome> _tryLockWithPin(
    BuildContext context,
    int chatId,
    String pin,
  ) async {
    try {
      final ok = await _runWithLoadingRaw<bool>(
        context,
        () => ServerChatManager.instance.lockChat(chatId, pin: pin),
      );
      return ok ? _PinAttemptOutcome.success : _PinAttemptOutcome.abort;
    } on ApiException catch (e) {
      if (e.statusCode == 401 || e.statusCode == 403) {
        return _PinAttemptOutcome.invalidPin;
      }
      AppToast.show(e.message, isError: true);
      return _PinAttemptOutcome.abort;
    } catch (e) {
      AppToast.show(AppToast.userFriendlyMessage(e), isError: true);
      return _PinAttemptOutcome.abort;
    }
  }

  static Future<_PinAttemptOutcome> _tryUnlockWithPin(
    BuildContext context,
    int chatId,
    String pin,
  ) async {
    try {
      final ok = await _runWithLoadingRaw<bool>(
        context,
        () => ServerChatManager.instance.unlockChat(chatId, pin: pin),
      );
      return ok ? _PinAttemptOutcome.success : _PinAttemptOutcome.abort;
    } on ApiException catch (e) {
      if (e.statusCode == 401 || e.statusCode == 403) {
        return _PinAttemptOutcome.invalidPin;
      }
      AppToast.show(e.message, isError: true);
      return _PinAttemptOutcome.abort;
    } catch (e) {
      AppToast.show(AppToast.userFriendlyMessage(e), isError: true);
      return _PinAttemptOutcome.abort;
    }
  }

  static Future<String?> _showSetPinSheet(
    BuildContext context, {
    required String title,
    required String subtitle,
    required String confirmButtonLabel,
  }) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppTheme.overlayScrim(
        Theme.of(context).brightness == Brightness.dark,
      ),
      constraints: const BoxConstraints(maxWidth: 540),
      builder: (_) => _SetLockedChatPinSheet(
        title: title,
        subtitle: subtitle,
        confirmButtonLabel: confirmButtonLabel,
      ),
    );
  }

  static Future<bool> _showEnterPinSheet(
    BuildContext context, {
    required String title,
    required String subtitle,
    required String actionLabel,
    required Future<void> Function(String pin) onVerifyPin,
  }) async {
    final res = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppTheme.overlayScrim(
        Theme.of(context).brightness == Brightness.dark,
      ),
      constraints: const BoxConstraints(maxWidth: 540),
      builder: (_) => _EnterLockedChatPinSheet(
        title: title,
        subtitle: subtitle,
        actionLabel: actionLabel,
        onVerifyPin: onVerifyPin,
      ),
    );
    return res == true;
  }

  static Future<T?> _runWithLoading<T>(
    BuildContext context,
    Future<T> Function() action,
  ) async {
    try {
      return await _runWithLoadingRaw<T>(context, action);
    } on ApiException catch (e) {
      AppToast.show(e.message, isError: true);
      return null;
    } catch (e) {
      AppToast.show(AppToast.userFriendlyMessage(e), isError: true);
      return null;
    }
  }

  static Future<T> _runWithLoadingRaw<T>(
    BuildContext context,
    Future<T> Function() action,
  ) async {
    var dialogOpen = false;
    if (context.mounted) {
      dialogOpen = true;
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        useRootNavigator: true,
        barrierColor: Colors.black26,
        builder: (_) => const Center(
          child: CupertinoActivityIndicator(radius: 15),
        ),
      );
    }
    try {
      return await action();
    } finally {
      if (dialogOpen && context.mounted) {
        Navigator.of(context, rootNavigator: true).pop();
      }
    }
  }
}

enum _PinAttemptOutcome { success, invalidPin, abort }

// ─── Set First-Time / Post-Reset PIN Sheet ───────────────────────────────────

class _SetLockedChatPinSheet extends StatefulWidget {
  final String title;
  final String subtitle;
  final String confirmButtonLabel;

  const _SetLockedChatPinSheet({
    required this.title,
    required this.subtitle,
    required this.confirmButtonLabel,
  });

  @override
  State<_SetLockedChatPinSheet> createState() => _SetLockedChatPinSheetState();
}

class _SetLockedChatPinSheetState extends State<_SetLockedChatPinSheet> {
  final TextEditingController _pinCtl = TextEditingController();
  final TextEditingController _confirmCtl = TextEditingController();
  bool _obscurePin = true;
  bool _obscureConfirm = true;
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _pinCtl.dispose();
    _confirmCtl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final pin = _pinCtl.text.trim();
    final confirm = _confirmCtl.text.trim();

    final validationError = LockedChatPinFlow.validateNewLockPin(pin);
    if (validationError != null) {
      setState(() => _error = validationError);
      HapticFeedback.heavyImpact();
      return;
    }
    if (pin != confirm) {
      setState(() => _error = 'PINs do not match.');
      HapticFeedback.heavyImpact();
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      await ServerApiService.instance.setOrChangeLockPin(
        currentPin: '1234',
        newPin: pin,
      );
      ServerChatManager.instance.setSessionLockPin(pin);
      HapticFeedback.mediumImpact();
      AppToast.show('Locked Chat PIN saved');
      if (mounted) {
        Navigator.of(context).pop(pin);
      }
    } on ApiException catch (e) {
      HapticFeedback.heavyImpact();
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = e.message;
        });
      }
    } catch (e) {
      HapticFeedback.heavyImpact();
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = AppToast.userFriendlyMessage(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return _PinSheetShell(
      icon: CupertinoIcons.lock_shield_fill,
      accentColor: AppTheme.primaryColor,
      title: widget.title,
      subtitle: widget.subtitle,
      children: [
        _PinInputBox(
          controller: _pinCtl,
          label: 'New PIN (4–6 digits)',
          hint: 'Enter 4–6 digits (not 1234)',
          autofocus: true,
          obscure: _obscurePin,
          onToggleObscure: () => setState(() => _obscurePin = !_obscurePin),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
        ),
        const SizedBox(height: 12),
        _PinInputBox(
          controller: _confirmCtl,
          label: 'Confirm PIN',
          hint: 'Re-enter your PIN',
          obscure: _obscureConfirm,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submitting ? null : _submit(),
          onToggleObscure: () =>
              setState(() => _obscureConfirm = !_obscureConfirm),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          _ErrorBanner(message: _error!),
        ],
        const SizedBox(height: 18),
        _PrimaryPinButton(
          label: widget.confirmButtonLabel,
          isLoading: _submitting,
          onPressed: _submit,
        ),
      ],
    );
  }
}

// ─── Enter Locked Chat PIN Sheet ─────────────────────────────────────────────

class _EnterLockedChatPinSheet extends StatefulWidget {
  final String title;
  final String subtitle;
  final String actionLabel;
  final Future<void> Function(String pin) onVerifyPin;

  const _EnterLockedChatPinSheet({
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.onVerifyPin,
  });

  @override
  State<_EnterLockedChatPinSheet> createState() =>
      _EnterLockedChatPinSheetState();
}

class _EnterLockedChatPinSheetState extends State<_EnterLockedChatPinSheet> {
  final TextEditingController _pinCtl = TextEditingController();
  bool _obscure = true;
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _pinCtl.dispose();
    super.dispose();
  }

  Future<void> _submit([String? overridePin]) async {
    final pin = (overridePin ?? _pinCtl.text).trim();
    if (!RegExp(r'^\d{4,6}$').hasMatch(pin)) {
      setState(() => _error = 'Please enter your 4–6 digit PIN.');
      HapticFeedback.heavyImpact();
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      await widget.onVerifyPin(pin);
      ServerChatManager.instance.setSessionLockPin(pin);
      HapticFeedback.mediumImpact();
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on ApiException catch (e) {
      HapticFeedback.heavyImpact();
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = e.message;
        });
      }
    } catch (e) {
      HapticFeedback.heavyImpact();
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = AppToast.userFriendlyMessage(e);
        });
      }
    }
  }

  Future<void> _handleForgotPin() async {
    if (_submitting) return;
    FocusScope.of(context).unfocus();
    final newPin = await LockedChatPinFlow.showForgotResetFlow(context);
    if (newPin != null && mounted) {
      _pinCtl.text = newPin;
      await _submit(newPin);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return _PinSheetShell(
      icon: CupertinoIcons.lock_fill,
      accentColor: AppTheme.primaryColor,
      title: widget.title,
      subtitle: widget.subtitle,
      children: [
        _PinInputBox(
          controller: _pinCtl,
          label: 'Locked Chat PIN',
          hint: 'Enter 4–6 digits',
          autofocus: true,
          obscure: _obscure,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submitting ? null : _submit(),
          onToggleObscure: () => setState(() => _obscure = !_obscure),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          _ErrorBanner(message: _error!),
        ],
        const SizedBox(height: 18),
        _PrimaryPinButton(
          label: widget.actionLabel,
          isLoading: _submitting,
          onPressed: () => _submit(),
        ),
        const SizedBox(height: 10),
        Center(
          child: TextButton(
            onPressed: _submitting ? null : _handleForgotPin,
            child: Text(
              'Forgot Locked Chat PIN?',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: isDark
                    ? AppTheme.primaryColor
                    : AppTheme.primaryColor,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ─── Change Locked Chat PIN Sheet ────────────────────────────────────────────

class _ChangeLockedChatPinSheet extends StatefulWidget {
  const _ChangeLockedChatPinSheet();

  @override
  State<_ChangeLockedChatPinSheet> createState() =>
      _ChangeLockedChatPinSheetState();
}

class _ChangeLockedChatPinSheetState extends State<_ChangeLockedChatPinSheet> {
  final TextEditingController _currentCtl = TextEditingController();
  final TextEditingController _newCtl = TextEditingController();
  final TextEditingController _confirmCtl = TextEditingController();
  bool _obscureCurrent = true;
  bool _obscureNew = true;
  bool _obscureConfirm = true;
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _currentCtl.dispose();
    _newCtl.dispose();
    _confirmCtl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final current = _currentCtl.text.trim();
    final next = _newCtl.text.trim();
    final confirm = _confirmCtl.text.trim();

    if (!RegExp(r'^\d{4,6}$').hasMatch(current)) {
      setState(() => _error = 'Please enter your current 4–6 digit PIN.');
      HapticFeedback.heavyImpact();
      return;
    }

    final validationError =
        LockedChatPinFlow.validateNewLockPin(next, currentPin: current);
    if (validationError != null) {
      setState(() => _error = validationError);
      HapticFeedback.heavyImpact();
      return;
    }

    if (next != confirm) {
      setState(() => _error = 'New PINs do not match.');
      HapticFeedback.heavyImpact();
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      await ServerApiService.instance.setOrChangeLockPin(
        currentPin: current,
        newPin: next,
      );
      ServerChatManager.instance.setSessionLockPin(next);
      HapticFeedback.mediumImpact();
      AppToast.show('Locked Chat PIN updated');
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on ApiException catch (e) {
      HapticFeedback.heavyImpact();
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = e.message;
        });
      }
    } catch (e) {
      HapticFeedback.heavyImpact();
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = AppToast.userFriendlyMessage(e);
        });
      }
    }
  }

  Future<void> _handleForgotPin() async {
    if (_submitting) return;
    FocusScope.of(context).unfocus();
    final newPin = await LockedChatPinFlow.showForgotResetFlow(context);
    if (newPin != null && mounted) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _PinSheetShell(
      icon: CupertinoIcons.lock_rotation,
      accentColor: AppTheme.primaryColor,
      title: 'Change Locked Chat PIN',
      subtitle: 'Enter your current PIN and choose a new 4–6 digit PIN.',
      children: [
        _PinInputBox(
          controller: _currentCtl,
          label: 'Current PIN',
          hint: 'Enter current 4–6 digit PIN',
          autofocus: true,
          obscure: _obscureCurrent,
          onToggleObscure: () =>
              setState(() => _obscureCurrent = !_obscureCurrent),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
        ),
        const SizedBox(height: 12),
        _PinInputBox(
          controller: _newCtl,
          label: 'New PIN (4–6 digits)',
          hint: 'Enter new PIN (not 1234)',
          obscure: _obscureNew,
          onToggleObscure: () => setState(() => _obscureNew = !_obscureNew),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
        ),
        const SizedBox(height: 12),
        _PinInputBox(
          controller: _confirmCtl,
          label: 'Confirm New PIN',
          hint: 'Re-enter new PIN',
          obscure: _obscureConfirm,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submitting ? null : _submit(),
          onToggleObscure: () =>
              setState(() => _obscureConfirm = !_obscureConfirm),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          _ErrorBanner(message: _error!),
        ],
        const SizedBox(height: 18),
        _PrimaryPinButton(
          label: 'Update PIN',
          isLoading: _submitting,
          onPressed: _submit,
        ),
        const SizedBox(height: 10),
        Center(
          child: TextButton(
            onPressed: _submitting ? null : _handleForgotPin,
            child: const Text(
              'Forgot current PIN? Reset with Vault Passcode',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: AppTheme.primaryColor,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ─── Forgot PIN Reset via App Vault Passcode Sheet ───────────────────────────

class _ForgotLockedChatPinSheet extends StatefulWidget {
  const _ForgotLockedChatPinSheet();

  @override
  State<_ForgotLockedChatPinSheet> createState() =>
      _ForgotLockedChatPinSheetState();
}

class _ForgotLockedChatPinSheetState extends State<_ForgotLockedChatPinSheet> {
  final TextEditingController _passcodeCtl = TextEditingController();
  bool _obscure = true;
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _passcodeCtl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final passcode = _passcodeCtl.text.trim();
    if (passcode.length < 4 || !RegExp(r'^\d+$').hasMatch(passcode)) {
      setState(() => _error = 'Enter your numeric Vault Passcode.');
      HapticFeedback.heavyImpact();
      return;
    }

    if (!AppPreferences.verifyPin(passcode)) {
      setState(() => _error = 'Incorrect Vault Passcode.');
      HapticFeedback.heavyImpact();
      return;
    }

    final appPinHash = SecureStorageService.instance.pinHash;
    if (appPinHash == null || appPinHash.isEmpty) {
      setState(
        () => _error = 'Vault Passcode hash is unavailable on this device.',
      );
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      await ServerApiService.instance.resetLockPin(appPinHash: appPinHash);
      ServerChatManager.instance.clearSessionLockPin();
      HapticFeedback.mediumImpact();
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on ApiException catch (e) {
      HapticFeedback.heavyImpact();
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = e.message;
        });
      }
    } catch (e) {
      HapticFeedback.heavyImpact();
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = AppToast.userFriendlyMessage(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return _PinSheetShell(
      icon: CupertinoIcons.shield_lefthalf_fill,
      accentColor: const Color(0xFFF59E0B),
      title: 'Reset Locked Chat PIN',
      subtitle:
          'Verify your main Calculator Vault Passcode to reset your Locked Chat PIN.',
      children: [
        _PinInputBox(
          controller: _passcodeCtl,
          label: 'Vault Passcode',
          hint: 'Enter your calculator unlock passcode',
          maxLength: 8,
          autofocus: true,
          obscure: _obscure,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submitting ? null : _submit(),
          onToggleObscure: () => setState(() => _obscure = !_obscure),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          _ErrorBanner(message: _error!),
        ],
        const SizedBox(height: 18),
        _PrimaryPinButton(
          label: 'Verify & Reset PIN',
          isLoading: _submitting,
          onPressed: _submit,
        ),
      ],
    );
  }
}

// ─── Shared Responsive Bottom Sheet UI Primitives ────────────────────────────

class _PinSheetShell extends StatelessWidget {
  final IconData icon;
  final Color accentColor;
  final String title;
  final String subtitle;
  final List<Widget> children;

  const _PinSheetShell({
    required this.icon,
    required this.accentColor,
    required this.title,
    required this.subtitle,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final media = MediaQuery.of(context);
    final screenSize = media.size;
    final isWideViewport = screenSize.width >= 600;

    final sheetBg = isDark ? const Color(0xFF1C1C1E) : const Color(0xFFF2F2F7);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.black.withValues(alpha: 0.08);
    final radius = isWideViewport
        ? BorderRadius.circular(26)
        : const BorderRadius.vertical(top: Radius.circular(26));

    final bottomPad = isWideViewport
        ? (media.viewInsets.bottom > 0
                ? media.viewInsets.bottom
                : media.padding.bottom) +
            16
        : media.viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        isWideViewport ? 16 : 0,
        0,
        isWideViewport ? 16 : 0,
        bottomPad,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: screenSize.height * 0.88),
        child: Container(
          decoration: BoxDecoration(
            color: sheetBg,
            borderRadius: radius,
            border: Border.all(color: borderColor, width: 0.8),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.14),
                blurRadius: 24,
                offset: const Offset(0, -4),
              ),
            ],
          ),
          child: SafeArea(
            top: false,
            bottom: !isWideViewport,
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4.5,
                      decoration: BoxDecoration(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.24)
                            : Colors.black.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: accentColor.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(icon, size: 22, color: accentColor),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.4,
                                color: AppTheme.primaryText(isDark),
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              subtitle,
                              style: TextStyle(
                                fontSize: 13,
                                height: 1.3,
                                color: AppTheme.secondaryText(isDark),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      InkWell(
                        onTap: () => Navigator.of(context).pop(),
                        customBorder: const CircleBorder(),
                        child: Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.10)
                                : Colors.black.withValues(alpha: 0.06),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            CupertinoIcons.xmark,
                            size: 15,
                            color: AppTheme.secondaryText(isDark),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  ...children,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PinInputBox extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final String hint;
  final int maxLength;
  final bool autofocus;
  final bool obscure;
  final TextInputAction textInputAction;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onChanged;
  final VoidCallback onToggleObscure;

  const _PinInputBox({
    required this.controller,
    required this.label,
    required this.hint,
    this.maxLength = 6,
    this.autofocus = false,
    required this.obscure,
    this.textInputAction = TextInputAction.next,
    this.onSubmitted,
    this.onChanged,
    required this.onToggleObscure,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.black.withValues(alpha: 0.08);

    return Container(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor, width: 0.8),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: controller,
              autofocus: autofocus,
              obscureText: obscure,
              keyboardType: TextInputType.number,
              textInputAction: textInputAction,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(maxLength),
              ],
              onSubmitted: onSubmitted,
              onChanged: onChanged,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                letterSpacing: obscure ? 4.0 : 1.5,
                color: AppTheme.primaryText(isDark),
              ),
              decoration: InputDecoration(
                labelText: label,
                hintText: hint,
                labelStyle: TextStyle(
                  fontSize: 13,
                  letterSpacing: 0,
                  color: AppTheme.secondaryText(isDark),
                ),
                hintStyle: TextStyle(
                  fontSize: 14,
                  letterSpacing: 0,
                  color: AppTheme.secondaryText(isDark).withValues(alpha: 0.7),
                ),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
              ),
            ),
          ),
          IconButton(
            onPressed: onToggleObscure,
            icon: Icon(
              obscure
                  ? CupertinoIcons.eye_slash_fill
                  : CupertinoIcons.eye_fill,
              size: 19,
              color: AppTheme.secondaryText(isDark),
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  final String message;

  const _ErrorBanner({required this.message});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFFF3B30).withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: const Color(0xFFFF3B30).withValues(alpha: 0.35),
          width: 0.8,
        ),
      ),
      child: Row(
        children: [
          const Icon(
            CupertinoIcons.exclamationmark_circle_fill,
            size: 18,
            color: Color(0xFFFF3B30),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: Color(0xFFFF3B30),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PrimaryPinButton extends StatelessWidget {
  final String label;
  final bool isLoading;
  final VoidCallback onPressed;

  const _PrimaryPinButton({
    required this.label,
    required this.isLoading,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 50,
      child: ElevatedButton(
        onPressed: isLoading ? null : onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: AppTheme.primaryColor,
          disabledBackgroundColor: AppTheme.primaryColor.withValues(alpha: 0.5),
          foregroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        child: isLoading
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                ),
              )
            : Text(
                label,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
      ),
    );
  }
}
