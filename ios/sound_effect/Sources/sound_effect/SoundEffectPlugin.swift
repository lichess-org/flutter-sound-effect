import Flutter
import UIKit
import AVFoundation

public class SoundEffectPlugin: NSObject, FlutterPlugin {

  private var maxConcurrentSounds = 1
  private var audioMap = [String : [AVAudioPlayer]]()
  private var soundUrls = [String : URL]()
  // Method calls run on a background task queue and notifications on other threads.
  private let lock = NSLock()
  private var registrar: FlutterPluginRegistrar? = nil
  private var isSessionActive = false

  public static func register(with registrar: FlutterPluginRegistrar) {
    let taskQueue = registrar.messenger().makeBackgroundTaskQueue?()
    let channel = FlutterMethodChannel(
        name: "org.lichess/sound_effect",
        binaryMessenger: registrar.messenger(),
        codec: FlutterStandardMethodCodec.sharedInstance(),
        taskQueue: taskQueue)
    let instance = SoundEffectPlugin()
    registrar.addMethodCallDelegate(instance, channel: channel)
    instance.registrar = registrar

    NotificationCenter.default.addObserver(
        instance,
        selector: #selector(appDidEnterBackground),
        name: UIApplication.didEnterBackgroundNotification,
        object: nil)
    NotificationCenter.default.addObserver(
        instance,
        selector: #selector(appWillEnterForeground),
        name: UIApplication.willEnterForegroundNotification,
        object: nil)
    NotificationCenter.default.addObserver(
        instance,
        selector: #selector(mediaServicesWereReset),
        name: AVAudioSession.mediaServicesWereResetNotification,
        object: AVAudioSession.sharedInstance())
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
  }

  @objc private func appDidEnterBackground() {
    guard isSessionActive else { return }
    try? AVAudioSession.sharedInstance().setActive(false,
        options: .notifyOthersOnDeactivation)
  }

  @objc private func appWillEnterForeground() {
    guard isSessionActive else { return }
    // The reset notification may arrive after this one, so check here too.
    restoreSessionIfReset()
    do {
      try AVAudioSession.sharedInstance().setActive(true)
    } catch let error as NSError {
      print("Failed to activate the audio session: \(error.localizedDescription)")
    }
  }

  // A reset discards the session settings and invalidates existing players:
  // https://developer.apple.com/library/archive/qa/qa1749/_index.html
  @objc private func mediaServicesWereReset() {
    lock.lock()
    defer { lock.unlock() }
    // Sounds can be loaded and played even if "init" failed to activate the
    // session, so their players must be recreated in that case too.
    guard isSessionActive || !soundUrls.isEmpty else { return }
    restoreSessionIfReset()
    for (audioId, url) in soundUrls {
      var players = [AVAudioPlayer]()
      do {
        for _ in 0..<maxConcurrentSounds {
          let player = try AVAudioPlayer(contentsOf: url)
          player.prepareToPlay()
          players.append(player)
        }
      } catch let error as NSError {
        print("Failed to reload sound \(audioId): \(error.localizedDescription)")
      }
      // Without players, remove the entry so that "play" reports an error.
      audioMap[audioId] = players.isEmpty ? nil : players
    }
  }

  // A media services reset puts the session back to the default category, which
  // stops other apps' audio. Any other category was set by the host app or
  // another plugin, so leave it alone.
  private func restoreSessionIfReset() {
    guard AVAudioSession.sharedInstance().category == .soloAmbient else { return }
    do {
      try configureSession()
    } catch let error as NSError {
      print("Failed to restore the audio session: \(error.localizedDescription)")
    }
  }

  private func configureSession() throws {
    let session = AVAudioSession.sharedInstance()
    try session.setCategory(.ambient, mode: .default, options: [])
    try session.setPreferredIOBufferDuration(0.005)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "init":
        let args = call.arguments as! [String: Any]
        maxConcurrentSounds = (args["maxStreams"] as? Int) ?? 1
        do {
            try configureSession()
            try AVAudioSession.sharedInstance().setActive(true)
            isSessionActive = true
        } catch let error as NSError {
            print("Failed to set the audio session: \(error.localizedDescription)")
        }
        result(nil)
    case "load":
        let args = call.arguments as! [String: Any]
        guard let audioId = args["soundId"] as? String else {
            result(FlutterError(code: "INVALID_ARGUMENT",
                                message: "Invalid soundId",
                                details: "Expect a 'soundId' String" ))
            return
        }

        guard let path = args["path"] as? String else {
            result(FlutterError(code: "INVALID_ARGUMENT",
                                message: "Invalid path",
                                details: "Expect a 'path' String" ))
            return
        }

        var player: AVAudioPlayer
        let resourceKey = registrar?.lookupKey(forAsset: path)
        let fullPath = Bundle.main.path(forResource: resourceKey, ofType: nil)!
        let pathUrl = URL(fileURLWithPath: fullPath)

        lock.lock()
        defer { lock.unlock() }
        do {
            for i in 0..<maxConcurrentSounds {
                player = try AVAudioPlayer(contentsOf: pathUrl)
                player.prepareToPlay()
                if audioMap[audioId] == nil {
                    audioMap[audioId] = [player]
                } else if audioMap[audioId]!.count <= i {
                    audioMap[audioId]!.append(player)
                } else {
                    break
                }
            }
        } catch {
            result(FlutterError(code: "LOAD_ERROR",
                                message: "Failed to load audio file",
                                details: nil ))
            return
        }
        soundUrls[audioId] = pathUrl

        result(nil)
    case "play":
        let args = call.arguments as! [String: Any]
        guard let audioId = args["soundId"] as? String else {
            result(FlutterError(code: "INVALID_ARGUMENT",
                                message: "Invalid soundId",
                                details: "Expect a 'soundId' String" ))
            return
        }

        lock.lock()
        let loadedPlayers = audioMap[audioId]
        lock.unlock()
        guard let players = loadedPlayers else {
            result(FlutterError(code: "PLAY_ERROR",
                                message: "Invalid soundId",
                                details: "No audio player found for soundId: \(audioId)" ))
            return
        }

        let volume = args["volume"] as? Double ?? 1.0

        for player in players {
            if !player.isPlaying {
                player.volume = Float(volume)
                player.play()
                break
            }
        }

        result(nil)
    case "release":
        lock.lock()
        audioMap.removeAll()
        soundUrls.removeAll()
        lock.unlock()
        isSessionActive = false
        try? AVAudioSession.sharedInstance().setActive(false,
            options: .notifyOthersOnDeactivation)
        result(nil)
    default:
        result(FlutterMethodNotImplemented)
    }
  }
}
