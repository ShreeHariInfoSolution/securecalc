package com.shis.securecalc

import android.app.Activity
import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.media.RingtoneManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.util.Log
import android.util.TypedValue
import android.view.Gravity
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.content.ContextCompat
import java.util.concurrent.Executors

class IncomingCallActivity : Activity() {

    private var callId: Int = 0
    private var chatHeadId: Int = 0
    private var callerId: Int = 0
    private var callerName: String = "Incoming Call"
    private var callType: String = "voice"
    private var avatar: String = ""

    private var mediaPlayer: MediaPlayer? = null
    private var vibrator: Vibrator? = null
    private val timeoutHandler = Handler(Looper.getMainLooper())
    private var dismissReceiver: BroadcastReceiver? = null
    private var isHandled = false

    private val timeoutRunnable = Runnable {
        Log.d(TAG, "Incoming call UI timed out for callId=$callId")
        closeCleanly()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        configureLockScreenWindow()
        readCallExtras(intent)

        if (callId <= 0) {
            finish()
            return
        }

        activeCallId = callId
        setContentView(buildCallView())
        registerDismissReceiver()
        startRingtoneAndVibration()
        timeoutHandler.postDelayed(timeoutRunnable, CALL_TIMEOUT_MS)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val nextAction = intent.action
        if (nextAction == ACTION_CLOSE_INCOMING_CALL) {
            closeCleanly()
            return
        }
        val newCallId = intent.getIntExtra(EXTRA_CALL_ID, 0)
        if (newCallId > 0 && newCallId != callId) {
            readCallExtras(intent)
            activeCallId = callId
            setContentView(buildCallView())
            timeoutHandler.removeCallbacks(timeoutRunnable)
            timeoutHandler.postDelayed(timeoutRunnable, CALL_TIMEOUT_MS)
        }
    }

    private fun configureLockScreenWindow() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
            val km = getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
            try {
                km?.requestDismissKeyguard(this, null)
            } catch (_: Exception) {
            }
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON or
                    WindowManager.LayoutParams.FLAG_DISMISS_KEYGUARD
            )
        }
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    private fun readCallExtras(intent: Intent?) {
        callId = intent?.getIntExtra(EXTRA_CALL_ID, 0) ?: 0
        chatHeadId = intent?.getIntExtra(EXTRA_CHAT_HEAD_ID, 0) ?: 0
        callerId = intent?.getIntExtra(EXTRA_CALLER_ID, 0) ?: 0
        callerName = intent?.getStringExtra(EXTRA_CALLER_NAME)?.takeIf { it.isNotBlank() } ?: "Incoming Call"
        callType = intent?.getStringExtra(EXTRA_CALL_TYPE)?.takeIf { it.isNotBlank() } ?: "voice"
        avatar = intent?.getStringExtra(EXTRA_AVATAR) ?: ""
    }

    private fun buildCallView(): FrameLayout {
        val density = resources.displayMetrics.density
        fun dp(value: Int): Int = (value * density).toInt()

        val root = FrameLayout(this).apply {
            background = GradientDrawable(
                GradientDrawable.Orientation.TOP_BOTTOM,
                intArrayOf(
                    Color.parseColor("#0D1B2A"),
                    Color.parseColor("#1B263B"),
                    Color.parseColor("#0B132B")
                )
            )
        }

        val container = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(dp(28), dp(80), dp(28), dp(56))
        }

        val isVideo = callType.equals("video", ignoreCase = true)

        val badge = TextView(this).apply {
            text = if (isVideo) "INCOMING VIDEO CALL" else "INCOMING VOICE CALL"
            setTextColor(Color.parseColor("#A5F3FC"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
            typeface = Typeface.DEFAULT_BOLD
            letterSpacing = 0.14f
            setPadding(dp(14), dp(6), dp(14), dp(6))
            background = GradientDrawable().apply {
                cornerRadius = dp(20).toFloat()
                setColor(Color.parseColor("#2238BDF8"))
            }
        }
        container.addView(badge)

        val avatarSpacer = LinearLayout(this).apply {
            layoutParams = LinearLayout.LayoutParams(dp(116), dp(116)).apply {
                topMargin = dp(40)
            }
            gravity = Gravity.CENTER
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.parseColor("#1E3A5F"))
                setStroke(dp(2), Color.parseColor("#38BDF8"))
            }
        }
        val initialText = TextView(this).apply {
            text = callerName.trim().firstOrNull()?.uppercaseChar()?.toString() ?: "C"
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 44f)
            typeface = Typeface.DEFAULT_BOLD
        }
        avatarSpacer.addView(initialText)
        container.addView(avatarSpacer)

        val nameView = TextView(this).apply {
            text = callerName
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 28f)
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply {
                topMargin = dp(28)
            }
        }
        container.addView(nameView)

        val subView = TextView(this).apply {
            text = "Ringing..."
            setTextColor(Color.parseColor("#CBD5E1"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply {
                topMargin = dp(8)
            }
        }
        container.addView(subView)

        val flexSpacer = android.view.View(this).apply {
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                0,
                1f
            )
        }
        container.addView(flexSpacer)

        val actionsRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            )
        }

        val declineBtn = buildActionButton(
            label = "Decline",
            bgHex = "#EF4444",
            dp = ::dp
        ) {
            onDeclineClicked()
        }

        val middleGap = android.view.View(this).apply {
            layoutParams = LinearLayout.LayoutParams(dp(48), dp(1))
        }

        val acceptBtn = buildActionButton(
            label = "Accept",
            bgHex = "#22C55E",
            dp = ::dp
        ) {
            onAcceptClicked()
        }

        actionsRow.addView(declineBtn)
        actionsRow.addView(middleGap)
        actionsRow.addView(acceptBtn)
        container.addView(actionsRow)

        root.addView(
            container,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT
            )
        )
        return root
    }

    private fun buildActionButton(
        label: String,
        bgHex: String,
        dp: (Int) -> Int,
        onClick: () -> Unit
    ): LinearLayout {
        val wrapper = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setOnClickListener { onClick() }
        }
        val circle = TextView(this).apply {
            text = if (label == "Accept") "✓" else "✕"
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 26f)
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(dp(74), dp(74))
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.parseColor(bgHex))
            }
        }
        val caption = TextView(this).apply {
            text = label
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply {
                topMargin = dp(10)
            }
        }
        wrapper.addView(circle)
        wrapper.addView(caption)
        return wrapper
    }

    private fun startRingtoneAndVibration() {
        try {
            val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            val ringerMode = am?.ringerMode ?: AudioManager.RINGER_MODE_NORMAL
            if (ringerMode == AudioManager.RINGER_MODE_NORMAL) {
                val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
                val player = MediaPlayer().apply {
                    setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                            .build()
                    )
                    if (uri != null) {
                        setDataSource(applicationContext, uri)
                    } else {
                        val afd = resources.openRawResourceFd(R.raw.sound_1)
                        setDataSource(afd.fileDescriptor, afd.startOffset, afd.length)
                        afd.close()
                    }
                    isLooping = true
                    prepare()
                    start()
                }
                mediaPlayer = player
            }
        } catch (e: Exception) {
            Log.w(TAG, "Ringtone fallback failed: ${e.message}")
        }

        try {
            val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            if (am?.ringerMode != AudioManager.RINGER_MODE_SILENT) {
                val vib = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    (getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)?.defaultVibrator
                } else {
                    @Suppress("DEPRECATION")
                    getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
                }
                vibrator = vib
                val pattern = longArrayOf(0, 800, 600)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    vib?.vibrate(VibrationEffect.createWaveform(pattern, 0))
                } else {
                    @Suppress("DEPRECATION")
                    vib?.vibrate(pattern, 0)
                }
            }
        } catch (_: Exception) {
        }
    }

    private fun stopRingtoneAndVibration() {
        try {
            mediaPlayer?.stop()
            mediaPlayer?.release()
        } catch (_: Exception) {
        }
        mediaPlayer = null
        try {
            vibrator?.cancel()
        } catch (_: Exception) {
        }
        vibrator = null
    }

    private fun onAcceptClicked() {
        if (isHandled) return
        isHandled = true
        stopRingtoneAndVibration()
        timeoutHandler.removeCallbacks(timeoutRunnable)

        val isVideo = callType.equals("video", ignoreCase = true)
        val uuid = formatCallUuid(callId)
        val extraMap = HashMap<String, Any>().apply {
            put("call_id", callId)
            put("chat_head_id", chatHeadId)
            put("caller_id", callerId)
            put("caller_name", callerName)
            put("call_type", if (isVideo) "video" else "voice")
            put("avatar", avatar)
        }
        val bundle = Bundle().apply {
            putString("EXTRA_CALLKIT_ID", uuid)
            putString("EXTRA_CALLKIT_NAME_CALLER", callerName)
            putString("EXTRA_CALLKIT_AVATAR", avatar)
            putInt("EXTRA_CALLKIT_TYPE", if (isVideo) 1 else 0)
            putSerializable("EXTRA_CALLKIT_EXTRA", extraMap)
        }
        val mainIntent = Intent(this, MainActivity::class.java).apply {
            action = "${packageName}.ACTION_CALL_ACCEPT"
            putExtra("EXTRA_CALLKIT_CALL_DATA", bundle)
            addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP
            )
        }
        startActivity(mainIntent)
        activeCallId = null
        finishAndRemoveTaskCompat()
    }

    private fun onDeclineClicked() {
        if (isHandled) return
        isHandled = true
        stopRingtoneAndVibration()
        timeoutHandler.removeCallbacks(timeoutRunnable)
        val targetCallId = callId
        val appContext = applicationContext
        rejectExecutor.execute {
            try {
                val session = DeliveryAckWorker.readNativeSession(appContext)
                if (session != null && targetCallId > 0) {
                    val code = DeliveryAckWorker.rejectCallWithRefresh(appContext, session, targetCallId)
                    Log.d(TAG, "Native call decline HTTP status=$code for callId=$targetCallId")
                }
            } catch (e: Exception) {
                Log.w(TAG, "Native call decline error: ${e.message}")
            }
        }
        SecureCallConnectionService.endConnection(targetCallId)
        activeCallId = null
        finishAndRemoveTaskCompat()
    }

    private fun registerDismissReceiver() {
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                val endedId = intent.getIntExtra(EXTRA_CALL_ID, 0)
                if (endedId == 0 || endedId == callId) {
                    closeCleanly()
                }
            }
        }
        dismissReceiver = receiver
        ContextCompat.registerReceiver(
            this,
            receiver,
            IntentFilter(ACTION_CLOSE_INCOMING_CALL),
            ContextCompat.RECEIVER_NOT_EXPORTED
        )
    }

    private fun closeCleanly() {
        if (isHandled) return
        isHandled = true
        stopRingtoneAndVibration()
        timeoutHandler.removeCallbacks(timeoutRunnable)
        if (activeCallId == callId) {
            activeCallId = null
        }
        finishAndRemoveTaskCompat()
    }

    private fun finishAndRemoveTaskCompat() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
            finishAndRemoveTask()
        } else {
            finish()
        }
    }

    override fun onDestroy() {
        timeoutHandler.removeCallbacks(timeoutRunnable)
        stopRingtoneAndVibration()
        dismissReceiver?.let {
            try {
                unregisterReceiver(it)
            } catch (_: Exception) {
            }
        }
        dismissReceiver = null
        if (activeCallId == callId) {
            activeCallId = null
        }
        super.onDestroy()
    }

    companion object {
        private const val TAG = "IncomingCallActivity"
        private const val CALL_TIMEOUT_MS = 45_000L
        const val ACTION_CLOSE_INCOMING_CALL = "com.shis.securecalc.CLOSE_INCOMING_CALL"
        const val EXTRA_CALL_ID = "extra_call_id"
        const val EXTRA_CHAT_HEAD_ID = "extra_chat_head_id"
        const val EXTRA_CALLER_ID = "extra_caller_id"
        const val EXTRA_CALLER_NAME = "extra_caller_name"
        const val EXTRA_CALL_TYPE = "extra_call_type"
        const val EXTRA_AVATAR = "extra_avatar"

        @Volatile
        var activeCallId: Int? = null

        private val rejectExecutor = Executors.newSingleThreadExecutor()

        fun launch(
            context: Context,
            callId: Int,
            chatHeadId: Int,
            callerId: Int,
            callerName: String,
            callType: String,
            avatar: String
        ) {
            if (activeCallId == callId) return
            try {
                val intent = Intent(context, IncomingCallActivity::class.java).apply {
                    addFlags(
                        Intent.FLAG_ACTIVITY_NEW_TASK or
                            Intent.FLAG_ACTIVITY_SINGLE_TOP or
                            Intent.FLAG_ACTIVITY_NO_USER_ACTION
                    )
                    putExtra(EXTRA_CALL_ID, callId)
                    putExtra(EXTRA_CHAT_HEAD_ID, chatHeadId)
                    putExtra(EXTRA_CALLER_ID, callerId)
                    putExtra(EXTRA_CALLER_NAME, callerName)
                    putExtra(EXTRA_CALL_TYPE, callType)
                    putExtra(EXTRA_AVATAR, avatar)
                }
                context.startActivity(intent)
            } catch (e: Exception) {
                Log.w(TAG, "Failed to launch IncomingCallActivity: ${e.message}")
            }
        }

        fun dismissIfActive(context: Context, callId: Int?) {
            if (activeCallId == null) return
            if (callId != null && callId > 0 && activeCallId != callId) return
            try {
                val intent = Intent(ACTION_CLOSE_INCOMING_CALL).apply {
                    setPackage(context.packageName)
                    if (callId != null && callId > 0) {
                        putExtra(EXTRA_CALL_ID, callId)
                    }
                }
                context.sendBroadcast(intent)
            } catch (_: Exception) {
            }
        }

        private fun formatCallUuid(rawCallId: Int): String {
            val hex = rawCallId.toLong().coerceAtLeast(0L).toString(16).padStart(12, '0')
            val safeHex = if (hex.length > 12) hex.substring(hex.length - 12) else hex
            return "00000000-0000-0000-0000-$safeHex"
        }
    }
}
