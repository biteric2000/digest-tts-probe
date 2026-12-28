package com.biteric.tts_probe

import android.content.Intent
import android.os.Build
import android.provider.Settings
import android.speech.tts.TextToSpeech
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channel = "tts_probe/native"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channel).setMethodCallHandler { call, result ->
            when (call.method) {
                "deviceInfo" -> {
                    val m = hashMapOf<String, Any>(
                        "manufacturer" to Build.MANUFACTURER,
                        "brand" to Build.BRAND,
                        "model" to Build.MODEL,
                        "device" to Build.DEVICE,
                        "release" to Build.VERSION.RELEASE,
                        "sdkInt" to Build.VERSION.SDK_INT,
                        "abis" to Build.SUPPORTED_ABIS.joinToString(",")
                    )
                    result.success(m)
                }
                "queryTtsServices" -> {
                    val out = ArrayList<String>()
                    try {
                        val intent = Intent(TextToSpeech.Engine.INTENT_ACTION_TTS_SERVICE)
                        val list = packageManager.queryIntentServices(intent, 0)
                        for (ri in list) {
                            val si = ri.serviceInfo
                            out.add("${si.packageName}/${si.name}")
                        }
                    } catch (e: Exception) {
                        out.add("ERR: ${e.message}")
                    }
                    result.success(out)
                }
                "openTtsSettings" -> {
                    var ok = false
                    val actions = listOf("com.android.settings.TTS_SETTINGS", Settings.ACTION_SETTINGS)
                    for (action in actions) {
                        try {
                            startActivity(Intent(action).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                            ok = true
                            break
                        } catch (e: Exception) {
                            // try next
                        }
                    }
                    result.success(ok)
                }
                else -> result.notImplemented()
            }
        }
    }
}
