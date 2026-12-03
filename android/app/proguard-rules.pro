# Flutter Engine & Framework
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }
-keep class io.flutter.plugins.** { *; }

# Pigeon Generated APIs & Message Handlers
-keep class dev.flutter.pigeon.** { *; }
-keep class * implements io.flutter.plugin.common.BasicMessageChannel$MessageHandler { *; }
-keep class * implements io.flutter.plugin.common.BinaryMessenger$BinaryMessageHandler { *; }
-keepclassmembers class * {
    static void setUp(io.flutter.plugin.common.BinaryMessenger, *);
}

# SharedPreferences
-keep class io.flutter.plugins.sharedpreferences.** { *; }
-keep class dev.flutter.pigeon.shared_preferences_android.** { *; }

# Path Provider
-keep class io.flutter.plugins.pathprovider.** { *; }

# Firebase Core & Messaging
-keep class io.flutter.plugins.firebase.** { *; }
-keep class com.google.firebase.** { *; }
-dontwarn com.google.firebase.**

# App native classes and Method Channels
-keep class com.shis.securecalc.** { *; }

# FFmpeg Kit
-keep class com.arthenica.ffmpegkit.** { *; }
-dontwarn com.arthenica.ffmpegkit.**

# WebRTC & CallKit
-keep class com.cloudwebrtc.webrtc.** { *; }
-keep class com.hiennv.flutter_callkit_incoming.** { *; }
