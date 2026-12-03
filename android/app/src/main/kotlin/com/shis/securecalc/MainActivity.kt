package com.shis.securecalc

import android.content.Context
import android.media.MediaDrm
import android.os.Build
import android.provider.Settings
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.shis.securecalc/security"
    private var isSecureEnabled = true

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "setSecureFlag" -> {
                    val enable = call.argument<Boolean>("enable") ?: true
                    isSecureEnabled = enable
                    applySecureFlag(enable)
                    result.success(true)
                }
                "setKeepScreenOn" -> {
                    val enable = call.argument<Boolean>("enable") ?: true
                    runOnUiThread {
                        try {
                            if (enable) {
                                window?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            } else {
                                window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            }
                        } catch (_: Exception) {}
                    }
                    result.success(true)
                }
                "clearAllNotifications" -> {
                    try {
                        val notificationManager = getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager
                        notificationManager.cancelAll()
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("CLEAR_NOTIFICATIONS_ERROR", e.toString(), null)
                    }
                }
                "updateNativeSession" -> {
                    try {
                        val authToken = call.argument<String>("authToken")
                        val currentUserId = call.argument<String>("currentUserId")
                        val baseUrl = call.argument<String>("baseUrl")
                        val prefs = getSharedPreferences("securecalc_push_native", Context.MODE_PRIVATE)
                        prefs.edit().apply {
                            if (authToken.isNullOrEmpty()) {
                                remove("auth_token")
                            } else {
                                putString("auth_token", authToken)
                            }
                            if (currentUserId.isNullOrEmpty()) {
                                remove("current_user_id")
                            } else {
                                putString("current_user_id", currentUserId)
                            }
                            if (!baseUrl.isNullOrEmpty()) {
                                putString("base_url", baseUrl)
                            }
                        }.apply()
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("NATIVE_SESSION_ERROR", e.toString(), null)
                    }
                }
                "getSystemDeviceId" -> {
                    try {
                        val prefs = getSharedPreferences("securecalc_device_identity", Context.MODE_PRIVATE)
                        val storedId = prefs.getString("persistent_device_id", null)
                        if (!storedId.isNullOrEmpty()) {
                            result.success(storedId)
                            return@setMethodCallHandler
                        }

                        val hardwareUniqueId = getHardwareUniqueId()
                        val manufacturer = Build.MANUFACTURER.lowercase().replace(" ", "")
                        val model = Build.MODEL.lowercase().replace(" ", "")
                        val hardwareId = if (hardwareUniqueId.isNotEmpty()) {
                            "${manufacturer}${model}_${hardwareUniqueId}"
                        } else {
                            "${manufacturer}${model}"
                        }

                        if (hardwareId.isNotEmpty()) {
                            prefs.edit().putString("persistent_device_id", hardwareId).apply()
                        }

                        result.success(hardwareId)
                    } catch (e: Exception) {
                        result.error("DEVICE_ID_ERROR", e.toString(), null)
                    }
                }
                else -> {
                    result.notImplemented()
                }
            }
        }
    }

    private fun getHardwareUniqueId(): String {
        // 1. Try MediaDrm Widevine Hardware ID (survives app uninstalls & reinstalls)
        try {
            val widevineUuid = UUID(-0x121074568629b532L, -0x5c37d823277d3f02L)
            val mediaDrm = MediaDrm(widevineUuid)
            val widevineId = mediaDrm.getPropertyByteArray(MediaDrm.PROPERTY_DEVICE_UNIQUE_ID)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                mediaDrm.close()
            } else {
                @Suppress("DEPRECATION")
                mediaDrm.release()
            }
            if (widevineId != null && widevineId.isNotEmpty()) {
                val sb = StringBuilder()
                for (b in widevineId) {
                    sb.append(String.format("%02x", b))
                }
                val drmId = sb.toString()
                if (drmId.isNotEmpty()) {
                    return if (drmId.length > 16) drmId.substring(drmId.length - 16) else drmId
                }
            }
        } catch (_: Exception) {
        }

        // 2. Fallback to Settings.Secure.ANDROID_ID
        return Settings.Secure.getString(contentResolver, Settings.Secure.ANDROID_ID) ?: ""
    }

    private var screenshotObserver: android.database.ContentObserver? = null

    override fun onStart() {
        super.onStart()
        setupScreenshotObserver()
    }

    private fun setupScreenshotObserver() {
        if (screenshotObserver != null) return
        val handler = android.os.Handler(android.os.Looper.getMainLooper())
        screenshotObserver = object : android.database.ContentObserver(handler) {
            override fun onChange(selfChange: Boolean, uri: android.net.Uri?) {
                super.onChange(selfChange, uri)
                if (uri != null && uri.toString().contains(android.provider.MediaStore.Images.Media.EXTERNAL_CONTENT_URI.toString())) {
                    notifyScreenshotTaken()
                }
            }
        }
        try {
            contentResolver.registerContentObserver(
                android.provider.MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                true,
                screenshotObserver!!
            )
        } catch (_: Exception) {}
    }

    private fun notifyScreenshotTaken() {
        try {
            flutterEngine?.dartExecutor?.binaryMessenger?.let { messenger ->
                val channel = MethodChannel(messenger, CHANNEL)
                channel.invokeMethod("onScreenshot", null)
            }
        } catch (_: Exception) {}
    }

    override fun onResume() {
        super.onResume()
        applySecureFlag(isSecureEnabled)
    }

    private fun applySecureFlag(enable: Boolean) {
        try {
            if (enable) {
                window?.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
            } else {
                window?.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
            }
        } catch (_: Exception) {
        }
    }
}
