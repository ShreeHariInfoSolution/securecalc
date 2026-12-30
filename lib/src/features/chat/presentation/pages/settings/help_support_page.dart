import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'package:securecalc/src/core/config/app_preferences.dart';
import 'package:securecalc/src/core/theme/app_theme.dart';
import 'package:securecalc/src/core/widgets/app_bottom_sheet.dart';
import 'package:securecalc/src/core/widgets/compact_settings_header.dart';
import 'package:securecalc/src/core/widgets/shake_panic_wrapper.dart';
import 'package:securecalc/src/features/calling/domain/services/device_identity_service.dart';
import 'package:securecalc/src/features/chat/domain/services/backup_crypto_service.dart';
import 'package:securecalc/src/features/chat/domain/services/bot_assistant_service.dart';
import 'package:securecalc/src/features/chat/domain/services/server_api_service.dart';
import 'package:securecalc/src/features/chat/domain/services/server_chat_manager.dart';
import 'package:securecalc/src/features/chat/presentation/pages/bot_chat_detail_page.dart';

class HelpSupportPage extends StatefulWidget {
  const HelpSupportPage({super.key});

  @override
  State<HelpSupportPage> createState() => _HelpSupportPageState();
}

class _HelpSupportPageState extends State<HelpSupportPage> {
  String? _deviceId;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadDeviceKey();
  }

  Future<void> _loadDeviceKey() async {
    try {
      final key = await DeviceIdentityService.instance.getDeviceId();
      if (mounted) {
        setState(() {
          _deviceId = key;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _deviceId = 'Unavailable';
          _isLoading = false;
        });
      }
    }
  }

  void _showToast(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        content: Row(
          children: [
            Icon(
              isError
                  ? Icons.error_outline_rounded
                  : Icons.check_circle_rounded,
              color: Colors.white,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        backgroundColor: isError ? Colors.redAccent : AppTheme.primaryColor,
      ),
    );
  }

  /// Warning confirmation bottom sheet
  Future<bool?> _showGlassWarningDialog({
    required BuildContext context,
    required String title,
    required String message,
    required IconData icon,
    required Color iconColor,
    required String confirmButtonText,
    Color confirmButtonColor = AppTheme.primaryColor,
    Widget? extraContent,
  }) {
    return AppBottomSheet.showConfirm(
      context,
      title: title,
      message: message,
      icon: icon,
      accentColor: confirmButtonColor,
      confirmLabel: confirmButtonText,
      tone: AppSheetTone.warning,
      showWarningBanner: true,
      extraContent: extraContent,
    );
  }

  /// Shows password creation bottom sheet when exporting backup
  Future<String?> _showSetBackupPasswordDialog(BuildContext context) async {
    return AppBottomSheet.showCustom<String>(
      context,
      isDismissible: false,
      enableDrag: false,
      builder: (_) => const _SetBackupPasswordSheet(),
    );
  }

  /// Shows password input bottom sheet when unlocking encrypted backup
  Future<String?> _showEnterBackupPasswordDialog(
    BuildContext context, {
    String? initialError,
  }) async {
    return AppBottomSheet.showCustom<String>(
      context,
      isDismissible: false,
      enableDrag: false,
      builder: (_) => _EnterBackupPasswordSheet(initialError: initialError),
    );
  }

  /// Feature 1: Export / Download Encrypted Backup Key File
  Future<void> _exportBackupFile() async {
    if (_deviceId == null || _deviceId!.isEmpty || _deviceId == 'Unavailable') {
      _showToast('Device key unavailable', isError: true);
      return;
    }

    final password = await _showSetBackupPasswordDialog(context);
    if (password == null || password.trim().isEmpty) {
      // User cancelled
      return;
    }

    AppPreferences.isPickerActive = true;
    try {
      final plainPayload = {
        'app': 'SecureCalc',
        'backup_type': 'device_identity',
        'old_device_key': _deviceId,
        'device_key': _deviceId,
        'exported_at': DateTime.now().toIso8601String(),
      };

      // Encrypt with password using PBKDF2 + AES-256 + HMAC-SHA256
      final encryptedBackupData = BackupCryptoService.encryptBackupPayload(
        payload: plainPayload,
        password: password,
      );

      final jsonString = const JsonEncoder.withIndent('  ').convert(encryptedBackupData);
      final tempDir = await getTemporaryDirectory();
      final keyShort =
          _deviceId!.length >= 8 ? _deviceId!.substring(0, 8) : _deviceId;
      final file = File('${tempDir.path}/securecalc_backup_$keyShort.json');
      await file.writeAsString(jsonString);

      await Share.shareXFiles(
        [XFile(file.path)],
        text: 'SecureCalc Password-Protected Backup File',
      );

      _showToast('Encrypted backup generated! Keep your password safe.');
    } catch (e) {
      _showToast('Failed to export backup file: $e', isError: true);
    } finally {
      AppPreferences.isPickerActive = false;
    }
  }

  /// Feature 2: Pick File to Restore Old Device Backup
  Future<void> _restoreBackupFromFile() async {
    if (_deviceId == null || _deviceId!.isEmpty || _deviceId == 'Unavailable') {
      _showToast('Current device key unavailable', isError: true);
      return;
    }

    AppPreferences.isPickerActive = true;
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.any,
      );

      if (files.isEmpty) return;

      final picked = files.first;
      var filePath = picked.path;

      if (filePath == null || filePath.isEmpty) {
        final temporaryDirectory = await getTemporaryDirectory();
        final safeName = picked.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
        filePath =
            '${temporaryDirectory.path}/${DateTime.now().millisecondsSinceEpoch}_$safeName';
        await File(filePath)
            .writeAsBytes(await picked.readAsBytes(), flush: true);
      }

      final fileContent = await File(filePath).readAsString();
      String? extractedOldKey;

      dynamic decodedJson;
      try {
        decodedJson = jsonDecode(fileContent);
      } catch (_) {
        // Not a JSON file, check if plain text key
        final trimmed = fileContent.trim();
        if (trimmed.length >= 16) {
          extractedOldKey = trimmed;
        }
      }

      if (decodedJson is Map<String, dynamic>) {
        if (BackupCryptoService.isEncryptedBackup(decodedJson)) {
          if (!mounted) return;
          // Encrypted backup file: loop until correct password or cancel
          String? errorMessage;
          while (mounted) {
            final password = await _showEnterBackupPasswordDialog(
              context,
              initialError: errorMessage,
            );
            if (password == null || !mounted) {
              // User cancelled password prompt
              return;
            }

            try {
              final decryptedPayload = BackupCryptoService.decryptBackupPayload(
                encryptedBackup: decodedJson,
                password: password,
              );
              extractedOldKey = decryptedPayload['old_device_key']?.toString() ??
                  decryptedPayload['device_key']?.toString();
              break; // Decryption succeeded!
            } on BackupCryptoException catch (err) {
              errorMessage = err.message;
            } catch (_) {
              errorMessage = 'Incorrect password. Please verify and try again.';
            }
          }
        } else {
          // Legacy unencrypted backup file backward compatibility
          extractedOldKey = decodedJson['old_device_key']?.toString() ??
              decodedJson['device_key']?.toString();
        }
      }

      if (extractedOldKey == null || extractedOldKey.trim().length < 16) {
        _showToast(
          'Invalid backup file. Could not find a valid device key (min 16 characters).',
          isError: true,
        );
        return;
      }

      await _proceedWithDeviceSwap(extractedOldKey.trim());
    } catch (e) {
      _showToast('Error reading backup file: $e', isError: true);
    } finally {
      AppPreferences.isPickerActive = false;
    }
  }

  /// Executes swap-device API after glass warning confirmation
  Future<void> _proceedWithDeviceSwap(String oldDeviceKey) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final extraInfoWidget = Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF2C2C2E) : const Color(0xFFE5E5EA),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? Colors.white10 : Colors.black12,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Old Device Key (Source):',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: AppTheme.subtitleGrey,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            oldDeviceKey,
            style: TextStyle(
              fontFamily: 'Courier',
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: isDark ? Colors.white : Colors.black87,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'New Device Key (Current Target):',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: AppTheme.subtitleGrey,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            _deviceId ?? 'Unknown',
            style: TextStyle(
              fontFamily: 'Courier',
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppTheme.primaryColor,
            ),
          ),
        ],
      ),
    );

    final confirmed = await _showGlassWarningDialog(
      context: context,
      title: 'Overwrite Local Data Warning',
      message:
          'Restoring backup data from your old device will overwrite and erase current data on this device!\n\nIf you want old backup, proceed below. New data on this device will be gone.',
      icon: Icons.swap_horiz_rounded,
      iconColor: Colors.deepOrangeAccent,
      confirmButtonText: 'Confirm & Restore Data',
      confirmButtonColor: Colors.deepOrangeAccent,
      extraContent: extraInfoWidget,
    );

    if (confirmed != true) return;

    setState(() {
      _isLoading = true;
    });

    try {
      await ServerApiService.instance.swapDevice(
        oldDeviceKey: oldDeviceKey,
        newDeviceKey: _deviceId!,
      );

      await ServerChatManager.instance.init();
      _showToast('Device backup data successfully restored!');
    } catch (e) {
      String cleanMessage = e.toString().replaceAll('Exception: ', '');
      _showToast(cleanMessage, isError: true);
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _openBotChat() async {
    final botConv = await BotAssistantService.instance.ensureBotConversationExists();
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => BotChatDetailPage(conversation: botConv),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return ShakePanicWrapper(
      child: Scaffold(
        backgroundColor: isDark
            ? AppTheme.darkBackground
            : AppTheme.lightBackground,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              const CompactSettingsHeader(title: 'Help & Support & Backup'),
              Expanded(
                child: ListView(
                  physics: const BouncingScrollPhysics(
                    parent: AlwaysScrollableScrollPhysics(),
                  ),
                  padding: const EdgeInsets.fromLTRB(16.0, 12.0, 16.0, 100.0),
                  children: [
                    // AI Support Section
                    _buildSectionHeader('CALNOX AI ASSISTANT & SUPPORT'),
                    _buildGroupedCard(
                      isDark: isDark,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: AppTheme.primaryColor.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: const Icon(
                                  Icons.smart_toy_rounded,
                                  color: AppTheme.primaryColor,
                                  size: 22,
                                ),
                              ),
                              const SizedBox(width: 12),
                              const Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Ask Calnox AI Assistant',
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    SizedBox(height: 2),
                                    Text(
                                      'Get instant answers & learn about security features',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: AppTheme.subtitleGrey,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          SizedBox(
                            width: double.infinity,
                            height: 46,
                            child: ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.primaryColor,
                                foregroundColor: Colors.white,
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              onPressed: _openBotChat,
                              icon: const Icon(
                                Icons.chat_outlined,
                                size: 20,
                              ),
                              label: const Text(
                                'Ask Question',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),

                    // Backup & Restore Section
                    _buildSectionHeader('BACKUP & RESTORE DATA'),
                    _buildGroupedCard(
                      isDark: isDark,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: Colors.amber.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: const Icon(
                                  Icons.cloud_sync_rounded,
                                  color: Colors.amber,
                                  size: 22,
                                ),
                              ),
                              const SizedBox(width: 12),
                              const Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Device Backup & Swap',
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    SizedBox(height: 2),
                                    Text(
                                      'Export key file or restore data from old device',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: AppTheme.subtitleGrey,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),

                          // Download / Export Backup File Button
                          SizedBox(
                            width: double.infinity,
                            height: 46,
                            child: ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: isDark
                                    ? const Color(0xFF2C2C2E)
                                    : const Color(0xFFF2F2F7),
                                foregroundColor:
                                    isDark ? Colors.white : Colors.black87,
                                elevation: 0,
                                side: BorderSide(
                                  color: isDark
                                      ? Colors.white12
                                      : Colors.black12,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              onPressed: _deviceId != null && !_isLoading
                                  ? _exportBackupFile
                                  : null,
                              icon: const Icon(
                                Icons.file_download_outlined,
                                size: 20,
                                color: AppTheme.primaryColor,
                              ),
                              label: const Text(
                                'Download Backup Key File',
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                          ),

                          const SizedBox(height: 12),

                          // Restore Backup File Button
                          SizedBox(
                            width: double.infinity,
                            height: 46,
                            child: ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.primaryColor,
                                foregroundColor: Colors.white,
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              onPressed: _deviceId != null && !_isLoading
                                  ? _restoreBackupFromFile
                                  : null,
                              icon: const Icon(
                                Icons.file_upload_outlined,
                                size: 20,
                              ),
                              label: const Text(
                                'Restore Data from Backup File',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 24),

                    // Backup & Restore Guide Section
                    _buildSectionHeader('HOW BACKUP & RESTORE WORKS'),
                    _buildGroupedCard(
                      isDark: isDark,
                      child: Column(
                        children: [
                          _buildBackupGuideItem(
                            isDark: isDark,
                            step: 'STEP 1',
                            title: 'Export & Encrypt Backup',
                            description:
                                'On your old device, tap "Download Backup Key File" and set a password to encrypt and save your backup file.',
                            icon: Icons.file_download_outlined,
                          ),
                          Divider(
                            height: 24,
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.08)
                                : Colors.black.withValues(alpha: 0.06),
                          ),
                          _buildBackupGuideItem(
                            isDark: isDark,
                            step: 'STEP 2',
                            title: 'Keep Password Safe',
                            description:
                                'Remember your password! The backup file is AES-256 encrypted and cannot be opened or restored without your password.',
                            icon: Icons.security_rounded,
                          ),
                          Divider(
                            height: 24,
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.08)
                                : Colors.black.withValues(alpha: 0.06),
                          ),
                          _buildBackupGuideItem(
                            isDark: isDark,
                            step: 'STEP 3',
                            title: 'Unlock on New Device',
                            description:
                                'On your new device, tap "Restore Data from Backup File", select your backup file, and enter your password to restore your account.',
                            icon: Icons.restore_page_rounded,
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 24),
                    _buildSectionHeader('FREQUENTLY ASKED QUESTIONS'),
                    _buildGroupedCard(
                      isDark: isDark,
                      child: Column(
                        children: [
                          _buildFaqItem(
                            isDark: isDark,
                            icon: Icons.lock_outline_rounded,
                            question: 'How do I unlock my secret vault?',
                            answer:
                                'Type your secret passcode into the calculator and tap the "=" button. The calculator disguise will immediately unlock your private vault.',
                          ),
                          Divider(
                            height: 24,
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.08)
                                : Colors.black.withValues(alpha: 0.06),
                          ),
                          _buildFaqItem(
                            isDark: isDark,
                            icon: Icons.shield_outlined,
                            question: 'What does the fake PIN do?',
                            answer:
                                'Enter your fake PIN in the calculator and tap = to open an empty chat list. Your real chats stay hidden. You can change the fake PIN in Personal Settings.',
                          ),
                          Divider(
                            height: 24,
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.08)
                                : Colors.black.withValues(alpha: 0.06),
                          ),
                          _buildFaqItem(
                            isDark: isDark,
                            icon: Icons.vibration_rounded,
                            question: 'How do Panic Gestures work?',
                            answer:
                                'Shaking your phone or putting it screen down triggers Emergency Panic Mode, immediately closing your vault and returning to the calculator disguise.',
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 32),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBackupGuideItem({
    required bool isDark,
    required String step,
    required String title,
    required String description,
    required IconData icon,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: AppTheme.primaryColor.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            icon,
            size: 18,
            color: AppTheme.primaryColor,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppTheme.primaryColor,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      step,
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white : Colors.black,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                description,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppTheme.subtitleGrey,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildFaqItem({
    required bool isDark,
    required IconData icon,
    required String question,
    required String answer,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: AppTheme.primaryColor),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                question,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white : Colors.black,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                answer,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppTheme.subtitleGrey,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 12.0, bottom: 6.0),
      child: Text(
        title,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: AppTheme.subtitleGrey,
          letterSpacing: 0.5,
        ),
      ),
    );
  }

  Widget _buildGroupedCard({required bool isDark, required Widget child}) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.03),
            blurRadius: 6,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: Material(
        color: isDark ? const Color(0xFF1C1C1E) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: Padding(padding: const EdgeInsets.all(16.0), child: child),
      ),
    );
  }
}

class _SetBackupPasswordSheet extends StatefulWidget {
  const _SetBackupPasswordSheet();

  @override
  State<_SetBackupPasswordSheet> createState() =>
      _SetBackupPasswordSheetState();
}

class _SetBackupPasswordSheetState extends State<_SetBackupPasswordSheet> {
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();
  bool _obscurePassword = true;
  bool _obscureConfirm = true;
  String? _errorText;

  @override
  void dispose() {
    _passwordController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  void _submit() {
    final p1 = _passwordController.text.trim();
    final p2 = _confirmController.text.trim();
    if (p1.isEmpty) {
      setState(() => _errorText = 'Please enter a password');
      return;
    }
    if (p1.length < 4) {
      setState(() => _errorText = 'Password must be at least 4 characters');
      return;
    }
    if (p1 != p2) {
      setState(() => _errorText = 'Passwords do not match');
      return;
    }
    Navigator.of(context).pop(p1);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const AppSheetIconBadge(
          icon: CupertinoIcons.lock_fill,
          color: AppTheme.primaryColor,
        ),
        const SizedBox(height: 14),
        Text(
          'Protect Backup File',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
            color: AppTheme.primaryText(isDark),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Set a password to encrypt this backup file. You will need this exact password to unlock and restore your account on your new device.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            height: 1.4,
            color: isDark ? Colors.white70 : Colors.black54,
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _passwordController,
          obscureText: _obscurePassword,
          autofocus: true,
          textInputAction: TextInputAction.next,
          onChanged: (_) {
            if (_errorText != null) setState(() => _errorText = null);
          },
          style: TextStyle(
            color: AppTheme.primaryText(isDark),
            fontSize: 14.5,
          ),
          decoration: InputDecoration(
            labelText: 'Backup Password',
            hintText: 'Enter password (min 4 chars)',
            prefixIcon: const Icon(Icons.password_rounded, size: 20),
            suffixIcon: IconButton(
              icon: Icon(
                _obscurePassword
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                size: 20,
              ),
              onPressed: () =>
                  setState(() => _obscurePassword = !_obscurePassword),
            ),
            filled: true,
            fillColor: isDark ? const Color(0xFF2C2C2E) : const Color(0xFFF2F2F7),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _confirmController,
          obscureText: _obscureConfirm,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
          onChanged: (_) {
            if (_errorText != null) setState(() => _errorText = null);
          },
          style: TextStyle(
            color: AppTheme.primaryText(isDark),
            fontSize: 14.5,
          ),
          decoration: InputDecoration(
            labelText: 'Confirm Password',
            hintText: 'Re-enter password',
            prefixIcon: const Icon(Icons.check_circle_outline_rounded, size: 20),
            suffixIcon: IconButton(
              icon: Icon(
                _obscureConfirm
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                size: 20,
              ),
              onPressed: () =>
                  setState(() => _obscureConfirm = !_obscureConfirm),
            ),
            filled: true,
            fillColor: isDark ? const Color(0xFF2C2C2E) : const Color(0xFFF2F2F7),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        if (_errorText != null) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              _errorText!,
              style: TextStyle(
                color: AppBottomSheet.toneColor(AppSheetTone.destructive, isDark),
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: AppSheetSecondaryButton(
                label: 'Cancel',
                onPressed: () => Navigator.of(context).pop(null),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: AppSheetPrimaryButton(
                label: 'Encrypt & Save',
                color: AppTheme.primaryColor,
                onPressed: _submit,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _EnterBackupPasswordSheet extends StatefulWidget {
  final String? initialError;

  const _EnterBackupPasswordSheet({this.initialError});

  @override
  State<_EnterBackupPasswordSheet> createState() =>
      _EnterBackupPasswordSheetState();
}

class _EnterBackupPasswordSheetState extends State<_EnterBackupPasswordSheet> {
  final _passwordController = TextEditingController();
  bool _obscurePassword = true;
  late String? _errorText = widget.initialError;

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }

  void _submit() {
    final p = _passwordController.text.trim();
    if (p.isEmpty) {
      setState(() => _errorText = 'Please enter password');
      return;
    }
    Navigator.of(context).pop(p);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final warningColor = AppBottomSheet.toneColor(AppSheetTone.warning, isDark);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppSheetIconBadge(
          icon: CupertinoIcons.lock_open_fill,
          color: warningColor,
        ),
        const SizedBox(height: 14),
        Text(
          'Encrypted Backup',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
            color: AppTheme.primaryText(isDark),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'This backup file is protected with a password. Enter the password you used when creating it.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            height: 1.4,
            color: isDark ? Colors.white70 : Colors.black54,
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _passwordController,
          obscureText: _obscurePassword,
          autofocus: true,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
          onChanged: (_) {
            if (_errorText != null) setState(() => _errorText = null);
          },
          style: TextStyle(
            color: AppTheme.primaryText(isDark),
            fontSize: 14.5,
          ),
          decoration: InputDecoration(
            labelText: 'Backup Password',
            hintText: 'Enter password to unlock',
            prefixIcon: const Icon(Icons.key_rounded, size: 20),
            suffixIcon: IconButton(
              icon: Icon(
                _obscurePassword
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                size: 20,
              ),
              onPressed: () =>
                  setState(() => _obscurePassword = !_obscurePassword),
            ),
            filled: true,
            fillColor: isDark ? const Color(0xFF2C2C2E) : const Color(0xFFF2F2F7),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        if (_errorText != null) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              _errorText!,
              style: TextStyle(
                color: AppBottomSheet.toneColor(AppSheetTone.destructive, isDark),
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: AppSheetSecondaryButton(
                label: 'Cancel',
                onPressed: () => Navigator.of(context).pop(null),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: AppSheetPrimaryButton(
                label: 'Unlock & Restore',
                color: warningColor,
                onPressed: _submit,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
