# App Icons Folder

- `../old_icon/app_icon.png`: Full-resolution `1024x1024` Light theme app icon.
- `../old_icon/app_icon_dark.png`: Full-resolution `1024x1024` Dark theme app icon.

iOS (`ios/Runner/Assets.xcassets/AppIcon.appiconset`) is configured with Single-Size Universal Light (Any Appearance) and Dark (`luminosity: dark`) icons for automatic switching on iOS 18+.

Android (`android/app/src/main/res/`) is configured with the full-bleed, zero-inset Light theme icon (`drawable-*`, `mipmap-*`, `drawable/ic_launcher_monochrome.xml`). Do not overwrite with `flutter_launcher_icons`, as it adds a `16%` inset and does not preserve the iOS Dark appearance entry.
