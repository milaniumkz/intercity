package com.milanium.intercity

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import com.android.installreferrer.api.InstallReferrerClient
import com.android.installreferrer.api.InstallReferrerStateListener
import android.os.Handler
import android.os.Looper
import android.content.ActivityNotFoundException
import android.content.Intent

class MainActivity : FlutterActivity() {
    private var authenticationChannel: MethodChannel? = null
    private fun recoveryMode(intent: Intent?): String? {
        val uri = intent?.data ?: return null
        if (!((uri.scheme == "https" && uri.host == "inter-city-pkzpps.firebaseapp.com" && uri.path == "/recovery/complete") ||
            (uri.scheme == "com.milanium.intercity.recovery" && uri.host == "complete"))) return null
        return uri.getQueryParameter("mode")?.takeIf { it == "recover" || it == "link" }
    }
    override fun onNewIntent(intent: Intent) {
        val link = intent.data
        if ((link?.scheme == "com.milanium.intercity.recovery" && link.host == "complete") ||
            (link?.scheme == "https" && link.host == "inter-city-pkzpps.firebaseapp.com" && link.path == "/recovery/complete")) {
            setIntent(intent)
            recoveryMode(intent)?.let { authenticationChannel?.invokeMethod("onReturn", it) }
            return // Resume the existing account screen; never route OAuth credentials.
        }
        super.onNewIntent(intent)
    }
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        authenticationChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "intercity/auth_session")
        authenticationChannel?.setMethodCallHandler { call, result ->
            if (call.method == "getInitialReturn") result.success(recoveryMode(intent))
            else result.notImplemented()
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "intercity/bank_apps")
            .setMethodCallHandler { call, result ->
                if (call.method != "openKaspi") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val launch = packageManager.getLaunchIntentForPackage("kz.kaspi.mobile")
                if (launch == null) {
                    result.success(false)
                    return@setMethodCallHandler
                }
                try {
                    startActivity(launch)
                    result.success(true)
                } catch (_: ActivityNotFoundException) {
                    result.success(false)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "intercity/install_referrer")
            .setMethodCallHandler { call, result ->
                if (call.method != "read") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val client = InstallReferrerClient.newBuilder(this).build()
                val handler = Handler(Looper.getMainLooper())
                var finished = false
                fun finish(value: String?, error: Boolean = false) {
                    if (finished) return
                    finished = true
                    client.endConnection()
                    if (error) result.error("UNAVAILABLE", "Install referral unavailable", null)
                    else result.success(value)
                }
                handler.postDelayed({ finish(null, true) }, 4000)
                try {
                    client.startConnection(object : InstallReferrerStateListener {
                        override fun onInstallReferrerSetupFinished(responseCode: Int) {
                            if (finished) return
                            when (responseCode) {
                                InstallReferrerClient.InstallReferrerResponse.OK -> {
                                    try { finish(client.installReferrer.installReferrer) }
                                    catch (_: Exception) { finish(null, true) }
                                }
                                InstallReferrerClient.InstallReferrerResponse.FEATURE_NOT_SUPPORTED -> finish(null)
                                else -> finish(null, true)
                            }
                        }
                        override fun onInstallReferrerServiceDisconnected() { finish(null, true) }
                    })
                } catch (_: Exception) { finish(null, true) }
            }
    }
}
