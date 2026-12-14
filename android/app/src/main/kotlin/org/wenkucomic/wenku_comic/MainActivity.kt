package org.wenkucomic.wenku_comic

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.BatteryManager
import android.os.Build
import android.os.Bundle
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.view.KeyEvent
import android.view.WindowManager
import java.io.File
import java.util.Locale
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val REQ_CREATE_BACKUP = 9401
        private const val REQ_EXPORT_BINARY = 9402
    }

    private var readerChannel: MethodChannel? = null
    private var volumeKeyPagingEnabled: Boolean = false
    private var pendingBackupContent: String? = null
    private var pendingBackupResult: MethodChannel.Result? = null
    private var pendingBinarySourcePath: String? = null
    private var pendingBinaryResult: MethodChannel.Result? = null
    private var tts: TextToSpeech? = null
    private var ttsReady: Boolean = false
    private var ttsEngineName: String? = null
    private var ttsVoiceName: String? = null
    private var pendingTtsAction: (() -> Unit)? = null

    private fun ensureTts(engine: String? = ttsEngineName, onReady: () -> Unit) {
        val wantEngine = engine?.takeIf { it.isNotBlank() }
        if (tts != null && ttsReady && wantEngine == ttsEngineName) {
            onReady()
            return
        }
        if (tts != null && wantEngine != ttsEngineName) {
            tts?.stop()
            tts?.shutdown()
            tts = null
            ttsReady = false
        }
        ttsEngineName = wantEngine
        pendingTtsAction = onReady
        if (tts != null) return
        val listener = TextToSpeech.OnInitListener { status ->
            if (status == TextToSpeech.SUCCESS) {
                ttsReady = true
                tts?.language = Locale.SIMPLIFIED_CHINESE
                applySelectedVoice(ttsVoiceName)
                tts?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                    override fun onStart(utteranceId: String?) {}
                    override fun onDone(utteranceId: String?) {
                        runOnUiThread {
                            readerChannel?.invokeMethod("onTtsDone", utteranceId ?: "")
                        }
                    }
                    @Deprecated("Deprecated in Java")
                    override fun onError(utteranceId: String?) {
                        runOnUiThread {
                            readerChannel?.invokeMethod("onTtsError", utteranceId ?: "")
                        }
                    }
                    override fun onError(utteranceId: String?, errorCode: Int) {
                        runOnUiThread {
                            readerChannel?.invokeMethod("onTtsError", utteranceId ?: "")
                        }
                    }
                })
                val action = pendingTtsAction
                pendingTtsAction = null
                runOnUiThread { action?.invoke() }
            } else {
                pendingTtsAction = null
                runOnUiThread {
                    readerChannel?.invokeMethod("onTtsError", "INIT_FAILED")
                }
            }
        }
        tts = if (wantEngine != null) {
            TextToSpeech(this, listener, wantEngine)
        } else {
            TextToSpeech(this, listener)
        }
    }

    private fun applySelectedVoice(voiceName: String?) {
        ttsVoiceName = voiceName?.takeIf { it.isNotBlank() }
        val target = ttsVoiceName ?: return
        try {
            val match = tts?.voices?.firstOrNull { it.name == target }
            if (match != null) {
                tts?.voice = match
            }
        } catch (_: Exception) {}
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val lp = window.attributes
            lp.layoutInDisplayCutoutMode =
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
                } else {
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
                }
            window.attributes = lp
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "org.wenkucomic/reader_native",
        )
        readerChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "setKeepScreenOn" -> {
                    val enabled = call.arguments as? Boolean ?: false
                    runOnUiThread {
                        if (enabled) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                    }
                    result.success(null)
                }
                "setWindowBrightness" -> {
                    // -1.0 restores system default brightness; 0.05..1.0 dims/brightens entire window.
                    val value = (call.arguments as? Double)?.toFloat()
                        ?: WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                    runOnUiThread {
                        val lp = window.attributes
                        lp.screenBrightness = if (value < 0f) {
                            WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                        } else {
                            value.coerceIn(0.05f, 1.0f)
                        }
                        window.attributes = lp
                    }
                    result.success(null)
                }
                "getBatteryLevel" -> {
                    val bm = getSystemService(Context.BATTERY_SERVICE) as? BatteryManager
                    val level = bm?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY) ?: -1
                    result.success(level)
                }
                "setVolumeKeyPaging" -> {
                    volumeKeyPagingEnabled = call.arguments as? Boolean ?: false
                    result.success(null)
                }
                "moveTaskToBack" -> {
                    runOnUiThread {
                        moveTaskToBack(true)
                    }
                    result.success(true)
                }
                "exportJsonFile" -> {
                    val args = call.arguments as? Map<*, *>
                    val fileName = args?.get("fileName")?.toString() ?: "RyeYomi_backup.json"
                    val content = args?.get("content")?.toString() ?: ""
                    pendingBackupContent = content
                    pendingBackupResult = result
                    val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "application/json"
                        putExtra(Intent.EXTRA_TITLE, fileName)
                    }
                    try {
                        startActivityForResult(intent, REQ_CREATE_BACKUP)
                    } catch (e: Exception) {
                        pendingBackupContent = null
                        pendingBackupResult = null
                        result.error("SAF_UNAVAILABLE", e.message, null)
                    }
                }
                "exportBinaryFile" -> {
                    val args = call.arguments as? Map<*, *>
                    val fileName = args?.get("fileName")?.toString() ?: "comic.cbz"
                    val sourcePath = args?.get("sourcePath")?.toString() ?: ""
                    val mimeType = args?.get("mimeType")?.toString() ?: "application/octet-stream"
                    if (sourcePath.isEmpty() || !File(sourcePath).exists()) {
                        result.error("SOURCE_MISSING", "Source file not found", null)
                        return@setMethodCallHandler
                    }
                    pendingBinarySourcePath = sourcePath
                    pendingBinaryResult = result
                    val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = mimeType
                        putExtra(Intent.EXTRA_TITLE, fileName)
                    }
                    try {
                        startActivityForResult(intent, REQ_EXPORT_BINARY)
                    } catch (e: Exception) {
                        pendingBinarySourcePath = null
                        pendingBinaryResult = null
                        result.error("SAF_UNAVAILABLE", e.message, null)
                    }
                }
                "ttsSpeak" -> {
                    val args = call.arguments as? Map<*, *>
                    val text = args?.get("text")?.toString() ?: ""
                    val rate = (args?.get("rate") as? Double)?.toFloat() ?: 1.0f
                    val utteranceId = args?.get("utteranceId")?.toString() ?: "u"
                    val engine = args?.get("engine")?.toString()
                    val voice = args?.get("voice")?.toString()
                    if (text.isBlank()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    ensureTts(engine) {
                        if (voice != null && voice.isNotBlank()) {
                            applySelectedVoice(voice)
                        }
                        tts?.setSpeechRate(rate.coerceIn(0.5f, 2.5f))
                        tts?.speak(text, TextToSpeech.QUEUE_FLUSH, null, utteranceId)
                    }
                    result.success(true)
                }
                "ttsStop" -> {
                    pendingTtsAction = null
                    tts?.stop()
                    result.success(null)
                }
                "ttsGetEnginesAndVoices" -> {
                    val engine = (call.arguments as? String)?.takeIf { it.isNotBlank() }
                    ensureTts(engine) {
                        val engines = tts?.engines?.map {
                            mapOf("name" to it.name, "label" to it.label)
                        } ?: emptyList()
                        val defaultEngine = tts?.defaultEngine ?: ""
                        val voices = try {
                            (tts?.voices ?: emptySet())
                                .filter { !it.isNetworkConnectionRequired || it.locale.language == "zh" }
                                .sortedWith(
                                    compareByDescending<android.speech.tts.Voice> {
                                        it.locale.language == "zh"
                                    }.thenBy { it.name },
                                )
                                .take(40)
                                .map {
                                    mapOf(
                                        "name" to it.name,
                                        "locale" to it.locale.toLanguageTag(),
                                    )
                                }
                        } catch (_: Exception) {
                            emptyList()
                        }
                        result.success(
                            mapOf(
                                "defaultEngine" to defaultEngine,
                                "engines" to engines,
                                "voices" to voices,
                            ),
                        )
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_CREATE_BACKUP) {
            val res = pendingBackupResult
            val content = pendingBackupContent
            pendingBackupResult = null
            pendingBackupContent = null
            if (res == null) return
            if (resultCode != Activity.RESULT_OK || data?.data == null || content == null) {
                res.success(false)
                return
            }
            try {
                contentResolver.openOutputStream(data.data!!)?.use { os ->
                    os.write(content.toByteArray(Charsets.UTF_8))
                    os.flush()
                }
                res.success(true)
            } catch (e: Exception) {
                res.error("WRITE_FAILED", e.message, null)
            }
        } else if (requestCode == REQ_EXPORT_BINARY) {
            val res = pendingBinaryResult
            val srcPath = pendingBinarySourcePath
            pendingBinaryResult = null
            pendingBinarySourcePath = null
            if (res == null) return
            if (resultCode != Activity.RESULT_OK || data?.data == null || srcPath == null) {
                res.success(false)
                return
            }
            try {
                File(srcPath).inputStream().use { input ->
                    contentResolver.openOutputStream(data.data!!)?.use { os ->
                        input.copyTo(os, bufferSize = 64 * 1024)
                        os.flush()
                    }
                }
                res.success(true)
            } catch (e: Exception) {
                res.error("WRITE_FAILED", e.message, null)
            }
        }
    }

    override fun onDestroy() {
        tts?.stop()
        tts?.shutdown()
        tts = null
        ttsReady = false
        super.onDestroy()
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (volumeKeyPagingEnabled) {
            val code = event.keyCode
            if (code == KeyEvent.KEYCODE_VOLUME_UP || code == KeyEvent.KEYCODE_VOLUME_DOWN) {
                if (event.action == KeyEvent.ACTION_DOWN) {
                    val dir = if (code == KeyEvent.KEYCODE_VOLUME_UP) "up" else "down"
                    readerChannel?.invokeMethod("onVolumeKey", dir)
                }
                return true
            }
        }
        return super.dispatchKeyEvent(event)
    }
}
