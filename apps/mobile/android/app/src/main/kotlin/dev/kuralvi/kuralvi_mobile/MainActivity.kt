package dev.kuralvi.kuralvi_mobile

import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.MediaDataSource
import android.media.MediaPlayer
import android.net.Uri
import android.os.Bundle
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

class MainActivity : FlutterActivity() {
    private var activeRecognizer: SpeechRecognizer? = null
    private var activePlayer: MediaPlayer? = null
    private var activePlayResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "kuralvi/device_info",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getTotalRamMb" -> {
                    val manager =
                        getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
                    val memInfo = ActivityManager.MemoryInfo()
                    manager.getMemoryInfo(memInfo)
                    val totalMb = (memInfo.totalMem / (1024L * 1024L)).toInt()
                    result.success(totalMb)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "kuralvi/platform_stt",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "isAvailable" -> {
                    val available = SpeechRecognizer.isRecognitionAvailable(this)
                    result.success(available)
                }
                "listenOnce" -> {
                    if (!SpeechRecognizer.isRecognitionAvailable(this)) {
                        result.error(
                            "UNAVAILABLE",
                            "Android offline SpeechRecognizer is unavailable on this device.",
                            null,
                        )
                        return@setMethodCallHandler
                    }
                    val localeTag = call.argument<String>("locale") ?: "ta-IN"
                    val preferOffline = call.argument<Boolean>("preferOffline") ?: true
                    startRecognition(localeTag, preferOffline, result)
                }
                "cancel" -> {
                    activeRecognizer?.cancel()
                    activeRecognizer?.destroy()
                    activeRecognizer = null
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "kuralvi/audio_player",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "play" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    if (bytes == null || bytes.isEmpty()) {
                        result.error("NO_AUDIO", "No audio to play.", null)
                    } else {
                        playClip(bytes, result)
                    }
                }
                "stop" -> {
                    finishPlayback()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "kuralvi/dialer",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "dial" -> {
                    val rawPhone = call.argument<String>("phone") ?: ""
                    val cleanPhone = rawPhone.replace(Regex("[^0-9+*#]"), "")
                    if (cleanPhone.isEmpty()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    try {
                        val intent = Intent(
                            Intent.ACTION_DIAL,
                            Uri.parse("tel:$cleanPhone"),
                        )
                        startActivity(intent)
                        result.success(true)
                    } catch (_: Throwable) {
                        result.success(false)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    /** Plays a clip from memory; [result] completes when it ends or is stopped. */
    private fun playClip(bytes: ByteArray, result: MethodChannel.Result) {
        finishPlayback()
        val player = MediaPlayer()
        activePlayer = player
        activePlayResult = result
        try {
            player.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build(),
            )
            player.setDataSource(ByteArrayDataSource(bytes))
            player.setOnPreparedListener { it.start() }
            player.setOnCompletionListener { finishPlayback() }
            player.setOnErrorListener { _, what, extra ->
                finishPlayback("PLAYBACK_FAILED", "MediaPlayer error $what/$extra")
                true
            }
            player.prepareAsync()
        } catch (e: Exception) {
            finishPlayback("PLAYBACK_FAILED", e.message)
        }
    }

    /** Answers the waiting Dart call exactly once and frees the player. */
    private fun finishPlayback(errorCode: String? = null, message: String? = null) {
        val player = activePlayer
        val result = activePlayResult
        activePlayer = null
        activePlayResult = null
        player?.release()
        if (errorCode == null) {
            result?.success(null)
        } else {
            result?.error(errorCode, message, null)
        }
    }

    override fun onDestroy() {
        finishPlayback()
        super.onDestroy()
    }

    private fun startRecognition(
        localeTag: String,
        preferOffline: Boolean,
        result: MethodChannel.Result,
    ) {
        activeRecognizer?.destroy()
        val recognizer = SpeechRecognizer.createSpeechRecognizer(this)
        activeRecognizer = recognizer
        var finished = false

        recognizer.setRecognitionListener(object : RecognitionListener {
            override fun onReadyForSpeech(params: Bundle?) {}
            override fun onBeginningOfSpeech() {}
            override fun onRmsChanged(rmsdB: Float) {}
            override fun onBufferReceived(buffer: ByteArray?) {}
            override fun onEndOfSpeech() {}

            override fun onError(error: Int) {
                if (finished) return
                finished = true
                recognizer.destroy()
                activeRecognizer = null
                result.error("STT_ERROR_$error", "Platform STT error code $error", error)
            }

            override fun onResults(results: Bundle?) {
                if (finished) return
                finished = true
                val matches =
                    results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                val scores =
                    results?.getFloatArray(SpeechRecognizer.CONFIDENCE_SCORES)
                val transcript = matches?.firstOrNull() ?: ""
                val conf =
                    if (scores != null && scores.isNotEmpty() && scores[0] >= 0f) {
                        scores[0].toDouble()
                    } else if (transcript.isNotEmpty()) {
                        0.75
                    } else {
                        0.0
                    }
                recognizer.destroy()
                activeRecognizer = null
                result.success(
                    mapOf(
                        "transcript" to transcript,
                        "confidence" to conf,
                        "locale" to localeTag,
                    ),
                )
            }

            override fun onPartialResults(partialResults: Bundle?) {}
            override fun onEvent(eventType: Int, params: Bundle?) {}
        })

        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(
                RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                RecognizerIntent.LANGUAGE_MODEL_FREE_FORM,
            )
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, Locale.forLanguageTag(localeTag).toLanguageTag())
            putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, preferOffline)
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
        }
        recognizer.startListening(intent)
    }
}

private class ByteArrayDataSource(private val bytes: ByteArray) : MediaDataSource() {
    override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
        if (position >= bytes.size) return -1
        val count = minOf(size, bytes.size - position.toInt())
        System.arraycopy(bytes, position.toInt(), buffer, offset, count)
        return count
    }

    override fun getSize(): Long = bytes.size.toLong()

    override fun close() = Unit
}
