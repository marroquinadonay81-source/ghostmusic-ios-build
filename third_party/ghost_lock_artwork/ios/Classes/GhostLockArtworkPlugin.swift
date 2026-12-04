import AVFoundation
import Flutter
import MediaPlayer
import MediaToolbox
import ObjectiveC
import UIKit
import UserNotifications

/// Portada animada (Apple Music) en la pantalla de bloqueo del iPhone.
///
/// audio_service escribe la info de "qué está sonando" cada vez que cambia
/// algo. Para no pelear con eso, se intercepta el setter de nowPlayingInfo y
/// se le agregan las llaves de portada animada que tengamos listas.
public class GhostLockArtworkPlugin: NSObject, FlutterPlugin {
  static var extraInfo: [String: Any] = [:]
  static var extraKeys: Set<String> = []
  static var animatedInfo: [String: Any] = [:]
  static var staticInfo: [String: Any] = [:]
  private static var swizzled = false
  private var generation = 0
  private var staticGeneration = 0

  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "ghost_music/lock_artwork",
      binaryMessenger: registrar.messenger()
    )
    let instance = GhostLockArtworkPlugin()
    registrar.addMethodCallDelegate(instance, channel: channel)
    swizzleNowPlayingSetter()
    GhostEq.installSwizzles()
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "isSupported":
      if #available(iOS 26.0, *) {
        result(!MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys.isEmpty)
      } else {
        result(false)
      }
    case "silenceBounds":
      guard let args = call.arguments as? [String: Any],
            let path = args["path"] as? String
      else {
        result(nil)
        return
      }
      DispatchQueue.global(qos: .utility).async {
        let bounds = Self.silenceBounds(path)
        DispatchQueue.main.async { result(bounds) }
      }
    case "probeAudio":
      guard let args = call.arguments as? [String: Any],
            let path = args["path"] as? String
      else {
        result(nil)
        return
      }
      DispatchQueue.global(qos: .utility).async {
        let info = Self.probeAudio(path)
        DispatchQueue.main.async { result(info) }
      }
    case "clear":
      generation += 1
      Self.animatedInfo = [:]
      Self.applyMerged()
      result(true)
    case "clearStatic":
      staticGeneration += 1
      Self.staticInfo = [:]
      Self.applyMerged()
      result(true)
    case "setStatic":
      guard let args = call.arguments as? [String: Any],
            let urls = args["urls"] as? [String], !urls.isEmpty
      else {
        result(false)
        return
      }
      staticGeneration += 1
      let current = staticGeneration
      Task {
        let image = await Self.bestCover(urls)
        await MainActor.run {
          guard current == self.staticGeneration, let image else { return }
          Self.staticInfo = [
            MPMediaItemPropertyArtwork: MPMediaItemArtwork(
              boundsSize: image.size,
              requestHandler: { _ in image }
            ),
          ]
          Self.applyMerged()
        }
      }
      result(true)
    case "set":
      guard let args = call.arguments as? [String: Any] else {
        result(false)
        return
      }
      generation += 1
      let current = generation
      if #available(iOS 26.0, *) {
        Task {
          let info = await Self.buildArtwork(args)
          await MainActor.run {
            if current == self.generation {
              Self.animatedInfo = info
              Self.applyMerged()
            }
          }
        }
        result(true)
      } else {
        result(false)
      }
    case "prefetch":
      guard let args = call.arguments as? [String: Any] else {
        result(false)
        return
      }
      let id = (args["id"] as? String) ?? UUID().uuidString
      let keep = (args["keep"] as? Bool) ?? true
      Task {
        var ok = false
        for key in ["tall", "square"] {
          guard let text = args[key] as? String, let remote = URL(string: text) else { continue }
          if await Self.download(remote, name: "\(id)-\(key)", keep: keep) != nil { ok = true }
        }
        let done = ok
        await MainActor.run { result(done) }
      }
    case "systemProxy":
      result(Self.systemProxy())
    case "makeShareStill":
      guard let args = call.arguments as? [String: Any],
            let imagePath = args["image"] as? String,
            let audioPath = args["audio"] as? String,
            let outPath = args["out"] as? String
      else {
        result(nil)
        return
      }
      let startMs = (args["startMs"] as? NSNumber)?.intValue ?? 0
      let durationMs = (args["durationMs"] as? NSNumber)?.intValue ?? 30000
      Self.makeShareStill(
        imagePath: imagePath,
        audioPath: audioPath,
        outPath: outPath,
        startMs: startMs,
        durationMs: durationMs
      ) { ok in
        DispatchQueue.main.async { result(ok ? outPath : nil) }
      }
    case "setEq":
      // Ecualizador de GhostMusic para iPhone (10 bandas + preamp + 3D).
      let args = call.arguments as? [String: Any] ?? [:]
      let gains = (args["gains"] as? [NSNumber])?.map { $0.floatValue } ?? []
      GhostEq.update(
        enabled: (args["enabled"] as? Bool) ?? false,
        gains: gains,
        preampDb: (args["preamp"] as? NSNumber)?.floatValue ?? 0,
        spatial: (args["spatial"] as? NSNumber)?.floatValue ?? 0
      )
      result(nil)
    case "downloadsUpdate":
      // Descargas: seguir un rato en segundo plano y avisar en notificaciones.
      let args = call.arguments as? [String: Any] ?? [:]
      GhostDownloadsBridge.shared.update(
        title: args["title"] as? String ?? "Descargando música",
        text: args["text"] as? String ?? ""
      )
      result(nil)
    case "downloadsFinish":
      let args = call.arguments as? [String: Any] ?? [:]
      GhostDownloadsBridge.shared.finish(
        title: args["title"] as? String,
        text: args["text"] as? String ?? ""
      )
      result(nil)
    case "setKaraoke":
      // Karaoke en iPhone: quita la voz del centro de la canción.
      let args = call.arguments as? [String: Any] ?? [:]
      GhostEq.setKaraoke((args["enabled"] as? Bool) ?? false)
      result(nil)
    case "makeShareCanvas":
      guard let args = call.arguments as? [String: Any],
            let overlayPath = args["overlay"] as? String,
            let videoText = args["video"] as? String,
            let audioPath = args["audio"] as? String,
            let outPath = args["out"] as? String
      else {
        result(nil)
        return
      }
      // El video llega ya bajado al teléfono (ruta) o, si no, como enlace.
      let videoURL: URL
      if videoText.hasPrefix("/") {
        videoURL = URL(fileURLWithPath: videoText)
      } else if let remote = URL(string: videoText) {
        videoURL = remote
      } else {
        result(nil)
        return
      }
      func ms(_ key: String, _ fallback: Int) -> Int {
        (args[key] as? NSNumber)?.intValue ?? fallback
      }
      Self.makeShareCanvas(
        overlayPath: overlayPath,
        videoURL: videoURL,
        videoHeaders: args["videoHeaders"] as? [String: String] ?? [:],
        clipStartMs: ms("clipStartMs", 0),
        clipLengthMs: ms("clipLengthMs", 10000),
        audioPath: audioPath,
        audioStartMs: ms("audioStartMs", 0),
        durationMs: ms("durationMs", 15000),
        outPath: outPath
      ) { ok in
        DispatchQueue.main.async { result(ok ? outPath : nil) }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - Now playing

  static func applyMerged() {
    let center = MPNowPlayingInfoCenter.default()
    var current = center.nowPlayingInfo ?? [:]
    for key in extraKeys { current.removeValue(forKey: key) }
    extraInfo = staticInfo.merging(animatedInfo) { _, new in new }
    extraKeys = Set(extraInfo.keys)
    // Si audio_service todavía no publicó nada, las llaves se agregan solas
    // en su próxima actualización (ver ghost_setNowPlayingInfo).
    if center.nowPlayingInfo != nil {
      center.nowPlayingInfo = current
    }
  }

  // MARK: - Saltar silencios

  /// Busca dónde empieza y termina el sonido (por encima de -45 dB) y todos
  /// los huecos de silencio largos (15 s o más) en el archivo entero. Antes
  /// solo miraba los últimos 40 s, así que una canción de 3 min con 4 min de
  /// silencio al final nunca se saltaba.
  static func silenceBounds(_ path: String) -> [String: Any]? {
    let url = URL(fileURLWithPath: path)
    guard let file = try? AVAudioFile(forReading: url) else { return nil }
    let format = file.processingFormat
    let rate = format.sampleRate
    let total = file.length
    if total <= 0 || rate <= 0 { return nil }
    let threshold: Float = 0.0056 // ~ -45 dBFS
    let chunk: AVAudioFrameCount = AVAudioFrameCount(rate * 0.05) // 50 ms
    let window = AVAudioFramePosition(rate * 40)
    let second = AVAudioFramePosition(rate)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return nil }

    func level(at position: AVAudioFramePosition) -> Float? {
      file.framePosition = max(0, min(position, total - 1))
      buffer.frameLength = 0
      do { try file.read(into: buffer, frameCount: chunk) } catch { return nil }
      guard let data = buffer.floatChannelData else { return nil }
      let frames = Int(buffer.frameLength)
      if frames == 0 { return nil }
      var peak: Float = 0
      for ch in 0..<Int(format.channelCount) {
        let samples = data[ch]
        var i = 0
        while i < frames {
          let v = abs(samples[i])
          if v > peak { peak = v }
          i += 4
        }
      }
      return peak
    }

    func ms(_ frames: AVAudioFramePosition) -> Int { Int(Double(frames) / rate * 1000) }

    // Inicio: primer sonido dentro de los primeros 40 s (paso de 50 ms).
    var start: AVAudioFramePosition = 0
    var pos: AVAudioFramePosition = 0
    while pos < min(window, total) {
      guard let l = level(at: pos) else { break }
      if l > threshold { start = pos; break }
      pos += AVAudioFramePosition(chunk)
      start = pos
    }

    // Archivo completo, una muestra por segundo: huecos de silencio largos.
    var gaps: [[Int]] = []
    var lastSound: AVAudioFramePosition = start
    var silentFrom: AVAudioFramePosition? = nil
    pos = start
    while pos < total {
      let l = level(at: pos) ?? 0
      if l > threshold {
        if let from = silentFrom, pos - from >= second * 15 {
          gaps.append([ms(from), ms(pos)])
        }
        silentFrom = nil
        lastSound = pos
      } else if silentFrom == nil {
        silentFrom = pos
      }
      pos += second
    }
    if let from = silentFrom, total - from >= second * 15 {
      gaps.append([ms(from), ms(total)])
    }

    // Final: afina el último sonido con paso de 50 ms.
    var end: AVAudioFramePosition = min(total, lastSound + second)
    pos = end
    let limit = max(start, lastSound - AVAudioFramePosition(chunk))
    while pos > limit {
      guard let l = level(at: pos) else { break }
      if l > threshold { end = min(total, pos + AVAudioFramePosition(chunk)); break }
      end = pos
      pos -= AVAudioFramePosition(chunk)
    }
    if end <= start { return nil }
    return [
      "startMs": ms(start),
      "endMs": ms(end),
      "durationMs": ms(total),
      "gaps": gaps,
    ]
  }

  /// Revisa que el iPhone sí pueda decodificar un archivo (se usa con las
  /// descargas en Opus). Devuelve la duración o nil si no sirve.
  static func probeAudio(_ path: String) -> [String: Any]? {
    let url = URL(fileURLWithPath: path)
    guard let file = try? AVAudioFile(forReading: url) else { return nil }
    let total = file.length
    let rate = file.processingFormat.sampleRate
    if total <= 0 || rate <= 0 { return nil }
    guard let buffer = AVAudioPCMBuffer(
      pcmFormat: file.processingFormat, frameCapacity: 4096
    ) else { return nil }
    for position in [AVAudioFramePosition(0), total / 2, max(0, total - 8192)] {
      file.framePosition = position
      do { try file.read(into: buffer, frameCount: 4096) } catch { return nil }
      if buffer.frameLength == 0 { return nil }
    }
    return ["durationMs": Int(Double(total) / rate * 1000)]
  }

  // MARK: - Portada fija en alta resolución

  /// Baja la primera portada nítida (>= 900 px) de la lista; si ninguna lo es,
  /// usa la más grande. Siempre recortada en cuadrado.
  static func bestCover(_ urls: [String]) async -> UIImage? {
    var best: UIImage?
    for text in urls {
      guard let image = await loadImage(text) else { continue }
      let side = min(image.size.width * image.scale, image.size.height * image.scale)
      let bestSide = best.map { min($0.size.width * $0.scale, $0.size.height * $0.scale) } ?? 0
      if side > bestSide { best = image }
      if side >= 900 { break }
    }
    guard let found = best else { return nil }
    let side = min(found.size.width * found.scale, found.size.height * found.scale)
    if side < 300 { return nil }
    return squareCrop(found)
  }

  private static func loadImage(_ text: String) async -> UIImage? {
    if text.hasPrefix("/") || text.hasPrefix("file:") {
      let path = text.hasPrefix("file:") ? (URL(string: text)?.path ?? text) : text
      guard let data = FileManager.default.contents(atPath: path) else { return nil }
      return UIImage(data: data)
    }
    guard let url = URL(string: text) else { return nil }
    var request = URLRequest(url: url)
    request.timeoutInterval = 8
    do {
      let (data, response) = try await URLSession.shared.data(for: request)
      if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
        return nil
      }
      return UIImage(data: data)
    } catch {
      return nil
    }
  }

  private static func squareCrop(_ image: UIImage) -> UIImage {
    guard let cg = image.cgImage else { return image }
    let width = cg.width, height = cg.height
    if width == height { return image }
    let side = min(width, height)
    let rect = CGRect(x: (width - side) / 2, y: (height - side) / 2, width: side, height: side)
    guard let cropped = cg.cropping(to: rect) else { return image }
    return UIImage(cgImage: cropped, scale: 1, orientation: image.imageOrientation)
  }

  private static func swizzleNowPlayingSetter() {
    guard !swizzled else { return }
    swizzled = true
    let cls: AnyClass = MPNowPlayingInfoCenter.self
    let original = #selector(setter: MPNowPlayingInfoCenter.nowPlayingInfo)
    let replacement = #selector(MPNowPlayingInfoCenter.ghost_setNowPlayingInfo(_:))
    guard
      let originalMethod = class_getInstanceMethod(cls, original),
      let replacementMethod = class_getInstanceMethod(cls, replacement)
    else { return }
    method_exchangeImplementations(originalMethod, replacementMethod)
  }

  // MARK: - Assets

  @available(iOS 26.0, *)
  private static func buildArtwork(_ args: [String: Any]) async -> [String: Any] {
    let id = (args["id"] as? String) ?? UUID().uuidString
    let keep = (args["keep"] as? Bool) ?? false
    let supported = MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys
    var info: [String: Any] = [:]
    let variants: [(String, String, CGFloat)] = [
      ("tall", MPNowPlayingInfoProperty3x4AnimatedArtwork, 3.0 / 4.0),
      ("square", MPNowPlayingInfoProperty1x1AnimatedArtwork, 1.0),
    ]
    for (argKey, infoKey, ratio) in variants {
      guard supported.contains(infoKey),
            let text = args[argKey] as? String,
            let remote = URL(string: text),
            let local = await download(remote, name: "\(id)-\(argKey)", keep: keep),
            let preview = await firstFrame(local, ratio: ratio)
      else { continue }
      let artwork = MPMediaItemAnimatedArtwork(
        artworkID: "\(id)-\(argKey)",
        previewImageRequestHandler: { _ in preview },
        videoAssetFileURLRequestHandler: { _ in local }
      )
      info[infoKey] = artwork
    }
    return info
  }

  private static func cacheFolder() -> URL {
    let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    let folder = base.appendingPathComponent("ghost_lock_artwork", isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }

  private static func safeName(_ text: String) -> String {
    let allowed = CharacterSet.alphanumerics
    let scalars = text.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
    return String(String(scalars).suffix(80))
  }

  /// Portadas de canciones descargadas: no se borran nunca (sin internet
  /// siguen funcionando).
  private static func keepFolder() -> URL {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    let folder = base.appendingPathComponent("ghost_lock_artwork_keep", isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    var mutable = folder
    try? mutable.setResourceValues(values)
    return folder
  }

  private static func download(_ remote: URL, name: String, keep: Bool) async -> URL? {
    let file = safeName(name) + ".mp4"
    let kept = keepFolder().appendingPathComponent(file)
    let cached = cacheFolder().appendingPathComponent(file)
    let fm = FileManager.default
    if fm.fileExists(atPath: kept.path) { return kept }
    if fm.fileExists(atPath: cached.path) {
      if keep, (try? fm.moveItem(at: cached, to: kept)) != nil { return kept }
      return cached
    }
    let target = keep ? kept : cached
    do {
      var request = URLRequest(url: remote)
      request.timeoutInterval = 30
      let (temp, response) = try await URLSession.shared.download(for: request)
      if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
        return nil
      }
      try? fm.removeItem(at: target)
      try fm.moveItem(at: temp, to: target)
      if !keep { trimCache() }
      return target
    } catch {
      return nil
    }
  }

  /// Proxy configurado en el Wi-Fi del iPhone (redes de empresa).
  static func systemProxy() -> [String: Any] {
    var out: [String: Any] = [:]
    guard let unmanaged = CFNetworkCopySystemProxySettings(),
          let settings = unmanaged.takeRetainedValue() as? [String: Any]
    else { return out }
    func on(_ key: String) -> Bool { (settings[key] as? NSNumber)?.intValue == 1 }
    if on("HTTPSEnable"), let host = settings["HTTPSProxy"] as? String, !host.isEmpty {
      out["httpsHost"] = host
      out["httpsPort"] = (settings["HTTPSPort"] as? NSNumber)?.stringValue ?? ""
    }
    if on("HTTPEnable"), let host = settings["HTTPProxy"] as? String, !host.isEmpty {
      out["httpHost"] = host
      out["httpPort"] = (settings["HTTPPort"] as? NSNumber)?.stringValue ?? ""
    }
    if on("ProxyAutoConfigEnable"), let pac = settings["ProxyAutoConfigURLString"] as? String {
      out["pac"] = pac
    }
    if on("ProxyAutoDiscoveryEnable") { out["autoDiscovery"] = true }
    return out
  }

  /// Deja solo las últimas portadas para no llenar el teléfono.
  private static func trimCache() {
    let folder = cacheFolder()
    guard let files = try? FileManager.default.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: [.contentModificationDateKey]
    ) else { return }
    let sorted = files.sorted {
      let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
      let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
      return a > b
    }
    for file in sorted.dropFirst(12) { try? FileManager.default.removeItem(at: file) }
  }

  /// Primer cuadro del video (debe tener la proporción correcta o iOS ignora
  /// la portada animada).
  @available(iOS 16.0, *)
  private static func firstFrame(_ file: URL, ratio: CGFloat) async -> UIImage? {
    let asset = AVURLAsset(url: file)
    do {
      guard let track = try await asset.loadTracks(withMediaType: .video).first else {
        return nil
      }
      let natural = try await track.load(.naturalSize)
      let transform = try await track.load(.preferredTransform)
      let size = natural.applying(transform)
      let width = abs(size.width), height = abs(size.height)
      guard width > 0, height > 0 else { return nil }
      if abs(width / height - ratio) > 0.04 { return nil }
      let generator = AVAssetImageGenerator(asset: asset)
      generator.appliesPreferredTrackTransform = true
      generator.maximumSize = CGSize(width: 900, height: 1200)
      let (image, _) = try await generator.image(at: .zero)
      return UIImage(cgImage: image)
    } catch {
      return nil
    }
  }
}

extension MPNowPlayingInfoCenter {
  /// Después del intercambio, llamar a este método ejecuta el setter original.
  @objc func ghost_setNowPlayingInfo(_ info: [String: Any]?) {
    let extra = GhostLockArtworkPlugin.extraInfo
    guard var merged = info, !extra.isEmpty else {
      ghost_setNowPlayingInfo(info)
      return
    }
    for (key, value) in extra { merged[key] = value }
    ghost_setNowPlayingInfo(merged)
  }
}

// MARK: - Compartir como video (estilo Spotify)

extension GhostLockArtworkPlugin {
  /// Arma un .mp4 con la carátula quieta (la imagen que se comparte, con el
  /// sello de GhostMusic) y un pedazo de la canción. Se comparte como
  /// archivo, sin enlaces.
  static func makeShareStill(
    imagePath: String,
    audioPath: String,
    outPath: String,
    startMs: Int,
    durationMs: Int,
    completion: @escaping (Bool) -> Void
  ) {
    DispatchQueue.global(qos: .userInitiated).async {
      guard let image = UIImage(contentsOfFile: imagePath)?.cgImage else {
        NSLog("GhostShareStill: no se pudo leer la carátula")
        completion(false)
        return
      }
      let audioAsset = AVURLAsset(url: URL(fileURLWithPath: audioPath))
      guard let audioTrack = audioAsset.tracks(withMediaType: .audio).first else {
        NSLog("GhostShareStill: el audio no tiene pista")
        completion(false)
        return
      }
      let audioTotal = audioAsset.duration
      var duration = CMTime(value: CMTimeValue(max(durationMs, 3000)), timescale: 1000)
      var start = CMTime(value: CMTimeValue(max(startMs, 0)), timescale: 1000)
      if CMTimeCompare(duration, audioTotal) > 0 {
        duration = audioTotal
        start = .zero
      } else if CMTimeCompare(CMTimeAdd(start, duration), audioTotal) > 0 {
        start = CMTimeSubtract(audioTotal, duration)
      }

      // 1) Video mudo con la carátula quieta.
      let width = max(2, (image.width / 2) * 2)
      let height = max(2, (image.height / 2) * 2)
      let stillURL = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("ghost_still_\(UUID().uuidString).mp4")
      defer { try? FileManager.default.removeItem(at: stillURL) }
      guard writeStillVideo(
        image: image,
        width: width,
        height: height,
        seconds: CMTimeGetSeconds(duration),
        to: stillURL
      ) else {
        completion(false)
        return
      }
      let stillAsset = AVURLAsset(url: stillURL)
      guard let stillTrack = stillAsset.tracks(withMediaType: .video).first else {
        NSLog("GhostShareStill: el video de la carátula salió vacío")
        completion(false)
        return
      }

      // 2) Se le pone la canción encima.
      let composition = AVMutableComposition()
      guard
        let compVideo = composition.addMutableTrack(
          withMediaType: .video,
          preferredTrackID: kCMPersistentTrackID_Invalid
        ),
        let compAudio = composition.addMutableTrack(
          withMediaType: .audio,
          preferredTrackID: kCMPersistentTrackID_Invalid
        )
      else {
        completion(false)
        return
      }
      do {
        let videoLength = CMTimeMinimum(duration, stillAsset.duration)
        try compVideo.insertTimeRange(
          CMTimeRange(start: .zero, duration: videoLength),
          of: stillTrack,
          at: .zero
        )
        try compAudio.insertTimeRange(
          CMTimeRange(start: start, duration: duration),
          of: audioTrack,
          at: .zero
        )
      } catch {
        NSLog("GhostShareStill: no se pudo juntar: \(error)")
        completion(false)
        return
      }

      guard let export = AVAssetExportSession(
        asset: composition,
        presetName: AVAssetExportPresetHighestQuality
      ) else {
        completion(false)
        return
      }
      try? FileManager.default.removeItem(atPath: outPath)
      export.outputURL = URL(fileURLWithPath: outPath)
      export.outputFileType = .mp4
      export.shouldOptimizeForNetworkUse = true
      // El audio entra y sale suave.
      let params = AVMutableAudioMixInputParameters(track: compAudio)
      let fade = CMTime(value: 900, timescale: 1000)
      params.setVolumeRamp(
        fromStartVolume: 0,
        toEndVolume: 1,
        timeRange: CMTimeRange(start: .zero, duration: fade)
      )
      params.setVolumeRamp(
        fromStartVolume: 1,
        toEndVolume: 0,
        timeRange: CMTimeRange(start: CMTimeSubtract(duration, fade), duration: fade)
      )
      let mix = AVMutableAudioMix()
      mix.inputParameters = [params]
      export.audioMix = mix
      let done = DispatchSemaphore(value: 0)
      export.exportAsynchronously { done.signal() }
      done.wait()
      if export.status != .completed {
        NSLog("GhostShareStill: falló la exportación: \(String(describing: export.error))")
      }
      completion(export.status == .completed)
    }
  }

  /// Escribe un video H.264 sin sonido con la misma imagen todo el rato
  /// (un cuadro por segundo, que es lo que necesita una imagen quieta).
  static func writeStillVideo(
    image: CGImage,
    width: Int,
    height: Int,
    seconds: Double,
    to url: URL
  ) -> Bool {
    try? FileManager.default.removeItem(at: url)
    guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else {
      return false
    }
    let settings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: width,
      AVVideoHeightKey: height,
    ]
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
    input.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
        kCVPixelBufferWidthKey as String: width,
        kCVPixelBufferHeightKey as String: height,
      ]
    )
    guard writer.canAdd(input) else { return false }
    writer.add(input)
    guard writer.startWriting() else {
      NSLog("GhostShareStill: no arrancó el escritor: \(String(describing: writer.error))")
      return false
    }
    writer.startSession(atSourceTime: .zero)

    var created: CVPixelBuffer?
    let attrs = [
      kCVPixelBufferCGImageCompatibilityKey: true,
      kCVPixelBufferCGBitmapContextCompatibilityKey: true,
    ] as CFDictionary
    CVPixelBufferCreate(
      kCFAllocatorDefault,
      width,
      height,
      kCVPixelFormatType_32ARGB,
      attrs,
      &created
    )
    guard let buffer = created else { return false }
    CVPixelBufferLockBaseAddress(buffer, [])
    if let context = CGContext(
      data: CVPixelBufferGetBaseAddress(buffer),
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
      space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
    ) {
      let rect = CGRect(x: 0, y: 0, width: width, height: height)
      context.setFillColor(UIColor.black.cgColor)
      context.fill(rect)
      context.draw(image, in: rect)
    }
    CVPixelBufferUnlockBaseAddress(buffer, [])

    let total = max(1, Int(seconds.rounded(.up)))
    for second in 0...total {
      while !input.isReadyForMoreMediaData {
        Thread.sleep(forTimeInterval: 0.01)
      }
      let time = CMTime(value: CMTimeValue(second), timescale: 1)
      if !adaptor.append(buffer, withPresentationTime: time) {
        NSLog("GhostShareStill: no se pudo escribir el cuadro \(second)")
        break
      }
    }
    input.markAsFinished()
    writer.endSession(atSourceTime: CMTime(value: CMTimeValue(total), timescale: 1))
    let done = DispatchSemaphore(value: 0)
    writer.finishWriting { done.signal() }
    done.wait()
    return writer.status == .completed
  }
}

extension GhostLockArtworkPlugin {
  /// Como el "compartir" de Spotify: el pedacito del video musical
  /// repitiéndose detrás de la tarjeta (PNG con el fondo transparente) y la
  /// canción sonando. Sale un .mp4 del tamaño de la tarjeta (1080×1920 o
  /// 1080×1080).
  static func makeShareCanvas(
    overlayPath: String,
    videoURL: URL,
    videoHeaders: [String: String],
    clipStartMs: Int,
    clipLengthMs: Int,
    audioPath: String,
    audioStartMs: Int,
    durationMs: Int,
    outPath: String,
    completion: @escaping (Bool) -> Void
  ) {
    DispatchQueue.global(qos: .userInitiated).async {
      guard let overlay = UIImage(contentsOfFile: overlayPath)?.cgImage else {
        NSLog("GhostShareCanvas: no se pudo leer la tarjeta")
        completion(false)
        return
      }
      let render = CGSize(
        width: CGFloat(max(2, (overlay.width / 2) * 2)),
        height: CGFloat(max(2, (overlay.height / 2) * 2))
      )

      // El video musical directo de internet (solo se baja el pedacito).
      var options: [String: Any] = [:]
      if !videoHeaders.isEmpty {
        options["AVURLAssetHTTPHeaderFieldsKey"] = videoHeaders
      }
      let videoAsset = AVURLAsset(url: videoURL, options: options)
      let loaded = DispatchSemaphore(value: 0)
      videoAsset.loadValuesAsynchronously(forKeys: ["tracks", "duration"]) {
        loaded.signal()
      }
      if loaded.wait(timeout: .now() + 30) == .timedOut {
        NSLog("GhostShareCanvas: el video tardó demasiado")
        completion(false)
        return
      }
      var loadError: NSError?
      guard videoAsset.statusOfValue(forKey: "tracks", error: &loadError) == .loaded,
            let videoTrack = videoAsset.tracks(withMediaType: .video).first
      else {
        NSLog("GhostShareCanvas: el video no cargó: \(String(describing: loadError))")
        completion(false)
        return
      }

      let audioAsset = AVURLAsset(url: URL(fileURLWithPath: audioPath))
      guard let audioTrack = audioAsset.tracks(withMediaType: .audio).first else {
        NSLog("GhostShareCanvas: el audio no tiene pista")
        completion(false)
        return
      }

      // Tiempos.
      let audioTotal = audioAsset.duration
      var duration = CMTime(value: CMTimeValue(max(durationMs, 3000)), timescale: 1000)
      if CMTimeCompare(duration, audioTotal) > 0 { duration = audioTotal }
      var audioStart = CMTime(value: CMTimeValue(max(audioStartMs, 0)), timescale: 1000)
      if CMTimeCompare(CMTimeAdd(audioStart, duration), audioTotal) > 0 {
        audioStart = CMTimeMaximum(.zero, CMTimeSubtract(audioTotal, duration))
      }
      let videoTotal = videoAsset.duration
      var clipLength = CMTime(value: CMTimeValue(max(clipLengthMs, 1000)), timescale: 1000)
      if CMTimeCompare(clipLength, videoTotal) > 0 { clipLength = videoTotal }
      var clipStart = CMTime(value: CMTimeValue(max(clipStartMs, 0)), timescale: 1000)
      if CMTimeCompare(CMTimeAdd(clipStart, clipLength), videoTotal) > 0 {
        clipStart = CMTimeMaximum(.zero, CMTimeSubtract(videoTotal, clipLength))
      }
      guard CMTimeGetSeconds(clipLength) > 0.5 else {
        completion(false)
        return
      }

      let composition = AVMutableComposition()
      guard
        let compVideo = composition.addMutableTrack(
          withMediaType: .video,
          preferredTrackID: kCMPersistentTrackID_Invalid
        ),
        let compAudio = composition.addMutableTrack(
          withMediaType: .audio,
          preferredTrackID: kCMPersistentTrackID_Invalid
        )
      else {
        completion(false)
        return
      }
      do {
        // El pedacito se repite hasta llenar el tiempo.
        var at = CMTime.zero
        while CMTimeCompare(at, duration) < 0 {
          let left = CMTimeSubtract(duration, at)
          let piece = CMTimeMinimum(clipLength, left)
          try compVideo.insertTimeRange(
            CMTimeRange(start: clipStart, duration: piece),
            of: videoTrack,
            at: at
          )
          at = CMTimeAdd(at, piece)
        }
        try compAudio.insertTimeRange(
          CMTimeRange(start: audioStart, duration: duration),
          of: audioTrack,
          at: .zero
        )
      } catch {
        NSLog("GhostShareCanvas: no se pudo juntar: \(error)")
        completion(false)
        return
      }

      // Cada cuadro: el video llenando todo, un velo suave y la tarjeta encima.
      let overlayImage = CIImage(cgImage: overlay)
      let frame = CGRect(origin: .zero, size: render)
      let veil = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.18))
        .cropped(to: frame)
      let videoComposition = AVMutableVideoComposition(
        asset: composition,
        applyingCIFiltersWithHandler: { request in
          let source = request.sourceImage
          let e = source.extent
          guard e.width > 0, e.height > 0 else {
            request.finish(with: overlayImage, context: nil)
            return
          }
          let scale = max(render.width / e.width, render.height / e.height)
          let moved = source
            .transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(
              translationX: (render.width - e.width * scale) / 2,
              y: (render.height - e.height * scale) / 2
            ))
            .cropped(to: frame)
          let output = overlayImage.composited(over: veil.composited(over: moved))
          request.finish(with: output, context: nil)
        }
      )
      videoComposition.renderSize = render
      videoComposition.frameDuration = CMTime(value: 1, timescale: 30)

      guard let export = AVAssetExportSession(
        asset: composition,
        presetName: AVAssetExportPresetHighestQuality
      ) else {
        completion(false)
        return
      }
      try? FileManager.default.removeItem(atPath: outPath)
      export.outputURL = URL(fileURLWithPath: outPath)
      export.outputFileType = .mp4
      export.shouldOptimizeForNetworkUse = true
      export.videoComposition = videoComposition
      let params = AVMutableAudioMixInputParameters(track: compAudio)
      let fade = CMTime(value: 900, timescale: 1000)
      params.setVolumeRamp(
        fromStartVolume: 0,
        toEndVolume: 1,
        timeRange: CMTimeRange(start: .zero, duration: fade)
      )
      params.setVolumeRamp(
        fromStartVolume: 1,
        toEndVolume: 0,
        timeRange: CMTimeRange(start: CMTimeSubtract(duration, fade), duration: fade)
      )
      let mix = AVMutableAudioMix()
      mix.inputParameters = [params]
      export.audioMix = mix
      let done = DispatchSemaphore(value: 0)
      export.exportAsynchronously { done.signal() }
      if done.wait(timeout: .now() + 120) == .timedOut {
        export.cancelExport()
        NSLog("GhostShareCanvas: la exportación tardó demasiado")
        completion(false)
        return
      }
      if export.status != .completed {
        NSLog("GhostShareCanvas: falló la exportación: \(String(describing: export.error))")
      }
      completion(export.status == .completed)
    }
  }
}

// MARK: - Ecualizador de GhostMusic (iPhone)
//
// just_audio en iPhone usa AVQueuePlayer, que no trae ecualizador. A cada
// canción que entra al reproductor se le pone un "tap" de audio
// (MTAudioProcessingTap) que pasa el sonido por 10 filtros (uno por banda),
// el volumen general y, si se pide, ensancha el estéreo (sonido 3D).

private let ghostEqFrequencies: [Float] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]

enum GhostEq {
  /// Ajustes actuales (los lee el hilo de audio; se escriben de a uno).
  static let gains: UnsafeMutablePointer<Float> = {
    let pointer = UnsafeMutablePointer<Float>.allocate(capacity: 10)
    pointer.initialize(repeating: 0, count: 10)
    return pointer
  }()
  static var preampDb: Float = 0
  static var spatial: Float = 0
  static var enabled = false
  static var karaoke = false
  static var version = 0
  private static var swizzled = false

  static func update(enabled: Bool, gains newGains: [Float], preampDb: Float, spatial: Float) {
    for i in 0..<10 {
      gains[i] = i < newGains.count ? max(-12, min(12, newGains[i])) : 0
    }
    self.preampDb = max(-24, min(12, preampDb))
    self.spatial = max(0, min(1, spatial))
    self.enabled = enabled
    version &+= 1
  }

  static func setKaraoke(_ value: Bool) {
    karaoke = value
    version &+= 1
  }

  static func installSwizzles() {
    guard !swizzled else { return }
    swizzled = true
    swap(
      AVPlayer.self,
      #selector(AVPlayer.replaceCurrentItem(with:)),
      #selector(AVPlayer.ghost_replaceCurrentItem(with:))
    )
    swap(
      AVQueuePlayer.self,
      #selector(AVQueuePlayer.insert(_:after:)),
      #selector(AVQueuePlayer.ghost_insert(_:after:))
    )
  }

  private static func swap(_ cls: AnyClass, _ original: Selector, _ replacement: Selector) {
    guard
      let originalMethod = class_getInstanceMethod(cls, original),
      let replacementMethod = class_getInstanceMethod(cls, replacement)
    else { return }
    if class_addMethod(
      cls,
      original,
      method_getImplementation(replacementMethod),
      method_getTypeEncoding(replacementMethod)
    ) {
      class_replaceMethod(
        cls,
        replacement,
        method_getImplementation(originalMethod),
        method_getTypeEncoding(originalMethod)
      )
    } else {
      method_exchangeImplementations(originalMethod, replacementMethod)
    }
  }

  /// Le pone el ecualizador a una canción (no a los videos del Canvas).
  static func attach(to item: AVPlayerItem) {
    if item.audioMix != nil { return }
    let asset = item.asset
    asset.loadValuesAsynchronously(forKeys: ["tracks"]) {
      var error: NSError?
      guard asset.statusOfValue(forKey: "tracks", error: &error) == .loaded else { return }
      if !asset.tracks(withMediaType: .video).isEmpty { return }
      guard let track = asset.tracks(withMediaType: .audio).first else { return }
      DispatchQueue.main.async {
        guard item.audioMix == nil else { return }
        let context = GhostTapContext()
        let info = Unmanaged.passRetained(context).toOpaque()
        var callbacks = MTAudioProcessingTapCallbacks(
          version: kMTAudioProcessingTapCallbacksVersion_0,
          clientInfo: info,
          init: ghostTapInit,
          finalize: ghostTapFinalize,
          prepare: ghostTapPrepare,
          unprepare: ghostTapUnprepare,
          process: ghostTapProcess
        )
        var tap: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(
          kCFAllocatorDefault,
          &callbacks,
          kMTAudioProcessingTapCreationFlag_PostEffects,
          &tap
        )
        guard status == noErr, let tap = tap else {
          Unmanaged<GhostTapContext>.fromOpaque(info).release()
          return
        }
        let params = AVMutableAudioMixInputParameters(track: track)
        params.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        item.audioMix = mix
      }
    }
  }
}

extension AVPlayer {
  @objc dynamic func ghost_replaceCurrentItem(with item: AVPlayerItem?) {
    // Después del intercambio, esto llama al método original.
    ghost_replaceCurrentItem(with: item)
    if let item = item { GhostEq.attach(to: item) }
  }
}

extension AVQueuePlayer {
  @objc dynamic func ghost_insert(_ item: AVPlayerItem, after afterItem: AVPlayerItem?) {
    ghost_insert(item, after: afterItem)
    GhostEq.attach(to: item)
  }
}

/// Estado de los filtros de una canción (cada tap tiene el suyo).
final class GhostTapContext {
  private static let maxChannels = 8
  var sampleRate: Float = 44100
  var supported = false
  var interleaved = false
  var channels = 2
  private var version = -1
  private var on = false
  private var karaoke = false
  private var gain: Float = 1
  private var spatial: Float = 0
  // 10 bandas × (b0, b1, b2, a1, a2)
  private let coefs = UnsafeMutablePointer<Float>.allocate(capacity: 50)
  private let active = UnsafeMutablePointer<Bool>.allocate(capacity: 10)
  // canal × banda × (x1, x2, y1, y2)
  private let memory = UnsafeMutablePointer<Float>.allocate(capacity: 8 * 10 * 4)

  init() {
    coefs.initialize(repeating: 0, count: 50)
    active.initialize(repeating: false, count: 10)
    memory.initialize(repeating: 0, count: 8 * 10 * 4)
  }

  deinit {
    coefs.deallocate()
    active.deallocate()
    memory.deallocate()
  }

  func prepare(_ format: AudioStreamBasicDescription) {
    sampleRate = Float(format.mSampleRate > 0 ? format.mSampleRate : 44100)
    channels = max(1, min(GhostTapContext.maxChannels, Int(format.mChannelsPerFrame)))
    let isFloat = (format.mFormatFlags & kAudioFormatFlagIsFloat) != 0
    supported = isFloat && format.mBitsPerChannel == 32
    interleaved = (format.mFormatFlags & kAudioFormatFlagIsNonInterleaved) == 0 && channels > 1
    for i in 0..<(8 * 10 * 4) { memory[i] = 0 }
    version = -1
  }

  private func refresh() {
    let current = GhostEq.version
    if current == version { return }
    version = current
    on = GhostEq.enabled
    karaoke = GhostEq.karaoke
    gain = powf(10, GhostEq.preampDb / 20)
    spatial = GhostEq.spatial
    let q: Float = 1.41
    for band in 0..<10 {
      let g = GhostEq.gains[band]
      let f = ghostEqFrequencies[band]
      if abs(g) < 0.05 || f >= sampleRate * 0.45 {
        active[band] = false
        continue
      }
      let a = powf(10, g / 40)
      let w0 = 2 * Float.pi * f / sampleRate
      let alpha = sinf(w0) / (2 * q)
      let cosw = cosf(w0)
      let a0 = 1 + alpha / a
      coefs[band * 5 + 0] = (1 + alpha * a) / a0
      coefs[band * 5 + 1] = (-2 * cosw) / a0
      coefs[band * 5 + 2] = (1 - alpha * a) / a0
      coefs[band * 5 + 3] = (-2 * cosw) / a0
      coefs[band * 5 + 4] = (1 - alpha / a) / a0
      active[band] = true
    }
  }

  @inline(__always)
  private func filter(_ sample: Float, channel: Int) -> Float {
    var x = sample
    for band in 0..<10 where active[band] {
      let c = band * 5
      let m = (channel * 10 + band) * 4
      let y = coefs[c] * x + coefs[c + 1] * memory[m] + coefs[c + 2] * memory[m + 1]
        - coefs[c + 3] * memory[m + 2] - coefs[c + 4] * memory[m + 3]
      memory[m + 1] = memory[m]
      memory[m] = x
      memory[m + 3] = memory[m + 2]
      memory[m + 2] = y
      x = y
    }
    x *= gain
    // Limitador suave: evita que suene "reventado" al subir mucho.
    let magnitude = abs(x)
    if magnitude > 0.98 {
      let soft = 0.98 + 0.02 * tanhf((magnitude - 0.98) / 0.02)
      x = x < 0 ? -soft : soft
    }
    return x
  }

  func process(_ list: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
    refresh()
    guard on || karaoke, supported, frames > 0 else { return }
    let buffers = UnsafeMutableAudioBufferListPointer(list)
    if interleaved {
      guard let data = buffers.first?.mData?.assumingMemoryBound(to: Float.self) else { return }
      let ch = channels
      for i in 0..<frames {
        if ch == 2 && karaoke {
          let voiceless = (data[i * 2] - data[i * 2 + 1]) * 0.7
          data[i * 2] = voiceless
          data[i * 2 + 1] = voiceless
        }
        if !on { continue }
        if ch == 2 && spatial > 0.01 {
          let l = data[i * 2], r = data[i * 2 + 1]
          let mid = (l + r) * 0.5
          let side = (l - r) * 0.5 * (1 + spatial * 1.2)
          data[i * 2] = mid + side
          data[i * 2 + 1] = mid - side
        }
        for c in 0..<ch {
          data[i * ch + c] = filter(data[i * ch + c], channel: c)
        }
      }
      return
    }
    // Un búfer por canal (lo normal en el iPhone).
    if buffers.count == 2 && karaoke,
       let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
       let right = buffers[1].mData?.assumingMemoryBound(to: Float.self) {
      for i in 0..<frames {
        let voiceless = (left[i] - right[i]) * 0.7
        left[i] = voiceless
        right[i] = voiceless
      }
    }
    if !on { return }
    if buffers.count == 2 && spatial > 0.01,
       let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
       let right = buffers[1].mData?.assumingMemoryBound(to: Float.self) {
      for i in 0..<frames {
        let mid = (left[i] + right[i]) * 0.5
        let side = (left[i] - right[i]) * 0.5 * (1 + spatial * 1.2)
        left[i] = mid + side
        right[i] = mid - side
      }
    }
    for (index, buffer) in buffers.enumerated() where index < GhostTapContext.maxChannels {
      guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
      let count = min(frames, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
      for i in 0..<count {
        data[i] = filter(data[i], channel: index)
      }
    }
  }
}

private func ghostContext(_ tap: MTAudioProcessingTap) -> GhostTapContext {
  Unmanaged<GhostTapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap))
    .takeUnretainedValue()
}

private let ghostTapInit: MTAudioProcessingTapInitCallback = { _, clientInfo, tapStorageOut in
  tapStorageOut.pointee = clientInfo
}

private let ghostTapFinalize: MTAudioProcessingTapFinalizeCallback = { tap in
  Unmanaged<GhostTapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
}

private let ghostTapPrepare: MTAudioProcessingTapPrepareCallback = { tap, _, format in
  ghostContext(tap).prepare(format.pointee)
}

private let ghostTapUnprepare: MTAudioProcessingTapUnprepareCallback = { _ in }

private let ghostTapProcess: MTAudioProcessingTapProcessCallback = {
  tap, numberFrames, _, bufferList, numberFramesOut, flagsOut in
  let status = MTAudioProcessingTapGetSourceAudio(
    tap, numberFrames, bufferList, flagsOut, nil, numberFramesOut
  )
  guard status == noErr else { return }
  ghostContext(tap).process(bufferList, frames: Int(numberFramesOut.pointee))
}

// MARK: - Descargas en segundo plano (iPhone)
//
// iOS no deja que una app siga trabajando mucho tiempo en el fondo. Mientras
// hay descargas se pide tiempo extra al sistema (unos minutos como mucho, si
// suena música la app sigue viva todo el tiempo) y se avisa en las
// notificaciones cómo van y cuando terminan.

final class GhostDownloadsBridge {
  static let shared = GhostDownloadsBridge()

  private var task: UIBackgroundTaskIdentifier = .invalid
  private var active = false
  private var asked = false
  private var title = ""
  private var text = ""
  private var lastPosted = Date.distantPast
  private let progressId = "ghost.downloads.progress"
  private let doneId = "ghost.downloads.done"

  private init() {
    NotificationCenter.default.addObserver(
      forName: UIApplication.didEnterBackgroundNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in self?.enteredBackground() }
    NotificationCenter.default.addObserver(
      forName: UIApplication.willEnterForegroundNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      UNUserNotificationCenter.current().removeDeliveredNotifications(
        withIdentifiers: [self?.progressId ?? ""]
      )
    }
  }

  func update(title: String, text: String) {
    self.title = title
    self.text = text
    if !active {
      active = true
      askPermissionOnce()
    }
    beginTask()
    // En el fondo se actualiza el aviso cada ~20 s (no a cada canción).
    if UIApplication.shared.applicationState == .background,
       Date().timeIntervalSince(lastPosted) > 20 {
      post(id: progressId, title: title, body: text)
    }
  }

  func finish(title: String?, text: String) {
    active = false
    let center = UNUserNotificationCenter.current()
    center.removeDeliveredNotifications(withIdentifiers: [progressId])
    center.removePendingNotificationRequests(withIdentifiers: [progressId])
    if let title = title, UIApplication.shared.applicationState != .active {
      post(id: doneId, title: title, body: text)
    }
    endTask()
  }

  private func enteredBackground() {
    guard active else { return }
    beginTask()
    post(id: progressId, title: title, body: text)
  }

  private func askPermissionOnce() {
    guard !asked else { return }
    asked = true
    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge]) { _, _ in }
  }

  private func post(id: String, title: String, body: String) {
    lastPosted = Date()
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = body
    content.threadIdentifier = "ghost.downloads"
    if #available(iOS 15.0, *) {
      content.interruptionLevel = .passive
    }
    let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
    UNUserNotificationCenter.current().add(request) { _ in }
  }

  private func beginTask() {
    guard task == .invalid else { return }
    task = UIApplication.shared.beginBackgroundTask(withName: "GhostDownloads") { [weak self] in
      self?.endTask()
    }
  }

  private func endTask() {
    guard task != .invalid else { return }
    UIApplication.shared.endBackgroundTask(task)
    task = .invalid
  }
}

