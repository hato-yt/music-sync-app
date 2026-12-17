package com.example.music_sync_player

import android.os.Handler
import android.os.Looper
import android.util.Log
import com.ryanheise.audioservice.AudioServiceActivity
import com.yausername.youtubedl_android.YoutubeDL
import com.yausername.youtubedl_android.YoutubeDLRequest
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Main activity. It extends AudioServiceActivity so just_audio_background can
 * keep playback alive while the app is in the background.
 *
 * It also exposes a small `music_sync/ytdlp` channel for `ytsearch`. The
 * ytdlp_flutter plugin intentionally adds `--no-playlist` to getVideoInfo, so
 * it cannot return an ytsearch playlist. This channel runs the same bundled
 * youtubedl-android engine without that flag.
 */
class MainActivity : AudioServiceActivity() {
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    @Volatile
    private var engineReady = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "music_sync/ytdlp",
        ).setMethodCallHandler { call, result ->
            if (call.method != "search") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val query = call.argument<String>("query")?.trim().orEmpty()
            val limit = call.argument<Int>("limit") ?: 10
            if (query.isEmpty()) {
                result.success(emptyList<Map<String, Any?>>())
                return@setMethodCallHandler
            }
            // 1回だけsuccess/errorを返せるようにする。Flutterエンジン再生成後などに
            // 二重応答するとメインスレッド上でIllegalStateExceptionが投げられ、
            // プロセスごと落ちるためその事故を防ぐ。
            val replied = AtomicBoolean(false)
            fun replyOnce(reply: () -> Unit) {
                if (replied.compareAndSet(false, true)) {
                    mainHandler.post(reply)
                }
            }
            executor.execute {
                try {
                    ensureEngine()
                    val request = YoutubeDLRequest("ytsearch$limit:$query").apply {
                        addOption("--dump-single-json")
                        addOption("--flat-playlist")
                        addOption("--no-warnings")
                        addOption("--no-progress")
                        addOption("--socket-timeout", "30")
                    }
                    val response = YoutubeDL.getInstance().execute(request)
                    val entries = JSONObject(response.out).optJSONArray("entries")
                    val results = ArrayList<Map<String, Any?>>()
                    if (entries != null) {
                        for (index in 0 until entries.length()) {
                            val entry = entries.optJSONObject(index) ?: continue
                            val id = entry.optString("id", "")
                            if (id.isBlank()) {
                                continue
                            }
                            val uploader = when {
                                entry.has("uploader") -> entry.optString("uploader")
                                entry.has("channel") -> entry.optString("channel")
                                else -> null
                            }
                            results.add(
                                mapOf(
                                    "id" to id,
                                    "title" to entry.optString("title", id),
                                    "uploader" to uploader,
                                    "duration" to if (entry.has("duration")) {
                                        entry.optDouble("duration")
                                    } else {
                                        null
                                    },
                                    "thumbnail" to if (entry.has("thumbnail")) {
                                        entry.optString("thumbnail")
                                    } else {
                                        "https://i.ytimg.com/vi/$id/mqdefault.jpg"
                                    },
                                ),
                            )
                        }
                    }
                    replyOnce { result.success(results) }
                } catch (error: Throwable) {
                    // Error系(ExceptionInInitializerError等)はcatch(Exception)を
                    // すり抜けてプロセスを落とす実績があるためThrowableで受け、
                    // Dart側へエラーとして返す。
                    Log.e(TAG, "ytsearch failed", error)
                    replyOnce {
                        result.error(
                            "YTDLP_ERROR",
                            error.message ?: error.javaClass.simpleName,
                            null,
                        )
                    }
                }
            }
        }
    }

    @Synchronized
    private fun ensureEngine() {
        if (engineReady) {
            return
        }
        YoutubeDL.getInstance().init(applicationContext)
        engineReady = true
    }

    companion object {
        private const val TAG = "MusicSyncYtdlp"
    }
}
