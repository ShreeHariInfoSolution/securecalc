package com.shis.securecalc

import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.media.MediaDrm
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import android.view.WindowManager
import androidx.core.app.NotificationManagerCompat
import com.cloudwebrtc.webrtc.audio.AudioSwitchManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.nio.charset.StandardCharsets
import java.security.KeyStore
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.shis.securecalc/security"
    private val AUDIO_CHANNEL = "com.shis.securecalc/audio"
    private val KEYSTORE_ALIAS = "securecalc_aes_master_key"
    private val SECURE_PREFS_NAME = "securecalc_keystore_prefs"
    private var isSecureEnabled = true

    private var securityMethodChannel: MethodChannel? = null
    private var pendingAcceptedCall: Map<String, Any?>? = null
    private var audioMethodChannel: MethodChannel? = null
    private var isAndroidCallActive = false
    private var isAndroidCallOnHold = false
    private var isAndroidVideoCall = false
    private var audioModeListener: Any? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        extractAcceptedCallFromIntent(intent)?.let { pendingAcceptedCall = it }
        syncNativeTokenIfMissing()
        SecureCallConnectionService.ensurePhoneAccountRegistered(this)
        val securityCh = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        securityMethodChannel = securityCh
        securityCh.setMethodCallHandler { call, result ->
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
                "secureStorageGet" -> {
                    val key = call.argument<String>("key")
                    if (key.isNullOrEmpty()) {
                        result.success(null)
                        return@setMethodCallHandler
                    }
                    try {
                        result.success(readSecureString(key))
                    } catch (e: Exception) {
                        result.error("SECURE_STORAGE_READ_ERROR", e.toString(), null)
                    }
                }
                "secureStorageSet" -> {
                    val key = call.argument<String>("key")
                    val value = call.argument<String>("value")
                    if (key.isNullOrEmpty() || value == null) {
                        result.error("INVALID_ARGS", "Key and value are required", null)
                        return@setMethodCallHandler
                    }
                    try {
                        writeSecureString(key, value)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("SECURE_STORAGE_WRITE_ERROR", e.toString(), null)
                    }
                }
                "secureStorageRemove" -> {
                    val key = call.argument<String>("key")
                    if (!key.isNullOrEmpty()) {
                        getSharedPreferences(SECURE_PREFS_NAME, Context.MODE_PRIVATE)
                            .edit()
                            .remove(key)
                            .apply()
                    }
                    result.success(true)
                }
                "secureStorageClearKeys" -> {
                    val keys = call.argument<List<String>>("keys") ?: emptyList()
                    val editor = getSharedPreferences(SECURE_PREFS_NAME, Context.MODE_PRIVATE).edit()
                    for (k in keys) {
                        editor.remove(k)
                    }
                    editor.apply()
                    result.success(true)
                }
                "getSystemDeviceId" -> {
                    try {
                        // 1. Prefer Keystore-encrypted device_key if already stored
                        val secureStoredId = try { readSecureString("device_key") } catch (_: Exception) { null }
                        if (!secureStoredId.isNullOrEmpty() && secureStoredId.length >= 16) {
                            result.success(secureStoredId)
                            return@setMethodCallHandler
                        }

                        // 2. Migrate legacy stored persistent_device_id if >= 16 chars
                        val legacyPrefs = getSharedPreferences("securecalc_device_identity", Context.MODE_PRIVATE)
                        val legacyStoredId = legacyPrefs.getString("persistent_device_id", null)
                        if (!legacyStoredId.isNullOrEmpty() && legacyStoredId.length >= 16) {
                            try { writeSecureString("device_key", legacyStoredId) } catch (_: Exception) {}
                            result.success(legacyStoredId)
                            return@setMethodCallHandler
                        }

                        // 3. Hardware Widevine ID (survives uninstall/reinstall)
                        val hardwareUniqueId = getHardwareUniqueId()
                        val manufacturer = Build.MANUFACTURER.lowercase().replace(" ", "")
                        val model = Build.MODEL.lowercase().replace(" ", "")
                        var candidate = if (hardwareUniqueId.isNotEmpty()) {
                            "${manufacturer}${model}_${hardwareUniqueId}"
                        } else {
                            ""
                        }

                        // 4. Backend requires at least 16 characters; fallback to permanent random UUID
                        if (candidate.length < 16) {
                            candidate = "device_${UUID.randomUUID().toString().replace("-", "")}"
                        }

                        legacyPrefs.edit().putString("persistent_device_id", candidate).apply()
                        try { writeSecureString("device_key", candidate) } catch (_: Exception) {}
                        result.success(candidate)
                    } catch (e: Exception) {
                        result.error("DEVICE_ID_ERROR", e.toString(), null)
                    }
                }
                "consumePendingAcceptedCall" -> {
                    val pending = pendingAcceptedCall
                    pendingAcceptedCall = null
                    result.success(pending)
                }
                "getNotificationStatus" -> {
                    result.success(buildNotificationStatusMap())
                }
                "openNotificationSettings" -> {
                    val channelId = call.argument<String>("channelId")
                    openNotificationSettingsScreen(channelId)
                    result.success(true)
                }
                "openFullScreenIntentSettings" -> {
                    openFullScreenIntentSettingsScreen()
                    result.success(true)
                }
                "openOverlaySettings" -> {
                    openOverlaySettingsScreen()
                    result.success(true)
                }
                "dismissNativeIncomingCall" -> {
                    val rawCallId = call.argument<Any>("callId")?.toString()?.toIntOrNull()
                    IncomingCallActivity.dismissIfActive(this, rawCallId)
                    SecureCallConnectionService.endConnection(rawCallId)
                    result.success(true)
                }
                else -> {
                    result.notImplemented()
                }
            }
        }

        setupAndroidAudioChannel(flutterEngine)
    }

    private fun syncNativeTokenIfMissing() {
        try {
            val prefs = getSharedPreferences("securecalc_push_native", Context.MODE_PRIVATE)
            if (prefs.getString("auth_token", null).isNullOrEmpty()) {
                val stored = try { readSecureString("token") } catch (_: Exception) { null }
                if (!stored.isNullOrEmpty()) {
                    prefs.edit().putString("auth_token", stored).apply()
                }
            }
        } catch (_: Exception) {}
    }

    private fun buildNotificationStatusMap(): Map<String, Any> {
        val notificationsEnabled = try {
            NotificationManagerCompat.from(this).areNotificationsEnabled()
        } catch (_: Exception) {
            true
        }
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        var callChannelEnabled = notificationsEnabled
        var callChannelImportance = -1
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && nm != null) {
            val callChannel = nm.getNotificationChannel("incoming_calls")
                ?: nm.getNotificationChannel("callkit_incoming_channel_id")
            if (callChannel != null) {
                callChannelImportance = callChannel.importance
                callChannelEnabled = notificationsEnabled &&
                    callChannel.importance != NotificationManager.IMPORTANCE_NONE
            }
        }
        val canUseFullScreenIntent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE && nm != null) {
            try {
                nm.canUseFullScreenIntent()
            } catch (_: Exception) {
                true
            }
        } else {
            true
        }
        val canDrawOverlays = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            try {
                Settings.canDrawOverlays(this)
            } catch (_: Exception) {
                false
            }
        } else {
            true
        }
        return mapOf(
            "notificationsEnabled" to notificationsEnabled,
            "callChannelEnabled" to callChannelEnabled,
            "callChannelImportance" to callChannelImportance,
            "canUseFullScreenIntent" to canUseFullScreenIntent,
            "canDrawOverlays" to canDrawOverlays,
            "sdkInt" to Build.VERSION.SDK_INT
        )
    }

    private fun openNotificationSettingsScreen(channelId: String?) {
        try {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            val intent = if (!channelId.isNullOrEmpty() &&
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                nm?.getNotificationChannel(channelId) != null
            ) {
                Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS).apply {
                    putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                    putExtra(Settings.EXTRA_CHANNEL_ID, channelId)
                }
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                    putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                }
            } else {
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                    data = Uri.parse("package:$packageName")
                }
            }
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(intent)
        } catch (_: Exception) {
            try {
                val fallback = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                    data = Uri.parse("package:$packageName")
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(fallback)
            } catch (_: Exception) {}
        }
    }

    private fun openFullScreenIntentSettingsScreen() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            try {
                val intent = Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT).apply {
                    data = Uri.parse("package:$packageName")
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(intent)
                return
            } catch (_: Exception) {}
        }
        openNotificationSettingsScreen(null)
    }

    private fun openOverlaySettingsScreen() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            try {
                val intent = Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION).apply {
                    data = Uri.parse("package:$packageName")
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(intent)
                return
            } catch (_: Exception) {}
        }
        openNotificationSettingsScreen(null)
    }

    override fun onNewIntent(intent: android.content.Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val accepted = extractAcceptedCallFromIntent(intent) ?: return
        pendingAcceptedCall = accepted
        runOnUiThread {
            try {
                securityMethodChannel?.invokeMethod("onNativeCallAccepted", accepted, object : MethodChannel.Result {
                    override fun success(res: Any?) {
                        if (res == true) {
                            pendingAcceptedCall = null
                        }
                    }
                    override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {}
                    override fun notImplemented() {}
                })
            } catch (_: Exception) {}
        }
    }

    private fun extractAcceptedCallFromIntent(intent: android.content.Intent?): Map<String, Any?>? {
        val action = intent?.action ?: return null
        if (!action.endsWith("ACTION_CALL_ACCEPT")) return null
        val bundle = intent.getBundleExtra("EXTRA_CALLKIT_CALL_DATA") ?: return null
        val map = HashMap<String, Any?>()
        try {
            @Suppress("DEPRECATION")
            val extraRaw = bundle.getSerializable("EXTRA_CALLKIT_EXTRA")
            if (extraRaw is Map<*, *>) {
                for ((k, v) in extraRaw) {
                    if (k != null) {
                        map[k.toString()] = v
                    }
                }
            }
        } catch (_: Exception) {}

        val id = bundle.getString("EXTRA_CALLKIT_ID")
        val nameCaller = bundle.getString("EXTRA_CALLKIT_NAME_CALLER")
        val avatar = bundle.getString("EXTRA_CALLKIT_AVATAR")
        val type = bundle.getInt("EXTRA_CALLKIT_TYPE", 0)

        if (!id.isNullOrEmpty() && !map.containsKey("id")) map["id"] = id
        if (!nameCaller.isNullOrEmpty() && !map.containsKey("caller_name")) map["caller_name"] = nameCaller
        if (!avatar.isNullOrEmpty() && (map["avatar"] == null || map["avatar"].toString().isEmpty())) map["avatar"] = avatar
        if (!map.containsKey("call_type")) map["call_type"] = if (type == 1) "video" else "voice"
        if (!map.containsKey("type")) map["type"] = type

        return if (map.containsKey("call_id") || map.containsKey("callId") || map.containsKey("id")) map else null
    }

    private fun setupAndroidAudioChannel(flutterEngine: FlutterEngine) {
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AUDIO_CHANNEL)
        audioMethodChannel = ch

        try {
            AudioSwitchManager.instance?.audioFocusChangeListener = AudioManager.OnAudioFocusChangeListener { focusChange ->
                if (!isAndroidCallActive) return@OnAudioFocusChangeListener
                if (focusChange == AudioManager.AUDIOFOCUS_LOSS ||
                    focusChange == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT
                ) {
                    enterAndroidHold()
                }
            }
        } catch (_: Exception) {}

        registerAudioModeListener()

        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "configureCall" -> {
                    isAndroidVideoCall = call.argument<String>("callType") == "video"
                    isAndroidCallActive = true
                    isAndroidCallOnHold = false
                    try {
                        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                        am.mode = AudioManager.MODE_IN_COMMUNICATION
                        AudioSwitchManager.instance?.start()
                    } catch (_: Exception) {}
                    result.success(mapOf("success" to true, "isOnHold" to false))
                }
                "setCallType" -> {
                    isAndroidVideoCall = call.argument<Boolean>("isVideo")
                        ?: (call.argument<String>("callType") == "video")
                    result.success(mapOf("success" to true))
                }
                "setHold" -> {
                    val onHold = call.argument<Boolean>("isOnHold") ?: false
                    if (onHold) {
                        isAndroidCallOnHold = true
                        try { AudioSwitchManager.instance?.stop() } catch (_: Exception) {}
                    } else {
                        unholdAndroidCall()
                    }
                    result.success(mapOf("success" to true, "isOnHold" to isAndroidCallOnHold))
                }
                "unholdCall" -> {
                    unholdAndroidCall()
                    result.success(mapOf("success" to true, "isOnHold" to false))
                }
                "reapplyRoute" -> {
                    if (isAndroidCallActive && !isAndroidCallOnHold) {
                        try {
                            val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                            am.mode = AudioManager.MODE_IN_COMMUNICATION
                            AudioSwitchManager.instance?.start()
                            if (isAndroidVideoCall) {
                                AudioSwitchManager.instance?.enableSpeakerButPreferBluetooth()
                            }
                        } catch (_: Exception) {}
                    }
                    result.success(mapOf("success" to true, "isOnHold" to isAndroidCallOnHold))
                }
                "getAudioRouteInfo" -> {
                    result.success(mapOf("success" to true, "isOnHold" to isAndroidCallOnHold))
                }
                "endCall" -> {
                    isAndroidCallActive = false
                    isAndroidCallOnHold = false
                    isAndroidVideoCall = false
                    try {
                        AudioSwitchManager.instance?.stop()
                        AudioSwitchManager.instance?.clearCommunicationDevice()
                    } catch (_: Exception) {}
                    result.success(mapOf("success" to true, "isOnHold" to false))
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun registerAudioModeListener() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
        if (audioModeListener != null) return
        try {
            val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            val listener = AudioManager.OnModeChangedListener { mode ->
                if (!isAndroidCallActive || isAndroidCallOnHold) return@OnModeChangedListener
                if (mode == AudioManager.MODE_IN_CALL) {
                    enterAndroidHold()
                }
            }
            am.addOnModeChangedListener(mainExecutor, listener)
            audioModeListener = listener
        } catch (_: Exception) {}
    }

    private fun enterAndroidHold() {
        runOnUiThread {
            if (!isAndroidCallActive || isAndroidCallOnHold) return@runOnUiThread
            isAndroidCallOnHold = true
            try {
                AudioSwitchManager.instance?.stop()
            } catch (_: Exception) {}
            try {
                audioMethodChannel?.invokeMethod("onCallHoldChanged", mapOf("isOnHold" to true))
            } catch (_: Exception) {}
        }
    }

    private fun unholdAndroidCall() {
        runOnUiThread {
            isAndroidCallOnHold = false
            try {
                val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                am.mode = AudioManager.MODE_IN_COMMUNICATION
            } catch (_: Exception) {}
            try {
                AudioSwitchManager.instance?.start()
            } catch (_: Exception) {}
        }
    }

    override fun onDestroy() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (audioModeListener as? AudioManager.OnModeChangedListener)?.let { listener ->
                try {
                    val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                    am.removeOnModeChangedListener(listener)
                } catch (_: Exception) {}
            }
        }
        audioModeListener = null
        super.onDestroy()
    }

    private fun getOrCreateKeyStoreKey(): SecretKey {
        val keyStore = KeyStore.getInstance("AndroidKeyStore")
        keyStore.load(null)
        val existing = keyStore.getKey(KEYSTORE_ALIAS, null) as? SecretKey
        if (existing != null) return existing

        val keyGenerator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        val spec = KeyGenParameterSpec.Builder(
            KEYSTORE_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        keyGenerator.init(spec)
        return keyGenerator.generateKey()
    }

    private fun writeSecureString(key: String, value: String) {
        try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKeyStoreKey())
            val iv = cipher.iv
            val encrypted = cipher.doFinal(value.toByteArray(StandardCharsets.UTF_8))
            val encoded = Base64.encodeToString(iv, Base64.NO_WRAP) + ":" + Base64.encodeToString(encrypted, Base64.NO_WRAP)
            getSharedPreferences(SECURE_PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putString(key, encoded)
                .apply()
        } catch (e: Exception) {
            android.util.Log.e("PIN_DEBUG", "writeSecureString($key) failed: ${e.message}", e)
            throw e
        }
    }

    private fun readSecureString(key: String): String? {
        val prefs = getSharedPreferences(SECURE_PREFS_NAME, Context.MODE_PRIVATE)
        val encoded = prefs.getString(key, null) ?: return null
        val parts = encoded.split(":", limit = 2)
        if (parts.size != 2) {
            android.util.Log.w("PIN_DEBUG", "readSecureString($key): invalid format")
            return null
        }
        return try {
            val iv = Base64.decode(parts[0], Base64.NO_WRAP)
            val ciphertext = Base64.decode(parts[1], Base64.NO_WRAP)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, getOrCreateKeyStoreKey(), GCMParameterSpec(128, iv))
            val decrypted = cipher.doFinal(ciphertext)
            String(decrypted, StandardCharsets.UTF_8)
        } catch (e: Exception) {
            android.util.Log.e("PIN_DEBUG", "readSecureString($key) failed: ${e.message}", e)
            throw e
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
