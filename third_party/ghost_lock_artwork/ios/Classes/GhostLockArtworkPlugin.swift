import AVFoundation
import Flutter
import MediaPlayer
import ObjectiveC
import UIKit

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
