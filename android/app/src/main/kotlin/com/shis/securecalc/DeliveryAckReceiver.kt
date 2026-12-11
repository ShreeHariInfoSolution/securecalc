package com.shis.securecalc

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.util.Log
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.Data
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import org.json.JSONObject
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

class DeliveryAckReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        val extras = intent.extras ?: return
        val type = extractString(extras, listOf("type"))?.lowercase()
        val status = extractString(extras, listOf("status"))?.lowercase()
        val callId = extractInt(extras, listOf("call_id", "callId"))

        // Ignore incoming call signaling pushes
        val isCallEvent = type == "incoming_call" ||
            type == "call" ||
            type == "call_ended" ||
            (callId != null && callId > 0) ||
            status in setOf("ringing", "calling", "incoming", "ended", "cancelled", "rejected", "missed", "busy")
        if (isCallEvent) return

        val chatId = extractInt(extras, listOf("chat_head_id", "chat_id", "chatId", "chatHeadId", "id"))
            ?: return
        val messageId = extractInt(extras, listOf("message_id", "messageId", "msg_id", "msgId"))
        val senderId = extractString(
            extras,
            listOf("sender_id", "senderId", "sender_user_id", "from_id", "fromId", "user_id", "userId")
        )

        val appContext = context.applicationContext ?: context
        val session = DeliveryAckWorker.readNativeSession(appContext) ?: return
        if (!session.currentUserId.isNullOrEmpty() &&
            !senderId.isNullOrEmpty() &&
            session.currentUserId == senderId
        ) {
            return
        }

        val pendingResult = goAsync()
        executor.execute {
            try {
                val statusCode = DeliveryAckWorker.sendDeliveryAckWithRefresh(
                    context = appContext,
                    session = session,
                    chatId = chatId,
                    messageId = messageId
                )
                if (statusCode in 200..299) {
                    Log.d(TAG, "Immediate native delivery ACK succeeded for chatId=$chatId ($statusCode)")
                } else if (statusCode == 401 || statusCode !in 400..499) {
                    enqueueRetryWorker(appContext, chatId, messageId)
                }
            } catch (e: Exception) {
                Log.w(TAG, "DeliveryAckReceiver exception: ${e.message}")
                enqueueRetryWorker(appContext, chatId, messageId)
            } finally {
                pendingResult.finish()
            }
        }
    }

    private fun enqueueRetryWorker(context: Context, chatId: Int, messageId: Int?) {
        try {
            val input = Data.Builder()
                .putInt(DeliveryAckWorker.KEY_CHAT_ID, chatId)
                .apply {
                    if (messageId != null && messageId > 0) {
                        putInt(DeliveryAckWorker.KEY_MESSAGE_ID, messageId)
                    }
                }
                .build()

            val constraints = Constraints.Builder()
                .setRequiredNetworkType(NetworkType.CONNECTED)
                .build()

            val request = OneTimeWorkRequestBuilder<DeliveryAckWorker>()
                .setInputData(input)
                .setConstraints(constraints)
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 10, TimeUnit.SECONDS)
                .build()

            val workName = "delivery_ack_${chatId}_${messageId ?: "all"}"
            WorkManager.getInstance(context).enqueueUniqueWork(
                workName,
                ExistingWorkPolicy.KEEP,
                request
            )
            Log.d(TAG, "Enqueued WorkManager delivery ACK retry ($workName)")
        } catch (e: Exception) {
            Log.e(TAG, "Failed to enqueue WorkManager retry: ${e.message}")
        }
    }

    private fun extractInt(bundle: Bundle, keys: List<String>): Int? {
        val raw = extractString(bundle, keys) ?: return null
        val parsed = raw.toIntOrNull()
        return if (parsed != null && parsed > 0) parsed else null
    }

    private fun extractString(bundle: Bundle, keys: List<String>): String? {
        for (key in keys) {
            @Suppress("DEPRECATION")
            val value = bundle.get(key)
            if (value != null) {
                val str = value.toString().trim()
                if (str.isNotEmpty() && str != "null") return str
            }
        }

        for (nestedKey in listOf("data", "payload", "message")) {
            @Suppress("DEPRECATION")
            val nested = bundle.get(nestedKey)
            if (nested is Bundle) {
                extractString(nested, keys)?.let { return it }
            } else if (nested is String && nested.trim().startsWith("{")) {
                try {
                    val json = JSONObject(nested)
                    extractStringFromJson(json, keys)?.let { return it }
                } catch (_: Exception) {
                }
            }
        }
        return null
    }

    private fun extractStringFromJson(json: JSONObject, keys: List<String>): String? {
        for (key in keys) {
            if (json.has(key) && !json.isNull(key)) {
                val str = json.opt(key)?.toString()?.trim()
                if (!str.isNullOrEmpty() && str != "null") return str
            }
        }
        for (nestedKey in listOf("data", "payload", "message")) {
            val child = json.optJSONObject(nestedKey)
            if (child != null) {
                extractStringFromJson(child, keys)?.let { return it }
            }
        }
        return null
    }

    companion object {
        private const val TAG = "DeliveryAckReceiver"
        private val executor = Executors.newCachedThreadPool()
    }
}
