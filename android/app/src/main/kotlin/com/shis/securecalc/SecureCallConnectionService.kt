package com.shis.securecalc

import android.content.ComponentName
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.telecom.Connection
import android.telecom.ConnectionRequest
import android.telecom.ConnectionService
import android.telecom.DisconnectCause
import android.telecom.PhoneAccount
import android.telecom.PhoneAccountHandle
import android.telecom.TelecomManager
import android.util.Log
import java.util.concurrent.ConcurrentHashMap

class SecureCallConnectionService : ConnectionService() {

    override fun onCreateIncomingConnection(
        connectionManagerPhoneAccount: PhoneAccountHandle?,
        request: ConnectionRequest?
    ): Connection {
        val extras = request?.extras
        val callId = extras?.getInt(EXTRA_CALL_ID, 0) ?: 0
        val callerName = extras?.getString(EXTRA_CALLER_NAME) ?: "Incoming Call"
        val connection = SecureConnection(callId).apply {
            setCallerDisplayName(callerName, TelecomManager.PRESENTATION_ALLOWED)
            setAddress(
                Uri.fromParts("sip", "call_${callId.coerceAtLeast(1)}", null),
                TelecomManager.PRESENTATION_ALLOWED
            )
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N_MR1) {
                connectionProperties = Connection.PROPERTY_SELF_MANAGED
            }
            setInitializing()
            setRinging()
        }
        if (callId > 0) {
            activeConnections[callId] = connection
        }
        return connection
    }

    override fun onCreateIncomingConnectionFailed(
        connectionManagerPhoneAccount: PhoneAccountHandle?,
        request: ConnectionRequest?
    ) {
        val callId = request?.extras?.getInt(EXTRA_CALL_ID, 0) ?: 0
        Log.w(TAG, "Self-managed incoming connection failed for callId=$callId")
    }

    private class SecureConnection(private val callId: Int) : Connection() {
        override fun onAnswer() {
            setActive()
        }

        override fun onReject() {
            setDisconnected(DisconnectCause(DisconnectCause.REJECTED))
            destroy()
            if (callId > 0) activeConnections.remove(callId)
        }

        override fun onDisconnect() {
            setDisconnected(DisconnectCause(DisconnectCause.LOCAL))
            destroy()
            if (callId > 0) activeConnections.remove(callId)
        }

        override fun onAbort() {
            setDisconnected(DisconnectCause(DisconnectCause.CANCELED))
            destroy()
            if (callId > 0) activeConnections.remove(callId)
        }

        override fun onHold() {
            setOnHold()
        }

        override fun onUnhold() {
            setActive()
        }
    }

    companion object {
        private const val TAG = "SecureCallConnSvc"
        private const val ACCOUNT_ID = "securecalc_self_managed_calls"
        private const val EXTRA_CALL_ID = "extra_call_id"
        private const val EXTRA_CALLER_NAME = "extra_caller_name"

        private val activeConnections = ConcurrentHashMap<Int, SecureConnection>()

        fun getPhoneAccountHandle(context: Context): PhoneAccountHandle {
            val componentName = ComponentName(context, SecureCallConnectionService::class.java)
            return PhoneAccountHandle(componentName, ACCOUNT_ID)
        }

        fun ensurePhoneAccountRegistered(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            try {
                val tm = context.getSystemService(Context.TELECOM_SERVICE) as? TelecomManager ?: return
                val handle = getPhoneAccountHandle(context)
                val existing = tm.getPhoneAccount(handle)
                if (existing != null && existing.isEnabled) return
                val account = PhoneAccount.builder(handle, "Calculator")
                    .setCapabilities(
                        PhoneAccount.CAPABILITY_SELF_MANAGED or
                            PhoneAccount.CAPABILITY_SUPPORTS_VIDEO_CALLING
                    )
                    .build()
                tm.registerPhoneAccount(account)
            } catch (e: Exception) {
                Log.w(TAG, "registerPhoneAccount skipped: ${e.message}")
            }
        }

        fun notifyIncomingCall(
            context: Context,
            callId: Int,
            callerName: String,
            isVideo: Boolean
        ) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || callId <= 0) return
            try {
                ensurePhoneAccountRegistered(context)
                val tm = context.getSystemService(Context.TELECOM_SERVICE) as? TelecomManager ?: return
                val handle = getPhoneAccountHandle(context)
                val extras = Bundle().apply {
                    putInt(EXTRA_CALL_ID, callId)
                    putString(EXTRA_CALLER_NAME, callerName)
                    putBoolean("is_video", isVideo)
                }
                tm.addNewIncomingCall(handle, extras)
            } catch (e: Exception) {
                Log.w(TAG, "addNewIncomingCall skipped: ${e.message}")
            }
        }

        fun endConnection(callId: Int?) {
            if (callId == null || callId <= 0) {
                for ((_, conn) in activeConnections) {
                    try {
                        conn.setDisconnected(DisconnectCause(DisconnectCause.REMOTE))
                        conn.destroy()
                    } catch (_: Exception) {
                    }
                }
                activeConnections.clear()
                return
            }
            val conn = activeConnections.remove(callId) ?: return
            try {
                conn.setDisconnected(DisconnectCause(DisconnectCause.REMOTE))
                conn.destroy()
            } catch (_: Exception) {
            }
        }
    }
}
