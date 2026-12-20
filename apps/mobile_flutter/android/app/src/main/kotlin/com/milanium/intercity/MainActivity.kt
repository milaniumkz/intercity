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
import com.google.android.play.core.appupdate.AppUpdateManagerFactory
import com.google.android.play.core.appupdate.AppUpdateOptions
import com.google.android.play.core.install.model.AppUpdateType
import com.google.android.play.core.install.model.UpdateAvailability

class MainActivity : FlutterActivity() {
    private var authenticationChannel: MethodChannel? = null
    private var referralChannel: MethodChannel? = null
    private fun referralCode(intent: Intent?): String? {
        val uri = intent?.data ?: return null
        if (uri.scheme != "https" || uri.host != "intercity.89-207-255-27.sslip.io") return null
        return Regex("^/ref/([A-Za-z0-9]{1,64})/?$").matchEntire(uri.path.orEmpty())?.groupValues?.get(1)
    }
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
        referralCode(intent)?.let { code ->
            setIntent(intent)
            referralChannel?.invokeMethod("onReferral", code)
            return
        }
        super.onNewIntent(intent)
    }
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        referralChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "intercity/referral_links")
        referralChannel?.setMethodCallHandler { call, result ->
            if (call.method == "initialReferral") result.success(referralCode(intent))
            else result.notImplemented()
        }
        authenticationChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "intercity/auth_session")
        authenticationChannel?.setMethodCallHandler { call, result ->
            if (call.method == "getInitialReturn") result.success(recoveryMode(intent))
            else result.notImplemented()
        }
        val updates = AppUpdateManagerFactory.create(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "intercity/store_update")
            .setMethodCallHandler { call, result ->
                if (call.method != "requiresUpdate" && call.method != "startUpdate") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                updates.appUpdateInfo.addOnSuccessListener { info ->
                    val available = info.updateAvailability() == UpdateAvailability.UPDATE_AVAILABLE ||
                        info.updateAvailability() == UpdateAvailability.DEVELOPER_TRIGGERED_UPDATE_IN_PROGRESS
                    if (call.method == "requiresUpdate") {
                        result.success(available)
                    } else {
                        val started = if (available && info.isUpdateTypeAllowed(AppUpdateType.IMMEDIATE)) {
                            runCatching {
                                updates.startUpdateFlowForResult(
                                    info, this, AppUpdateOptions.newBuilder(AppUpdateType.IMMEDIATE).build(), 8162
                                )
                            }.getOrDefault(false)
                        } else false
                        result.success(started)
                    }
                }.addOnFailureListener {
                    result.success(if (call.method == "requiresUpdate") null else false)
                }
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
