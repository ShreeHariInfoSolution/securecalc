import 'package:flutter/cupertino.dart';

/// One line on the poster. Title only, no subtitle.
class InvitePosterFeature {
  final IconData icon;
  final String title;

  const InvitePosterFeature({required this.icon, required this.title});
}

class InviteCardTheme {
  final String name;
  final List<Color> gradient;
  final Color accentColor;

  const InviteCardTheme({
    required this.name,
    required this.gradient,
    required this.accentColor,
  });
}

class AppInviteConfig {
  AppInviteConfig._();

  static const String appName = 'SecureCalc';
  static const String appTagline =
      'a calculator that hides your private chats & files';

  static const String androidPlayStoreUrl =
      'https://play.google.com/store/apps/details?id=com.shis.securecalc';

  // TODO: move both links to remote config so you can change them
  // without shipping an app update (TestFlight links can expire).
  static const String iosTestFlightUrl =
      'https://testflight.apple.com/join/jQ7MJ6fh';

  /// One fixed look. No theme picker.
  static const InviteCardTheme defaultTheme = InviteCardTheme(
    name: 'Ocean',
    gradient: [Color(0xFF007AFF), Color(0xFF0A3D91)],
    accentColor: Color(0xFF38BDF8),
  );

  static const List<InvitePosterFeature> posterFeatures = [
    InvitePosterFeature(
      icon: CupertinoIcons.number_square_fill,
      title: 'Looks like a normal calculator',
    ),
    InvitePosterFeature(
      icon: CupertinoIcons.lock_shield_fill,
      title: 'Encrypted chats & calls',
    ),
    InvitePosterFeature(
      icon: CupertinoIcons.folder_fill,
      title: 'Private photo & file vault',
    ),
  ];

  static String get shareSubject => 'Try $appName on iOS & Android';

  static String buildShareMessage() {
    return '''Try *$appName* 🔒
$appTagline.

• Encrypted chats & calls
• Secret PIN vault
• Looks like a normal calculator

Android (Google Play):
$androidPlayStoreUrl

iOS (TestFlight Beta):
$iosTestFlightUrl''';
  }
}
