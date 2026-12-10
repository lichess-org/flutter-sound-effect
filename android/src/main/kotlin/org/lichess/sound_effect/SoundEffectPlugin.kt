package org.lichess.sound_effect

import android.media.AudioAttributes
import android.media.SoundPool

import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner

import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.embedding.engine.plugins.lifecycle.FlutterLifecycleAdapter
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import io.flutter.plugin.common.StandardMethodCodec

class SoundEffectPlugin: FlutterPlugin, MethodCallHandler, SoundPool.OnLoadCompleteListener,
    ActivityAware, DefaultLifecycleObserver {
  companion object {
    private const val CHANNEL_NAME = "org.lichess/sound_effect"
  }

  private lateinit var channel : MethodChannel
  private lateinit var binding: FlutterPlugin.FlutterPluginBinding

  private var soundPool: SoundPool? = null
  private var lifecycle: Lifecycle? = null

  // Method calls run on a background task queue, while engine detachment, SoundPool
  // callbacks and lifecycle events run on the platform thread. This lock guards
  // soundPool, the maps and isDetached across those threads.
  private val lock = Any()
  private var isDetached = false

  // Map of audio IDs to SoundPool sample IDs
  private val audioMap = HashMap<String, Int>()

  // Reverse Map of SoundPool sample IDs to audio IDs
  private val soundMap = HashMap<Int, String>()

  override fun onAttachedToEngine(flutterPluginBinding: FlutterPlugin.FlutterPluginBinding) {
    val taskQueue =
      flutterPluginBinding.binaryMessenger.makeBackgroundTaskQueue()
    channel = MethodChannel(flutterPluginBinding.binaryMessenger, CHANNEL_NAME, StandardMethodCodec.INSTANCE, taskQueue)
    binding = flutterPluginBinding
    channel.setMethodCallHandler(this)
  }

  override fun onMethodCall(call: MethodCall, result: Result) {
    synchronized(lock) {
      if (isDetached) {
        result.error("Detached from engine", null, null)
        return
      }
      handleMethodCall(call, result)
    }
  }

  private fun handleMethodCall(call: MethodCall, result: Result) {
    when (call.method) {
      "init" -> {
        if (soundPool !== null) {
          result.error("Already initialized", null, null)
          return
        }
        val maxStreams = call.argument<Int>("maxStreams") ?: 1
        soundPool = SoundPool.Builder()
                .setMaxStreams(maxStreams)
                .setAudioAttributes(
                  AudioAttributes.Builder()
                  .setUsage(AudioAttributes.USAGE_GAME)
                  .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                  .build()
                )
                .build()

        soundPool?.setOnLoadCompleteListener(this)

        result.success(null)
      }
      "load" -> {
        val audioId = call.argument<String>("soundId")
        val path = call.argument<String>("path")

        if (audioId === null) {
          result.error("Must supply a soundId", null, null)
          return
        }
        if (path === null) {
          result.error("Must supply a path", null, null)
          return
        }

        try {
          val assetPath = binding.flutterAssets.getAssetFilePathBySubpath(path)
          // SoundPool duplicates the file descriptor, so we must close ours once loaded.
          val sampleId = binding.applicationContext.assets.openFd(assetPath).use { afd ->
            soundPool!!.load(afd, 1)
          }
          audioMap[audioId] = sampleId
          soundMap[sampleId] = audioId
          result.success(null)
        } catch (e: Exception) {
          result.error("Failed to load sound", e.message, null)
        }
      }
      "play" -> {
        val audioId = call.argument<String>("soundId")
        val volume = call.argument<Double>("volume")?.toFloat() ?: 1f

        if (audioId === null) {
          result.error("Must supply a soundId", null, null)
          return
        }

        val audio = audioMap[audioId]

        if (audio === null) {
          result.error("Sound not loaded", null, null)
          return
        }

        soundPool?.play(audio, volume, volume, 1, 0, 1f)

        result.success(null)
      }
      "release" -> {
        releaseSoundPool()
        result.success(null)
      }
      else -> result.notImplemented()
    }
  }

  // Must be called while holding [lock].
  private fun releaseSoundPool() {
    soundPool?.release()
    soundPool = null
    audioMap.clear()
    soundMap.clear()
  }

  override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    channel.setMethodCallHandler(null)
    // Waits for any in-flight method call to finish, then prevents later ones
    // (such as a pending init) from creating a SoundPool that would never be released.
    synchronized(lock) {
      isDetached = true
      releaseSoundPool()
    }
  }

  override fun onLoadComplete(soundPool: SoundPool, sampleId: Int, status: Int) {
    val audioId = synchronized(lock) { soundMap[sampleId] } ?: return
    if (status == 0) {
      channel.invokeMethod("onLoadComplete", hashMapOf("soundId" to audioId))
    } else {
      channel.invokeMethod("onLoadError", hashMapOf("soundId" to audioId, "error" to status))
    }
  }

  // ActivityAware

  override fun onAttachedToActivity(binding: ActivityPluginBinding) {
    lifecycle = FlutterLifecycleAdapter.getActivityLifecycle(binding)
    lifecycle?.addObserver(this)
  }

  override fun onDetachedFromActivityForConfigChanges() {
    lifecycle?.removeObserver(this)
    lifecycle = null
  }

  override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
    lifecycle = FlutterLifecycleAdapter.getActivityLifecycle(binding)
    lifecycle?.addObserver(this)
  }

  override fun onDetachedFromActivity() {
    lifecycle?.removeObserver(this)
    lifecycle = null
  }

  // DefaultLifecycleObserver — pause/resume audio when app is backgrounded/foregrounded

  override fun onStop(owner: LifecycleOwner) {
    synchronized(lock) { soundPool?.autoPause() }
  }

  override fun onStart(owner: LifecycleOwner) {
    synchronized(lock) { soundPool?.autoResume() }
  }
}
