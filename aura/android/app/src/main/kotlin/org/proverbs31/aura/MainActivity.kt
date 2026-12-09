package org.proverbs31.aura

import android.os.Build
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.TimeZone

/**
 * Main (and only) Android activity for Aura.
 *
 * Extends [AudioServiceActivity] instead of the default FlutterActivity so the
 * audio_service plugin can share a single Flutter engine between the UI and the
 * background playback service — required for lock-screen/notification controls.
 */
class MainActivity : AudioServiceActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Device facts for AuraWeb pairing (lib/core/platform/device_platform.dart):
        // the model names the device on the listener's Devices page, and the
        // IANA zone sets where their stats days end.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "org.proverbs31.aura/device")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "model" -> result.success(Build.MODEL)
                    "timeZone" -> result.success(TimeZone.getDefault().id)
                    else -> result.notImplemented()
                }
            }
    }
}
