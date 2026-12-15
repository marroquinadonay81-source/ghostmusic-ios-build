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
    GhostBeatHaptics.shared.channel = FlutterMethodChannel(
      name: "ghost_music/beat",
      binaryMessenger: registrar.messenger()
    )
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
    case "setPitch":
      // Tono sin cambiar la velocidad (sonido por canción / Audio Lab).
      let args = call.arguments as? [String: Any] ?? [:]
      GhostEq.setPitch((args["ratio"] as? NSNumber)?.floatValue ?? 1)
      result(nil)
    case "setRoom":
      // Sala (reverb) y sonido 8D del Audio Lab.
      let args = call.arguments as? [String: Any] ?? [:]
      func f(_ key: String, _ fallback: Float) -> Float {
        (args[key] as? NSNumber)?.floatValue ?? fallback
      }
      GhostEq.setRoom(
        mix: f("reverbMix", 0),
        size: f("reverbSize", 0.5),
        damp: f("reverbDamp", 0.5),
        predelayMs: f("reverbPredelay", 0),
        orbit: (args["orbit"] as? Bool) ?? false,
        orbitHz: f("orbitHz", 0.15)
      )
      result(nil)
    case "setDjMix":
      // Modo DJ: bajos y agudos de la canción que sale y de la que entra.
      let args = call.arguments as? [String: Any] ?? [:]
      func f(_ key: String) -> Float { (args[key] as? NSNumber)?.floatValue ?? 0 }
      GhostEq.setDjMix(
        active: (args["active"] as? Bool) ?? false,
        outLow: f("outLow"), outHigh: f("outHigh"), inLow: f("inLow"), inHigh: f("inHigh"),
        inStart: Double(f("inStart"))
      )
      result(nil)
    case "setDjAnalyze":
      // Modo DJ: medir el ritmo (BPM) y el volumen de la canción.
      let args = call.arguments as? [String: Any] ?? [:]
      GhostEq.djAnalyze = (args["enabled"] as? Bool) ?? false
      GhostEq.version &+= 1
      result(nil)
    case "setHaptics":
      // Vibración al ritmo (solo con la app abierta: iOS no vibra en el fondo).
      let args = call.arguments as? [String: Any] ?? [:]
      GhostBeatHaptics.shared.configure(
        enabled: (args["enabled"] as? Bool) ?? false,
        strength: (args["strength"] as? NSNumber)?.floatValue ?? 0.7,
        sensitivity: (args["sensitivity"] as? NSNumber)?.floatValue ?? 0.5
      )
      result(nil)
    case "setKeepScreenOn":
      // Pantalla encendida con la letra o el reproductor abiertos.
      let args = call.arguments as? [String: Any] ?? [:]
      let enabled = (args["enabled"] as? Bool) ?? false
      DispatchQueue.main.async {
        UIApplication.shared.isIdleTimerDisabled = enabled
      }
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
  static var pitch: Float = 1
  static var reverbMix: Float = 0
  static var reverbSize: Float = 0.5
  static var reverbDamp: Float = 0.5
  static var reverbPredelayMs: Float = 0
  static var orbit = false
  static var orbitHz: Float = 0.15
  static var djActive = false
  static var djAnalyze = false
  static var djOutLow: Float = 0
  static var djOutHigh: Float = 0
  static var djInLow: Float = 0
  static var djInHigh: Float = 0
  /// Segundo donde entra la canción nueva (Automix salta la intro). Sirve
  /// para reconocerla aunque ya no vaya en sus primeros 20 segundos.
  static var djInStart: Double = 0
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

  static func setPitch(_ value: Float) {
    pitch = max(0.5, min(2, value))
    version &+= 1
  }

  static func setRoom(
    mix: Float, size: Float, damp: Float, predelayMs: Float, orbit: Bool, orbitHz: Float
  ) {
    reverbMix = max(0, min(1, mix))
    reverbSize = max(0, min(1, size))
    reverbDamp = max(0, min(1, damp))
    reverbPredelayMs = max(0, min(100, predelayMs))
    self.orbit = orbit
    self.orbitHz = max(0.02, min(1, orbitHz))
    version &+= 1
  }

  static func setDjMix(active: Bool, outLow: Float, outHigh: Float, inLow: Float, inHigh: Float, inStart: Double = 0) {
    djOutLow = max(-30, min(6, outLow))
    djOutHigh = max(-30, min(6, outHigh))
    djInLow = max(-30, min(6, inLow))
    djInHigh = max(-30, min(6, inHigh))
    djInStart = inStart.isFinite ? max(0, inStart) : 0
    djActive = active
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
        context.item = item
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
  // Cambio de tono: dos "cabezas" que leen la música un poco atrasada, a otra
  // rapidez, y se mezclan suavemente (no cambia la velocidad).
  private var pitchRatio: Float = 1
  private var shifting = false
  private static let ringSize = 4096
  private static let window: Float = 2048
  private let ring = UnsafeMutablePointer<Float>.allocate(capacity: 8 * 4096)
  private var ringWrite = 0
  private var pitchPhase: Float = 0
  private var gain: Float = 1
  private var spatial: Float = 0
  // Sala: reverb propio (8 peines + 4 pasa-todo por lado, sonido estéreo) y
  // giro 8D (la mezcla da vueltas alrededor de la cabeza).
  private static let combTuning = [1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617]
  private static let allpassTuning = [556, 441, 341, 225]
  private static let stereoSpread = 23
  private static let combCap = 4096
  private static let allpassCap = 2048
  private static let predelayCap = 8192
  private let combBuf = UnsafeMutablePointer<Float>.allocate(capacity: 2 * 8 * 4096)
  private let combLen = UnsafeMutablePointer<Int>.allocate(capacity: 16)
  private let combPos = UnsafeMutablePointer<Int>.allocate(capacity: 16)
  private let combStore = UnsafeMutablePointer<Float>.allocate(capacity: 16)
  private let allpassBuf = UnsafeMutablePointer<Float>.allocate(capacity: 2 * 4 * 2048)
  private let allpassLen = UnsafeMutablePointer<Int>.allocate(capacity: 8)
  private let allpassPos = UnsafeMutablePointer<Int>.allocate(capacity: 8)
  private let predelay = UnsafeMutablePointer<Float>.allocate(capacity: 2 * 8192)
  private var predelayPos = 0
  private var predelayLen = 0
  private var reverbOn = false
  private var reverbWet: Float = 0
  private var reverbDry: Float = 1
  private var feedback: Float = 0.8
  private var damp: Float = 0.5
  private var orbitOn = false
  private var orbitStep: Float = 0
  private var orbitPhase: Float = 0
  // Modo DJ: estante de bajos (250 Hz) y de agudos (4 kHz) por canción.
  private var djOn = false
  private var djTargets: (Float, Float, Float, Float) = (0, 0, 0, 0)
  private var djIncomingStart: Double = 0
  private var djLow: Float = 0
  private var djHigh: Float = 0
  private var djShelving = false
  private let djCoefs = UnsafeMutablePointer<Float>.allocate(capacity: 10)
  private let djMemory = UnsafeMutablePointer<Float>.allocate(capacity: 8 * 2 * 4)
  // Vibración al ritmo: energía de los bajos en bloques de ~23 ms.
  weak var item: AVPlayerItem?
  private var beatOn = false
  private var beatLowpass: Float = 0
  private var beatCoef: Float = 0.02
  private var beatEnergy: Float = 0
  private var beatCount = 0
  private var beatBlock = 1024
  private var beatAverage: Float = 0
  private var beatPrevious: Float = 0
  private var beatLastTime: Double = -10
  private var beatThreshold: Float = 1.6
  // Modo DJ: ritmo (autocorrelación de los golpes de ~12 s) y volumen.
  private var analyzeOn = false
  private let flux = UnsafeMutablePointer<Float>.allocate(capacity: 512)
  private let acBuf = UnsafeMutablePointer<Float>.allocate(capacity: 64)
  private var fluxPos = 0
  private var fluxCount = 0
  private var prevLogEnergy: Float = 0
  private var rmsAcc: Float = 0
  private var loudShort: Float = 0
  private var loudSum: Double = 0
  private var loudBlocks = 0
  private var blocksSinceReport = 0
  // 10 bandas × (b0, b1, b2, a1, a2)
  private let coefs = UnsafeMutablePointer<Float>.allocate(capacity: 50)
  private let active = UnsafeMutablePointer<Bool>.allocate(capacity: 10)
  // canal × banda × (x1, x2, y1, y2)
  private let memory = UnsafeMutablePointer<Float>.allocate(capacity: 8 * 10 * 4)

  init() {
    coefs.initialize(repeating: 0, count: 50)
    active.initialize(repeating: false, count: 10)
    memory.initialize(repeating: 0, count: 8 * 10 * 4)
    ring.initialize(repeating: 0, count: 8 * 4096)
    combBuf.initialize(repeating: 0, count: 2 * 8 * 4096)
    combLen.initialize(repeating: 1, count: 16)
    combPos.initialize(repeating: 0, count: 16)
    combStore.initialize(repeating: 0, count: 16)
    allpassBuf.initialize(repeating: 0, count: 2 * 4 * 2048)
    allpassLen.initialize(repeating: 1, count: 8)
    allpassPos.initialize(repeating: 0, count: 8)
    predelay.initialize(repeating: 0, count: 2 * 8192)
    flux.initialize(repeating: 0, count: 512)
    acBuf.initialize(repeating: 0, count: 64)
    djCoefs.initialize(repeating: 0, count: 10)
    djMemory.initialize(repeating: 0, count: 8 * 2 * 4)
  }

  deinit {
    coefs.deallocate()
    active.deallocate()
    memory.deallocate()
    ring.deallocate()
    combBuf.deallocate()
    combLen.deallocate()
    combPos.deallocate()
    combStore.deallocate()
    allpassBuf.deallocate()
    allpassLen.deallocate()
    allpassPos.deallocate()
    predelay.deallocate()
    flux.deallocate()
    acBuf.deallocate()
    djCoefs.deallocate()
    djMemory.deallocate()
  }

  func prepare(_ format: AudioStreamBasicDescription) {
    sampleRate = Float(format.mSampleRate > 0 ? format.mSampleRate : 44100)
    channels = max(1, min(GhostTapContext.maxChannels, Int(format.mChannelsPerFrame)))
    let isFloat = (format.mFormatFlags & kAudioFormatFlagIsFloat) != 0
    supported = isFloat && format.mBitsPerChannel == 32
    interleaved = (format.mFormatFlags & kAudioFormatFlagIsNonInterleaved) == 0 && channels > 1
    for i in 0..<(8 * 10 * 4) { memory[i] = 0 }
    // Largos de los ecos según la frecuencia de la canción.
    let scale = sampleRate / 44100
    for side in 0..<2 {
      for c in 0..<8 {
        let base = GhostTapContext.combTuning[c] + (side == 1 ? GhostTapContext.stereoSpread : 0)
        combLen[side * 8 + c] = max(1, min(GhostTapContext.combCap, Int(Float(base) * scale)))
        combPos[side * 8 + c] = 0
        combStore[side * 8 + c] = 0
      }
      for a in 0..<4 {
        let base = GhostTapContext.allpassTuning[a] + (side == 1 ? GhostTapContext.stereoSpread : 0)
        allpassLen[side * 4 + a] = max(1, min(GhostTapContext.allpassCap, Int(Float(base) * scale)))
        allpassPos[side * 4 + a] = 0
      }
    }
    for i in 0..<(2 * 8 * 4096) { combBuf[i] = 0 }
    for i in 0..<(2 * 4 * 2048) { allpassBuf[i] = 0 }
    for i in 0..<(2 * 8192) { predelay[i] = 0 }
    predelayPos = 0
    beatBlock = max(256, Int(sampleRate * 0.023))
    beatCoef = 1 - expf(-2 * Float.pi * 150 / sampleRate)
    beatLowpass = 0
    beatEnergy = 0
    beatCount = 0
    beatAverage = 0
    fluxPos = 0
    fluxCount = 0
    rmsAcc = 0
    loudShort = 0
    loudSum = 0
    loudBlocks = 0
    blocksSinceReport = 0
    version = -1
  }

  private func refresh() {
    let current = GhostEq.version
    if current == version { return }
    version = current
    on = GhostEq.enabled
    karaoke = GhostEq.karaoke
    pitchRatio = GhostEq.pitch
    shifting = abs(pitchRatio - 1) > 0.002
    gain = powf(10, GhostEq.preampDb / 20)
    spatial = GhostEq.spatial
    reverbOn = GhostEq.reverbMix > 0.01
    let mix = GhostEq.reverbMix
    reverbWet = mix * 0.9
    reverbDry = 1 - mix * 0.35
    feedback = 0.7 + 0.28 * GhostEq.reverbSize
    damp = 0.2 + 0.6 * GhostEq.reverbDamp
    predelayLen = max(0, min(GhostTapContext.predelayCap - 1,
                             Int(GhostEq.reverbPredelayMs / 1000 * sampleRate)))
    analyzeOn = GhostEq.djAnalyze
    djOn = GhostEq.djActive
    djTargets = (GhostEq.djOutLow, GhostEq.djOutHigh, GhostEq.djInLow, GhostEq.djInHigh)
    djIncomingStart = GhostEq.djInStart
    beatOn = GhostBeatHaptics.shared.enabled
    beatThreshold = 1.3 + (1 - GhostBeatHaptics.shared.sensitivity) * 0.7
    orbitOn = GhostEq.orbit
    orbitStep = GhostEq.orbitHz / sampleRate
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

  /// Cambia el tono de un canal (las muestras están cada [stride]).
  private func shiftChannel(
    _ data: UnsafeMutablePointer<Float>,
    stride: Int,
    count: Int,
    channel: Int
  ) {
    let size = GhostTapContext.ringSize
    let mask = size - 1
    let window = GhostTapContext.window
    let step = (1 - pitchRatio) / window
    let base = channel * size
    var phase = pitchPhase
    for i in 0..<count {
      let w = (ringWrite + i) & mask
      let x = data[i * stride]
      ring[base + w] = x
      phase += step
      if phase >= 1 { phase -= 1 }
      if phase < 0 { phase += 1 }
      var y: Float = 0
      for head in 0..<2 {
        var d = phase + (head == 0 ? 0 : 0.5)
        if d >= 1 { d -= 1 }
        let delay = d * window + 1
        let readPos = Float(w) - delay
        let floorPos = floorf(readPos)
        let frac = readPos - floorPos
        let i0 = (Int(floorPos) % size + size) & mask
        let i1 = (i0 + 1) & mask
        let sample = ring[base + i0] * (1 - frac) + ring[base + i1] * frac
        let gain = 0.5 - 0.5 * cosf(2 * Float.pi * d)
        y += sample * gain
      }
      data[i * stride] = y
    }
  }

  private func shiftPitch(_ buffers: UnsafeMutableAudioBufferListPointer, frames: Int) {
    let startPhase = pitchPhase
    var endPhase = startPhase
    if interleaved {
      guard let data = buffers.first?.mData?.assumingMemoryBound(to: Float.self) else { return }
      for c in 0..<channels {
        pitchPhase = startPhase
        shiftChannel(data + c, stride: channels, count: frames, channel: c)
      }
    } else {
      for (index, buffer) in buffers.enumerated() where index < GhostTapContext.maxChannels {
        guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
        let count = min(frames, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
        pitchPhase = startPhase
        shiftChannel(data, stride: 1, count: count, channel: index)
      }
    }
    // La fase avanza igual para todos los canales.
    let step = (1 - pitchRatio) / GhostTapContext.window
    endPhase = startPhase + step * Float(frames)
    endPhase -= floorf(endPhase)
    pitchPhase = endPhase
    ringWrite = (ringWrite + frames) & (GhostTapContext.ringSize - 1)
  }

  /// Un lado del reverb: 8 peines en paralelo y 4 pasa-todo en serie.
  @inline(__always)
  private func reverbSide(_ input: Float, side: Int) -> Float {
    var out: Float = 0
    for c in 0..<8 {
      let k = side * 8 + c
      let base = k * GhostTapContext.combCap
      let pos = combPos[k]
      let y = combBuf[base + pos]
      combStore[k] = y * (1 - damp) + combStore[k] * damp
      combBuf[base + pos] = input + combStore[k] * feedback
      combPos[k] = pos + 1 >= combLen[k] ? 0 : pos + 1
      out += y
    }
    for a in 0..<4 {
      let k = side * 4 + a
      let base = k * GhostTapContext.allpassCap
      let pos = allpassPos[k]
      let buffered = allpassBuf[base + pos]
      allpassBuf[base + pos] = out + buffered * 0.5
      out = buffered - out
      allpassPos[k] = pos + 1 >= allpassLen[k] ? 0 : pos + 1
    }
    return out
  }

  /// Sala y 8D sobre un par izquierdo/derecho (las muestras van cada [stride]).
  private func applyRoom(
    _ left: UnsafeMutablePointer<Float>,
    _ right: UnsafeMutablePointer<Float>,
    stride: Int,
    count: Int
  ) {
    for i in 0..<count {
      var l = left[i * stride]
      var r = right[i * stride]
      if orbitOn {
        // La música da vueltas: paneo de potencia constante y un poco más
        // apagado cuando pasa por detrás.
        let angle = 2 * Float.pi * orbitPhase
        orbitPhase += orbitStep
        if orbitPhase >= 1 { orbitPhase -= 1 }
        let pan = sinf(angle)
        let behind = 0.82 + 0.18 * cosf(angle)
        let theta = (pan + 1) * Float.pi / 4
        let mono = (l + r) * 0.5
        let depth: Float = 0.85
        l = (l * (1 - depth) + mono * cosf(theta) * 1.41 * depth) * behind
        r = (r * (1 - depth) + mono * sinf(theta) * 1.41 * depth) * behind
      }
      if reverbOn {
        var inL = l, inR = r
        if predelayLen > 0 {
          let w = predelayPos
          let rd = (w - predelayLen + GhostTapContext.predelayCap) % GhostTapContext.predelayCap
          predelay[w] = l
          predelay[GhostTapContext.predelayCap + w] = r
          inL = predelay[rd]
          inR = predelay[GhostTapContext.predelayCap + rd]
          predelayPos = (w + 1) % GhostTapContext.predelayCap
        }
        let input = (inL + inR) * 0.015
        let outL = reverbSide(input, side: 0)
        let outR = reverbSide(input, side: 1)
        l = l * reverbDry + (outL * 0.85 + outR * 0.15) * reverbWet
        r = r * reverbDry + (outR * 0.85 + outL * 0.15) * reverbWet
      }
      // Que no reviente.
      if abs(l) > 0.98 { l = (l < 0 ? -1 : 1) * (0.98 + 0.02 * tanhf((abs(l) - 0.98) / 0.02)) }
      if abs(r) > 0.98 { r = (r < 0 ? -1 : 1) * (0.98 + 0.02 * tanhf((abs(r) - 0.98) / 0.02)) }
      left[i * stride] = l
      right[i * stride] = r
    }
  }

  private func roomPass(_ buffers: UnsafeMutableAudioBufferListPointer, frames: Int) {
    guard reverbOn || orbitOn else { return }
    if interleaved {
      guard channels == 2,
            let data = buffers.first?.mData?.assumingMemoryBound(to: Float.self)
      else { return }
      applyRoom(data, data + 1, stride: 2, count: frames)
      return
    }
    guard buffers.count == 2,
          let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
          let right = buffers[1].mData?.assumingMemoryBound(to: Float.self)
    else { return }
    let count = min(
      frames,
      Int(buffers[0].mDataByteSize) / MemoryLayout<Float>.size,
      Int(buffers[1].mDataByteSize) / MemoryLayout<Float>.size
    )
    applyRoom(left, right, stride: 1, count: count)
  }

  /// Coeficientes de los dos estantes (bajos y agudos) del Modo DJ.
  private func djDesign(low: Float, high: Float) {
    func shelf(_ gain: Float, _ freq: Float, _ isHigh: Bool, _ offset: Int) {
      let a = powf(10, gain / 40)
      let w0 = 2 * Float.pi * min(freq, sampleRate * 0.45) / sampleRate
      let cosw = cosf(w0)
      let alpha = sinf(w0) / 2 * sqrtf(2)
      let sq = 2 * sqrtf(a) * alpha
      let b0: Float, b1: Float, b2: Float, a0: Float, a1: Float, a2: Float
      if isHigh {
        b0 = a * ((a + 1) + (a - 1) * cosw + sq)
        b1 = -2 * a * ((a - 1) + (a + 1) * cosw)
        b2 = a * ((a + 1) + (a - 1) * cosw - sq)
        a0 = (a + 1) - (a - 1) * cosw + sq
        a1 = 2 * ((a - 1) - (a + 1) * cosw)
        a2 = (a + 1) - (a - 1) * cosw - sq
      } else {
        b0 = a * ((a + 1) - (a - 1) * cosw + sq)
        b1 = 2 * a * ((a - 1) - (a + 1) * cosw)
        b2 = a * ((a + 1) - (a - 1) * cosw - sq)
        a0 = (a + 1) + (a - 1) * cosw + sq
        a1 = -2 * ((a - 1) + (a + 1) * cosw)
        a2 = (a + 1) + (a - 1) * cosw - sq
      }
      djCoefs[offset] = b0 / a0
      djCoefs[offset + 1] = b1 / a0
      djCoefs[offset + 2] = b2 / a0
      djCoefs[offset + 3] = a1 / a0
      djCoefs[offset + 4] = a2 / a0
    }
    shelf(low, 250, false, 0)
    shelf(high, 4000, true, 5)
    djLow = low
    djHigh = high
  }

  @inline(__always)
  private func djFilter(_ sample: Float, channel: Int) -> Float {
    var x = sample
    for band in 0..<2 {
      let c = band * 5
      let m = (channel * 2 + band) * 4
      let y = djCoefs[c] * x + djCoefs[c + 1] * djMemory[m] + djCoefs[c + 2] * djMemory[m + 1]
        - djCoefs[c + 3] * djMemory[m + 2] - djCoefs[c + 4] * djMemory[m + 3]
      djMemory[m + 1] = djMemory[m]
      djMemory[m] = x
      djMemory[m + 3] = djMemory[m + 2]
      djMemory[m + 2] = y
      x = y
    }
    return x
  }

  /// Modo DJ sobre este bloque. La canción que entra es la que va en sus
  /// primeros 20 segundos; la otra es la que sale.
  private func djPass(_ buffers: UnsafeMutableAudioBufferListPointer, frames: Int, startTime: Double) {
    var low: Float = 0
    var high: Float = 0
    if djOn && startTime.isFinite {
      // La que entra: sus primeros 20 s, o cerca del punto donde Automix la
      // hizo entrar. Antes, al saltar la intro, se tomaba como la que sale:
      // sonaba apagada y al final de la mezcla el volumen subía de golpe.
      let fromEntry = startTime - djIncomingStart
      let incoming = startTime < 20 || (djIncomingStart > 0 && fromEntry > -3 && fromEntry < 45)
      low = incoming ? djTargets.2 : djTargets.0
      high = incoming ? djTargets.3 : djTargets.1
    }
    let flat = abs(low) < 0.05 && abs(high) < 0.05
    if flat && !djShelving { return }
    if abs(low - djLow) > 0.1 || abs(high - djHigh) > 0.1 || !djShelving {
      djDesign(low: low, high: high)
    }
    djShelving = !flat
    if flat {
      for i in 0..<(8 * 2 * 4) { djMemory[i] = 0 }
      return
    }
    if interleaved {
      guard let data = buffers.first?.mData?.assumingMemoryBound(to: Float.self) else { return }
      for i in 0..<frames {
        for c in 0..<channels { data[i * channels + c] = djFilter(data[i * channels + c], channel: c) }
      }
      return
    }
    for (index, buffer) in buffers.enumerated() where index < GhostTapContext.maxChannels {
      guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
      let count = min(frames, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
      for i in 0..<count { data[i] = djFilter(data[i], channel: index) }
    }
  }

  /// Modo DJ: guarda la fuerza de cada golpe y cada ~2 s calcula el BPM.
  private func analyzeBlock(energy: Float, rms: Float, time: Double) {
    let blockDur = Float(beatBlock) / sampleRate
    let logEnergy = logf(energy + 1e-7)
    flux[fluxPos] = max(0, logEnergy - prevLogEnergy)
    prevLogEnergy = logEnergy
    fluxPos = (fluxPos + 1) & 511
    fluxCount = min(512, fluxCount + 1)
    loudShort += (rms - loudShort) * min(1, blockDur / 1.5)
    if rms > 1e-4 {
      loudSum += Double(rms)
      loudBlocks += 1
    }
    blocksSinceReport += 1
    if blocksSinceReport < Int(2 / blockDur) { return }
    blocksSinceReport = 0
    var bpm: Float = 0
    var confidence: Float = 0
    // Beat-matching: hace cuánto (segundos de la canción) sonó el último
    // golpe, según la rejilla del ritmo. -1 = no se sabe.
    var beatAgo: Double = -1
    let n = fluxCount
    let minLag = max(2, Int(floorf(60 / (180 * blockDur))))
    let maxLag = min(61, Int(ceilf(60 / (70 * blockDur))))
    if n >= 256 && maxLag > minLag {
      var mean: Float = 0
      for i in 0..<n { mean += flux[i] }
      mean /= Float(n)
      let start = fluxPos - n
      @inline(__always) func v(_ i: Int) -> Float { flux[(start + i) & 511] - mean }
      var ac0: Float = 0
      for i in 0..<n { ac0 += v(i) * v(i) }
      var best: Float = 0
      var bestLag = 0
      for lag in minLag...(maxLag + 1) {
        var sum: Float = 0
        for i in lag..<n { sum += v(i) * v(i - lag) }
        acBuf[lag] = sum
        if lag <= maxLag && sum > best {
          best = sum
          bestLag = lag
        }
      }
      if bestLag > minLag && ac0 > 0 {
        let y0 = acBuf[bestLag - 1], y1 = best, y2 = acBuf[bestLag + 1]
        let denom = y0 - 2 * y1 + y2
        let shift = abs(denom) > 1e-9 ? 0.5 * (y0 - y2) / denom : 0
        let lag = Float(bestLag) + max(-0.5, min(0.5, shift))
        bpm = 60 / (lag * blockDur)
        confidence = best / ac0
        while bpm > 0 && bpm < 85 { bpm *= 2 }
        while bpm > 175 { bpm /= 2 }
        // Fase: el desfase (en bloques) cuya rejilla junta más golpes.
        var bestPhase = 0
        var bestScore: Float = -1
        for k in 0..<bestLag {
          var score: Float = 0
          var i = n - 1 - k
          while i >= 0 {
            score += flux[(start + i) & 511]
            i -= bestLag
          }
          if score > bestScore {
            bestScore = score
            bestPhase = k
          }
        }
        beatAgo = Double(bestPhase) * Double(blockDur)
      }
    }
    let average = loudBlocks > 0 ? Float(loudSum / Double(loudBlocks)) : 0
    let ratio = average > 0 ? loudShort / average : 1
    let report: [String: Any] = [
      "bpm": Double(bpm), "confidence": Double(confidence), "loud": Double(ratio), "time": time,
      "beatAgo": beatAgo,
    ]
    DispatchQueue.main.async {
      GhostBeatHaptics.shared.channel?.invokeMethod("tempo", arguments: report)
    }
  }

  /// Busca golpes de bajo y los anota con su tiempo dentro de la canción.
  private func detectBeats(
    _ buffers: UnsafeMutableAudioBufferListPointer, frames: Int, startTime: Double
  ) {
    guard startTime.isFinite else { return }
    var left: UnsafeMutablePointer<Float>?
    var right: UnsafeMutablePointer<Float>?
    var stride = 1
    if interleaved {
      left = buffers.first?.mData?.assumingMemoryBound(to: Float.self)
      right = left.map { $0 + 1 }
      stride = channels
    } else {
      left = buffers.first?.mData?.assumingMemoryBound(to: Float.self)
      right = buffers.count > 1 ? buffers[1].mData?.assumingMemoryBound(to: Float.self) : left
    }
    guard let l = left, let r = right else { return }
    let block = Float(beatBlock)
    let alpha: Float = 0.023 / 1.2
    for i in 0..<frames {
      let mono = (l[i * stride] + r[i * stride]) * 0.5
      beatLowpass += beatCoef * (mono - beatLowpass)
      beatEnergy += beatLowpass * beatLowpass
      rmsAcc += mono * mono
      beatCount += 1
      if beatCount < beatBlock { continue }
      let e = beatEnergy / block
      let blockRms = sqrtf(rmsAcc / block)
      beatEnergy = 0
      rmsAcc = 0
      beatCount = 0
      if analyzeOn {
        analyzeBlock(energy: e, rms: blockRms, time: startTime + Double(i) / Double(sampleRate))
      }
      if !beatOn { continue }
      let average = beatAverage
      beatAverage = average == 0 ? e : average + alpha * (e - average)
      let rising = e > beatPrevious * 1.05
      beatPrevious = e
      let time = startTime + Double(i) / Double(sampleRate)
      guard average > 0, e > 2e-5, rising, e > average * beatThreshold,
            time - beatLastTime > 0.27
      else { continue }
      beatLastTime = time
      let intensity = max(0.25, min(1, (e / average - beatThreshold) / 1.5 + 0.4))
      GhostBeatHaptics.shared.schedule(item: item, time: time, intensity: intensity)
    }
  }

  func process(
    _ list: UnsafeMutablePointer<AudioBufferList>, frames: Int, startTime: Double = .nan
  ) {
    refresh()
    guard on || karaoke || shifting || reverbOn || orbitOn || beatOn || analyzeOn || djOn || djShelving,
          supported, frames > 0 else { return }
    let buffers = UnsafeMutableAudioBufferListPointer(list)
    if beatOn || analyzeOn { detectBeats(buffers, frames: frames, startTime: startTime) }
    if djOn || djShelving { djPass(buffers, frames: frames, startTime: startTime) }
    guard on || karaoke || shifting || reverbOn || orbitOn else { return }
    if shifting { shiftPitch(buffers, frames: frames) }
    defer { roomPass(buffers, frames: frames) }
    guard on || karaoke else { return }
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
  var range = CMTimeRange()
  let status = MTAudioProcessingTapGetSourceAudio(
    tap, numberFrames, bufferList, flagsOut, &range, numberFramesOut
  )
  guard status == noErr else { return }
  let start = range.start.isValid ? CMTimeGetSeconds(range.start) : .nan
  ghostContext(tap).process(bufferList, frames: Int(numberFramesOut.pointee), startTime: start)
}

// MARK: - Vibración al ritmo
//
// El tap encuentra los golpes un poquito antes de que suenen; aquí se guardan
// con su tiempo dentro de la canción y se vibra justo cuando la canción llega
// ahí (así queda sincronizado aunque uses AirPods).

final class GhostBeatHaptics {
  static let shared = GhostBeatHaptics()

  var channel: FlutterMethodChannel?
  private(set) var enabled = false
  private(set) var strength: Float = 0.7
  private(set) var sensitivity: Float = 0.5

  private struct Pending {
    weak var item: AVPlayerItem?
    let time: Double
    let intensity: Float
    let created: CFTimeInterval
  }

  private let lock = NSLock()
  private var pending: [Pending] = []
  private var timer: Timer?
  private var generator: UIImpactFeedbackGenerator?
  private var lastFire: CFTimeInterval = 0

  func configure(enabled: Bool, strength: Float, sensitivity: Float) {
    self.strength = max(0, min(1, strength))
    self.sensitivity = max(0, min(1, sensitivity))
    self.enabled = enabled
    GhostEq.version &+= 1
    if enabled {
      if generator == nil { generator = UIImpactFeedbackGenerator(style: .heavy) }
      generator?.prepare()
      if timer == nil {
        let t = Timer(timeInterval: 1.0 / 90.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
      }
    } else {
      timer?.invalidate()
      timer = nil
      generator = nil
      lock.lock(); pending.removeAll(); lock.unlock()
    }
  }

  /// Lo llama el hilo de audio.
  func schedule(item: AVPlayerItem?, time: Double, intensity: Float) {
    guard enabled, let item = item else { return }
    lock.lock()
    if pending.count < 64 {
      pending.append(Pending(item: item, time: time, intensity: intensity, created: CACurrentMediaTime()))
    }
    lock.unlock()
  }

  private func tick() {
    lock.lock()
    let list = pending
    lock.unlock()
    guard !list.isEmpty else { return }
    let nowClock = CACurrentMediaTime()
    var keep: [Pending] = []
    var fire: Float = 0
    for beat in list {
      guard let item = beat.item, nowClock - beat.created < 4 else { continue }
      let now = CMTimeGetSeconds(item.currentTime())
      if !now.isFinite { continue }
      if now >= beat.time - 0.012 {
        // Si ya pasó hace rato (adelantaste la canción), se descarta.
        if now - beat.time < 0.12 { fire = max(fire, beat.intensity) }
      } else if beat.time - now < 3 {
        keep.append(beat)
      }
    }
    lock.lock()
    // Conserva lo que llegó mientras tanto.
    let added = pending.count > list.count ? Array(pending[list.count...]) : []
    pending = keep + added
    lock.unlock()
    if fire > 0 && nowClock - lastFire > 0.2 {
      lastFire = nowClock
      if UIApplication.shared.applicationState == .active {
        generator?.impactOccurred(intensity: CGFloat(max(0.15, min(1, fire * (0.35 + strength * 0.65)))))
        generator?.prepare()
      }
      channel?.invokeMethod("beat", arguments: Double(fire))
    }
  }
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

