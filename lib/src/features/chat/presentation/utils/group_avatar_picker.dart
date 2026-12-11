import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../../core/config/app_preferences.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../../core/utils/media_compression_service.dart';
import '../widgets/profile_image_cropper_dialog.dart';

enum GroupAvatarPickAction { camera, gallery, remove }

class GroupAvatarPickResult {
  final File? file;
  final bool removed;

  const GroupAvatarPickResult({this.file, this.removed = false});
}

class GroupAvatarPicker {
  GroupAvatarPicker._();

  static const int maxBytes = 5 * 1024 * 1024; // 5 MB
  static const Set<String> _allowedExtensions = {'jpg', 'jpeg', 'png', 'webp'};
  static const Set<String> _convertibleImageExtensions = {
    'jpg',
    'jpeg',
    'png',
    'webp',
    'heic',
    'heif',
  };

  static String _extensionOf(String path) {
    final clean = path.split('?').first.split('#').first;
    final dot = clean.lastIndexOf('.');
    if (dot < 0 || dot == clean.length - 1) return '';
    return clean.substring(dot + 1).toLowerCase();
  }

  /// Presents an adaptive action sheet to take/pick/remove a group avatar,
  /// validates image type (JPG, PNG, WEBP), crops & compresses, and enforces <= 5 MB.
  static Future<GroupAvatarPickResult?> pickGroupAvatar(
    BuildContext context, {
    bool canRemove = false,
  }) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final action = await showModalBottomSheet<GroupAvatarPickAction>(
      context: context,
      backgroundColor: isDark ? AppTheme.darkSurface : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: AppTheme.subtitleGrey.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              ListTile(
                leading: const Icon(
                  CupertinoIcons.photo_on_rectangle,
                  color: AppTheme.primaryColor,
                ),
                title: const Text('Choose from Gallery'),
                subtitle: const Text('JPG, PNG, or WEBP • Max 5 MB'),
                onTap: () =>
                    Navigator.pop(sheetCtx, GroupAvatarPickAction.gallery),
              ),
              ListTile(
                leading: const Icon(
                  CupertinoIcons.camera,
                  color: AppTheme.primaryColor,
                ),
                title: const Text('Take Photo'),
                onTap: () =>
                    Navigator.pop(sheetCtx, GroupAvatarPickAction.camera),
              ),
              if (canRemove)
                ListTile(
                  leading: const Icon(
                    CupertinoIcons.trash,
                    color: Colors.redAccent,
                  ),
                  title: const Text(
                    'Remove Group Photo',
                    style: TextStyle(color: Colors.redAccent),
                  ),
                  onTap: () =>
                      Navigator.pop(sheetCtx, GroupAvatarPickAction.remove),
                ),
            ],
          ),
        ),
      ),
    );

    if (action == null || !context.mounted) return null;
    if (action == GroupAvatarPickAction.remove) {
      return const GroupAvatarPickResult(removed: true);
    }

    final source = action == GroupAvatarPickAction.camera
        ? ImageSource.camera
        : ImageSource.gallery;

    final picker = ImagePicker();
    AppPreferences.isPickerActive = true;
    try {
      if (source == ImageSource.camera) {
        var status = await Permission.camera.status;
        if (!status.isGranted && !status.isLimited) {
          status = await Permission.camera.request();
          if (!status.isGranted && !status.isLimited) {
            AppToast.show('Camera permission is required.', isError: true);
            return null;
          }
        }
      }

      final XFile? picked = await picker.pickImage(
        source: source,
        imageQuality: source == ImageSource.camera ? null : 95,
      );
      if (picked == null || !context.mounted) return null;

      final ext = _extensionOf(picked.path);
      if (!_convertibleImageExtensions.contains(ext)) {
        AppToast.show(
          'Unsupported file. Please select a JPG, PNG, or WEBP image.',
          isError: true,
        );
        return null;
      }

      final cropped = await ProfileImageCropperDialog.cropImage(
        context,
        imageFile: File(picked.path),
      );
      if (cropped == null) return null;

      File candidate = await MediaCompressionService.instance.compressImage(
        cropped,
        isHd: false,
      );

      final finalExt = _extensionOf(candidate.path);
      if (!_allowedExtensions.contains(finalExt)) {
        AppToast.show(
          'Please select a JPG, PNG, or WEBP image.',
          isError: true,
        );
        return null;
      }

      final length = await candidate.length();
      if (length > maxBytes) {
        AppToast.show('Image too large (max 5 MB).', isError: true);
        return null;
      }

      return GroupAvatarPickResult(file: candidate);
    } catch (e) {
      AppToast.show(AppToast.userFriendlyMessage(e), isError: true);
      return null;
    } finally {
      AppPreferences.isPickerActive = false;
    }
  }
}
