package com.shis.securecalc

import android.app.ActivityManager
import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.util.Log
import androidx.core.app.NotificationManagerCompat
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.Data
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.OutOfQuotaPolicy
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
        val appContext = context.applicationContext ?: context

        val isCallEnded = type == "call_ended" ||
            status in setOf("ended", "cancelled", "rejected", "missed", "busy")
        if (isCallEnded) {
            IncomingCallActivity.dismissIfActive(appContext, callId)
            SecureCallConnectionService.endConnection(callId)
            return
        }

        val isIncomingCall = type == "incoming_call" ||
            type == "call" ||
            (callId != null && callId > 0 && status in setOf("ringing", "calling", "incoming"))
        if (isIncomingCall) {
            if (callId != null && callId > 0) {
                handleIncomingCallFallback(appContext, extras, callId)
            }
            return
        }

        if (callId != null && callId > 0) return

        val chatId = extractInt(extras, listOf("chat_head_id", "chat_id", "chatId", "chatHeadId", "id"))
            ?: return
        val messageId = extractInt(extras, listOf("message_id", "messageId", "msg_id", "msgId"))
        val senderId = extractString(
            extras,
            listOf("sender_id", "senderId", "sender_user_id", "from_id", "fromId", "user_id", "userId")
        )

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

    private fun handleIncomingCallFallback(
        appContext: Context,
        extras: Bundle,
        callId: Int
    ) {
        val chatHeadId = extractInt(extras, listOf("chat_head_id", "chatId", "chat_id")) ?: 0
        val callerId = extractInt(extras, listOf("caller_id", "sender_id", "peer_user_id", "callerId")) ?: 0
        val callerName = extractString(extras, listOf("caller_name", "callerName", "nameCaller", "name")) ?: "Incoming Call"
        val callType = extractString(extras, listOf("call_type", "callType")) ?: "voice"
        val avatar = extractString(extras, listOf("avatar", "caller_avatar", "callerAvatar")) ?: ""
        val isVideo = callType.equals("video", ignoreCase = true)

        // When the app is in foreground, Flutter PushService / GlobalCallOverlay renders the call directly.
        if (isAppInForeground(appContext)) return

        val blocked = isCallNotificationBlocked(appContext)
        if (!blocked) return

        SecureCallConnectionService.notifyIncomingCall(
            context = appContext,
            callId = callId,
            callerName = callerName,
            isVideo = isVideo
        )

        val canOverlay = Build.VERSION.SDK_INT < Build.VERSION_CODES.M || Settings.canDrawOverlays(appContext)
        if (canOverlay) {
            Log.d(TAG, "Notifications/call UI blocked; launching native IncomingCallActivity for callId=$callId")
            IncomingCallActivity.launch(
                context = appContext,
                callId = callId,
                chatHeadId = chatHeadId,
                callerId = callerId,
                callerName = callerName,
                callType = callType,
                avatar = avatar
            )
        } else {
            Log.d(TAG, "Notifications blocked and SYSTEM_ALERT_WINDOW not granted for callId=$callId")
        }
    }

    private fun isCallNotificationBlocked(context: Context): Boolean {
        val notificationsEnabled = try {
            NotificationManagerCompat.from(context).areNotificationsEnabled()
        } catch (_: Exception) {
            true
        }
        if (!notificationsEnabled) return true

        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && nm != null) {
            val channel = nm.getNotificationChannel("incoming_calls")
                ?: nm.getNotificationChannel("callkit_incoming_channel_id")
            if (channel != null && channel.importance == NotificationManager.IMPORTANCE_NONE) {
                return true
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE && nm != null) {
            try {
                if (!nm.canUseFullScreenIntent()) return true
            } catch (_: Exception) {
            }
        }
        return false
    }

    private fun isAppInForeground(context: Context): Boolean {
        return try {
            val am = context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager ?: return false
            val procs = am.runningAppProcesses ?: return false
            val pkg = context.packageName
            procs.any {
                it.processName == pkg &&
                    it.importance == ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND
            }
        } catch (_: Exception) {
            false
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
                .setExpedited(OutOfQuotaPolicy.RUN_AS_NON_EXPEDITED_WORK_REQUEST)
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
