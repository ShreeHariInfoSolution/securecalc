package com.shis.securecalc

import android.content.Context
import android.util.Log
import androidx.work.Worker
import androidx.work.WorkerParameters
import org.json.JSONObject
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL

class DeliveryAckWorker(
    appContext: Context,
    params: WorkerParameters
) : Worker(appContext, params) {

    override fun doWork(): Result {
        val chatId = inputData.getInt(KEY_CHAT_ID, -1)
        val messageId = inputData.getInt(KEY_MESSAGE_ID, -1)
        if (chatId <= 0) return Result.success()

        val session = readNativeSession(applicationContext) ?: return Result.success()
        if (session.authToken.isEmpty()) return Result.success()

        val statusCode = sendDeliveryAck(
            baseUrl = session.baseUrl,
            authToken = session.authToken,
            chatId = chatId,
            messageId = if (messageId > 0) messageId else null
        )

        return when {
            statusCode in 200..299 -> {
                Log.d(TAG, "WorkManager delivery ACK succeeded for chatId=$chatId ($statusCode)")
                Result.success()
            }
            statusCode in 400..499 -> {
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
        val authToken: String,
        val currentUserId: String?,
        val baseUrl: String
    )

    companion object {
        private const val TAG = "DeliveryAckWorker"
        const val KEY_CHAT_ID = "chat_id"
        const val KEY_MESSAGE_ID = "message_id"
        private const val DEFAULT_BASE_URL = "https://synqerp.com/calculatorchat/api"

        fun readNativeSession(context: Context): NativeSession? {
            val nativePrefs = context.getSharedPreferences("securecalc_push_native", Context.MODE_PRIVATE)
            var token = nativePrefs.getString("auth_token", null)
            var userId = nativePrefs.getString("current_user_id", null)
            val baseUrl = nativePrefs.getString("base_url", null) ?: DEFAULT_BASE_URL

            if (token.isNullOrEmpty()) {
                val flutterPrefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                token = flutterPrefs.getString("flutter.PREF_SERVER_AUTH_TOKEN", null)
                if (userId.isNullOrEmpty()) {
                    userId = try {
                        val all = flutterPrefs.all
                        all["flutter.PREF_SERVER_USER_ID"]?.toString()
                    } catch (_: Exception) {
                        null
                    }
                }
            }

            if (token.isNullOrEmpty()) return null
            return NativeSession(
                authToken = token,
                currentUserId = userId,
                baseUrl = baseUrl.trimEnd('/')
            )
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
    }
}
