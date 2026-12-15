package com.shis.securecalc

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.work.ForegroundInfo
import androidx.work.Worker
import androidx.work.WorkerParameters
import org.json.JSONObject
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.nio.charset.StandardCharsets
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class DeliveryAckWorker(
    appContext: Context,
    params: WorkerParameters
) : Worker(appContext, params) {

    override fun getForegroundInfo(): ForegroundInfo {
        val nm = applicationContext.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channelId = "bg_sync_silent"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && nm.getNotificationChannel(channelId) == null) {
            val channel = NotificationChannel(
                channelId,
                "Background Sync",
                NotificationManager.IMPORTANCE_MIN
            ).apply {
                setShowBadge(false)
                enableLights(false)
                enableVibration(false)
                setSound(null, null)
            }
            nm.createNotificationChannel(channel)
        }
        val notification = NotificationCompat.Builder(applicationContext, channelId)
            .setContentTitle("Calculator")
            .setSmallIcon(R.drawable.ic_notification)
            .setPriority(NotificationCompat.PRIORITY_MIN)
            .setSilent(true)
            .build()
        return ForegroundInfo(90421, notification)
    }

    override fun doWork(): Result {
        val chatId = inputData.getInt(KEY_CHAT_ID, -1)
        val messageId = inputData.getInt(KEY_MESSAGE_ID, -1)
        if (chatId <= 0) return Result.success()

        val session = readNativeSession(applicationContext) ?: return Result.success()

        val statusCode = sendDeliveryAckWithRefresh(
            context = applicationContext,
            session = session,
            chatId = chatId,
            messageId = if (messageId > 0) messageId else null
        )

        return when {
            statusCode in 200..299 -> {
                Log.d(TAG, "WorkManager delivery ACK succeeded for chatId=$chatId ($statusCode)")
                Result.success()
            }
            statusCode in 400..499 && statusCode != 401 -> {
                Log.w(TAG, "WorkManager delivery ACK non-retriable HTTP $statusCode for chatId=$chatId")
                Result.failure()
            }
            runAttemptCount >= 5 -> {
                Log.w(TAG, "WorkManager delivery ACK max attempts reached for chatId=$chatId")
                Result.failure()
            }
            else -> {
                Log.d(TAG, "WorkManager retrying delivery ACK for chatId=$chatId (status=$statusCode)")
                Result.retry()
            }
        }
    }

    data class NativeSession(
        val authToken: String?,
        val currentUserId: String?,
        val baseUrl: String,
        val deviceKey: String?
    )

    companion object {
        private const val TAG = "DeliveryAckWorker"
        const val KEY_CHAT_ID = "chat_id"
        const val KEY_MESSAGE_ID = "message_id"
        private const val DEFAULT_BASE_URL = "https://synqerp.com/calculatorchat/api"
        private const val KEYSTORE_ALIAS = "securecalc_aes_master_key"
        private const val SECURE_PREFS_NAME = "securecalc_keystore_prefs"

        fun readNativeSession(context: Context): NativeSession? {
            val nativePrefs = context.getSharedPreferences("securecalc_push_native", Context.MODE_PRIVATE)
            var token = nativePrefs.getString("auth_token", null)
            var userId = nativePrefs.getString("current_user_id", null)
            val baseUrl = nativePrefs.getString("base_url", null) ?: DEFAULT_BASE_URL

            if (token.isNullOrEmpty()) {
                token = readSecureKeystoreString(context, "token")
            }

            if (token.isNullOrEmpty()) {
                val flutterPrefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                token = flutterPrefs.getString("flutter.PREF_SERVER_AUTH_TOKEN", null)
                if (userId.isNullOrEmpty()) {
                    userId = try {
                        flutterPrefs.all["flutter.PREF_SERVER_USER_ID"]?.toString()
                    } catch (_: Exception) {
                        null
                    }
                }
            }

            var deviceKey = readSecureKeystoreString(context, "device_key")
            if (deviceKey.isNullOrEmpty()) {
                val legacyPrefs = context.getSharedPreferences("securecalc_device_identity", Context.MODE_PRIVATE)
                deviceKey = legacyPrefs.getString("persistent_device_id", null)
            }

            if (token.isNullOrEmpty() && deviceKey.isNullOrEmpty()) return null
            return NativeSession(
                authToken = token,
                currentUserId = userId,
                baseUrl = baseUrl.trimEnd('/'),
                deviceKey = deviceKey
            )
        }

        fun sendDeliveryAckWithRefresh(
            context: Context,
            session: NativeSession,
            chatId: Int,
            messageId: Int?
        ): Int {
            var token = session.authToken
            if (token.isNullOrEmpty() && !session.deviceKey.isNullOrEmpty()) {
                token = refreshAuthToken(context, session.baseUrl, session.deviceKey)
            }
            if (token.isNullOrEmpty()) return 401

            var statusCode = sendDeliveryAck(
                baseUrl = session.baseUrl,
                authToken = token,
                chatId = chatId,
                messageId = messageId
            )

            if (statusCode == 401 && !session.deviceKey.isNullOrEmpty()) {
                val refreshed = refreshAuthToken(context, session.baseUrl, session.deviceKey)
                if (!refreshed.isNullOrEmpty()) {
                    statusCode = sendDeliveryAck(
                        baseUrl = session.baseUrl,
                        authToken = refreshed,
                        chatId = chatId,
                        messageId = messageId
                    )
                }
            }
            return statusCode
        }

        fun sendDeliveryAck(
            baseUrl: String,
            authToken: String,
            chatId: Int,
            messageId: Int?
        ): Int {
            var connection: HttpURLConnection? = null
            return try {
                val url = URL("$baseUrl/chats/delivered")
                connection = (url.openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    connectTimeout = 6000
                    readTimeout = 6000
                    doOutput = true
                    setRequestProperty("Content-Type", "application/json")
                    setRequestProperty("Accept", "application/json")
                    setRequestProperty("Authorization", "Bearer $authToken")
                }

                val body = JSONObject().apply {
                    put("chat_head_id", chatId)
                    put("chat_id", chatId)
                    put("chatId", chatId)
                    if (messageId != null && messageId > 0) {
                        put("message_id", messageId)
                    }
                }

                OutputStreamWriter(connection.outputStream, Charsets.UTF_8).use { writer ->
                    writer.write(body.toString())
                    writer.flush()
                }

                connection.responseCode
            } catch (e: Exception) {
                Log.w(TAG, "HTTP delivery ACK failed for chatId=$chatId: ${e.message}")
                -1
            } finally {
                connection?.disconnect()
            }
        }

        fun rejectCallWithRefresh(
            context: Context,
            session: NativeSession,
            callId: Int
        ): Int {
            var token = session.authToken
            if (token.isNullOrEmpty() && !session.deviceKey.isNullOrEmpty()) {
                token = refreshAuthToken(context, session.baseUrl, session.deviceKey)
            }
            if (token.isNullOrEmpty()) return 401

            var statusCode = sendCallReject(session.baseUrl, token, callId)
            if (statusCode == 401 && !session.deviceKey.isNullOrEmpty()) {
                val refreshed = refreshAuthToken(context, session.baseUrl, session.deviceKey)
                if (!refreshed.isNullOrEmpty()) {
                    statusCode = sendCallReject(session.baseUrl, refreshed, callId)
                }
            }
            return statusCode
        }

        private fun sendCallReject(
            baseUrl: String,
            authToken: String,
            callId: Int
        ): Int {
            var connection: HttpURLConnection? = null
            return try {
                val url = URL("$baseUrl/calls/$callId/reject")
                connection = (url.openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    connectTimeout = 6000
                    readTimeout = 6000
                    doOutput = true
                    setRequestProperty("Content-Type", "application/json")
                    setRequestProperty("Accept", "application/json")
                    setRequestProperty("Authorization", "Bearer $authToken")
                }
                OutputStreamWriter(connection.outputStream, Charsets.UTF_8).use { writer ->
                    writer.write("{}")
                    writer.flush()
                }
                connection.responseCode
            } catch (e: Exception) {
                Log.w(TAG, "HTTP call reject failed for callId=$callId: ${e.message}")
                -1
            } finally {
                connection?.disconnect()
            }
        }

        private fun refreshAuthToken(
            context: Context,
            baseUrl: String,
            deviceKey: String
        ): String? {
            var connection: HttpURLConnection? = null
            return try {
                val url = URL("$baseUrl/auth/device-login")
                connection = (url.openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    connectTimeout = 6000
                    readTimeout = 6000
                    doOutput = true
                    setRequestProperty("Content-Type", "application/json")
                    setRequestProperty("Accept", "application/json")
                }
                val body = JSONObject().apply {
                    put("device_key", deviceKey)
                }
                OutputStreamWriter(connection.outputStream, Charsets.UTF_8).use { writer ->
                    writer.write(body.toString())
                    writer.flush()
                }

                val code = connection.responseCode
                if (code == 200 || code == 201) {
                    val responseText = connection.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
                    val json = JSONObject(responseText)
                    val data = json.optJSONObject("data") ?: json
                    val nextToken = data.optString("token", "").trim()
                    if (nextToken.isNotEmpty()) {
                        context.getSharedPreferences("securecalc_push_native", Context.MODE_PRIVATE)
                            .edit()
                            .putString("auth_token", nextToken)
                            .apply()
                        writeSecureKeystoreString(context, "token", nextToken)
                        Log.d(TAG, "Silently refreshed auth token in background")
                        return nextToken
                    }
                }
                null
            } catch (e: Exception) {
                Log.w(TAG, "Background token refresh failed: ${e.message}")
                null
            } finally {
                connection?.disconnect()
            }
        }

        private fun getOrCreateKeyStoreKey(): SecretKey? {
            return try {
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
                keyGenerator.generateKey()
            } catch (_: Exception) {
                null
            }
        }

        private fun readSecureKeystoreString(context: Context, key: String): String? {
            return try {
                val prefs = context.getSharedPreferences(SECURE_PREFS_NAME, Context.MODE_PRIVATE)
                val encoded = prefs.getString(key, null) ?: return null
                val parts = encoded.split(":", limit = 2)
                if (parts.size != 2) return null
                val secretKey = getOrCreateKeyStoreKey() ?: return null
                val iv = Base64.decode(parts[0], Base64.NO_WRAP)
                val ciphertext = Base64.decode(parts[1], Base64.NO_WRAP)
                val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                cipher.init(Cipher.DECRYPT_MODE, secretKey, GCMParameterSpec(128, iv))
                String(cipher.doFinal(ciphertext), StandardCharsets.UTF_8)
            } catch (_: Exception) {
                null
            }
        }

        private fun writeSecureKeystoreString(context: Context, key: String, value: String) {
            try {
                val secretKey = getOrCreateKeyStoreKey() ?: return
                val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                cipher.init(Cipher.ENCRYPT_MODE, secretKey)
                val iv = cipher.iv
                val encrypted = cipher.doFinal(value.toByteArray(StandardCharsets.UTF_8))
                val encoded = Base64.encodeToString(iv, Base64.NO_WRAP) + ":" +
                    Base64.encodeToString(encrypted, Base64.NO_WRAP)
                context.getSharedPreferences(SECURE_PREFS_NAME, Context.MODE_PRIVATE)
                    .edit()
                    .putString(key, encoded)
                    .apply()
            } catch (_: Exception) {
            }
        }
    }
}
