package cn.edu.ubaa.ubaa_flutter.platform

import android.app.Activity
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_STRONG
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** 一次请求只接受对应系统弹窗的强生物验证结果，不接收或回传支付材料。 */
class CampusCardBiometrics(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "cn.edu.ubaa/campus-card-biometrics")
    private var pending: CancellationSignal? = null
    private var reply: MethodChannel.Result? = null

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method == "isAvailable") {
                return@setMethodCallHandler result.success(unavailableReason() == null)
            }
            val title = when (call.method) {
                "verifyPayment" -> "验证后充值校园卡"
                "verifyPayCode" -> "验证后出示校园卡付款码"
                "verifySettings" -> "验证后保存支付设置"
                else -> return@setMethodCallHandler result.notImplemented()
            }
            when {
                pending != null || activity.isFinishing || activity.isDestroyed ||
                    !activity.hasWindowFocus() -> result.success("unavailable")
                else -> {
                    val reason = unavailableReason()
                    if (reason == null) verify(title, result) else result.success(reason)
                }
            }
        }
    }

    private fun unavailableReason(): String? {
        if (Build.VERSION.SDK_INT < 30) return "unsupported"
        return try {
            val manager = activity.getSystemService(BiometricManager::class.java)
            when (manager?.canAuthenticate(BIOMETRIC_STRONG)) {
                BiometricManager.BIOMETRIC_SUCCESS -> null
                BiometricManager.BIOMETRIC_ERROR_NONE_ENROLLED -> "notEnrolled"
                BiometricManager.BIOMETRIC_ERROR_NO_HARDWARE -> "unsupported"
                else -> "unavailable"
            }
        } catch (_: RuntimeException) {
            "unavailable"
        }
    }

    @android.annotation.TargetApi(30)
    private fun verify(title: String, result: MethodChannel.Result) {
        val signal = CancellationSignal()
        pending = signal
        reply = result
        try {
            val executor = activity.mainExecutor
            val prompt = BiometricPrompt.Builder(activity)
                .setTitle(title)
                .setAllowedAuthenticators(BIOMETRIC_STRONG)
                .setConfirmationRequired(true)
                .setNegativeButton("取消", executor) { _, _ -> finish(signal, "cancelled") }
                .build()
            prompt.authenticate(signal, executor, object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(auth: BiometricPrompt.AuthenticationResult) {
                    val verified = auth.authenticationType == BiometricPrompt.AUTHENTICATION_RESULT_TYPE_BIOMETRIC
                    finish(signal, if (verified) "verified" else "unavailable")
                }

                override fun onAuthenticationError(code: Int, message: CharSequence) {
                    val status = when (code) {
                        BiometricPrompt.BIOMETRIC_ERROR_CANCELED,
                        BiometricPrompt.BIOMETRIC_ERROR_USER_CANCELED -> "cancelled"
                        BiometricPrompt.BIOMETRIC_ERROR_LOCKOUT,
                        BiometricPrompt.BIOMETRIC_ERROR_LOCKOUT_PERMANENT -> "locked"
                        BiometricPrompt.BIOMETRIC_ERROR_NO_BIOMETRICS -> "notEnrolled"
                        else -> "unavailable"
                    }
                    finish(signal, status)
                }
            })
        } catch (_: RuntimeException) {
            finish(signal, "unavailable")
        }
    }

    private fun finish(signal: CancellationSignal, status: String) {
        if (pending !== signal) return
        val result = reply
        pending = null
        reply = null
        result?.success(status)
    }

    fun cancel() {
        val signal = pending ?: return
        finish(signal, "cancelled")
        signal.cancel()
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        cancel()
    }
}
