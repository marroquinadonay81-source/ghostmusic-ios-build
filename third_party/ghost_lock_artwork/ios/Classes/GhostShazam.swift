// ¿Qué está sonando? Escucha unos segundos con el micrófono y reconoce la
// canción con ShazamKit, el servicio de Apple. Código propio de GhostMusic.

import AVFoundation
import Flutter
import ShazamKit
import UIKit

final class GhostShazam: NSObject, SHSessionDelegate {
  static let shared = GhostShazam()

  /// Si en este tiempo no la encuentra, ya no la va a encontrar.
  private static let limit: TimeInterval = 20

  private var channel: FlutterMethodChannel?
  private var pending: FlutterResult?
  private var session: SHSession?
  private var engine: AVAudioEngine?
  private var timeout: DispatchWorkItem?
  private var attempt = 0
  private var category: AVAudioSession.Category = .playback
  private var mode: AVAudioSession.Mode = .default
  private var options: AVAudioSession.CategoryOptions = []

  func attach(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "ghost_music/shazam", binaryMessenger: messenger)
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "listen":
        self?.listen(result)
      case "stop":
        self?.finish(["status": "stopped"])
        result(nil)
      case "openSettings":
        if let url = URL(string: UIApplication.openSettingsURLString) {
          UIApplication.shared.open(url)
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func listen(_ result: @escaping FlutterResult) {
    finish(["status": "stopped"])
    pending = result
    attempt += 1
    waitForScreen(attempt, tries: 30)
  }

  /// Desde el Centro de Control la app viene abriéndose: iOS no presta el
  /// micrófono hasta que está en pantalla.
  private func waitForScreen(_ id: Int, tries: Int) {
    guard id == attempt, pending != nil else { return }
    if UIApplication.shared.applicationState != .active && tries > 0 {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
        self?.waitForScreen(id, tries: tries - 1)
      }
      return
    }
    AVAudioSession.sharedInstance().requestRecordPermission { [weak self] granted in
      DispatchQueue.main.async {
        guard let self = self, id == self.attempt, self.pending != nil else { return }
        if granted { self.start() } else { self.finish(["status": "denied"]) }
      }
    }
  }

  private func start() {
    let audio = AVAudioSession.sharedInstance()
    category = audio.category
    mode = audio.mode
    options = audio.categoryOptions
    do {
      // Sin cortar lo que suena en otra app: puede ser justo lo que se busca.
      try audio.setCategory(
        .playAndRecord, mode: .default,
        options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
      try audio.setActive(true)
    } catch {
      try? audio.setCategory(category, mode: mode, options: options)
      finish(["status": "error"])
      return
    }
    let engine = AVAudioEngine()
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    self.engine = engine
    guard format.sampleRate > 0, format.channelCount > 0 else {
      finish(["status": "error"])
      return
    }
    let session = SHSession()
    session.delegate = self
    self.session = session
    var lastLevel: TimeInterval = 0
    input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, time in
      session.matchStreamingBuffer(buffer, at: time)
      let now = CACurrentMediaTime()
      if now - lastLevel < 0.08 { return }
      lastLevel = now
      let level = GhostShazam.level(buffer)
      DispatchQueue.main.async {
        guard let self = self, self.pending != nil else { return }
        self.channel?.invokeMethod("level", arguments: level)
      }
    }
    engine.prepare()
    do {
      try engine.start()
    } catch {
      finish(["status": "error"])
      return
    }
    let work = DispatchWorkItem { [weak self] in self?.finish(["status": "none"]) }
    timeout = work
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.limit, execute: work)
  }

  /// Volumen de lo que entra, de 0 a 1.
  private static func level(_ buffer: AVAudioPCMBuffer) -> Double {
    guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
    var sum: Float = 0
    var count: Float = 0
    for i in stride(from: 0, to: Int(buffer.frameLength), by: 8) {
      sum += samples[i] * samples[i]
      count += 1
    }
    let decibels = 20 * log10(max(0.000_01, (sum / count).squareRoot()))
    return Double(max(0, min(1, (decibels + 55) / 45)))
  }

  func session(_ session: SHSession, didFind match: SHMatch) {
    guard let item = match.mediaItems.first else { return }
    let found: [String: Any] = [
      "status": "found",
      "title": item.title ?? "",
      "artist": item.artist ?? "",
      "artwork": item.artworkURL?.absoluteString ?? "",
    ]
    DispatchQueue.main.async {
      guard session === self.session else { return }
      self.finish(found)
    }
  }

  func session(
    _ session: SHSession, didNotFindMatchFor signature: SHSignature, error: Error?
  ) {
    // Sin error solo quiere decir que todavía no: sigue escuchando.
    guard let error = error as NSError? else { return }
    let text = error.localizedDescription + " \(error.userInfo)"
    let status = text.contains("App Service") ? "service" : "offline"
    DispatchQueue.main.async {
      guard session === self.session else { return }
      self.finish(["status": status, "detail": "\(error.domain) \(error.code)"])
    }
  }

  private func finish(_ answer: [String: Any]) {
    timeout?.cancel()
    timeout = nil
    session?.delegate = nil
    session = nil
    if let engine = engine {
      engine.inputNode.removeTap(onBus: 0)
      engine.stop()
      self.engine = nil
      // Se suelta el micrófono y el sonido queda como estaba.
      let audio = AVAudioSession.sharedInstance()
      try? audio.setActive(false, options: .notifyOthersOnDeactivation)
      try? audio.setCategory(category, mode: mode, options: options)
    }
    let result = pending
    pending = nil
    result?(answer)
  }
}
