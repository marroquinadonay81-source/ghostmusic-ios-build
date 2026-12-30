// Widgets y letra en vivo del iPhone (lado de la app).
//
// Flutter manda qué suena, la cola y tu música; aquí se guarda en la carpeta
// compartida (App Group) para que la lean los widgets, y se maneja la
// actividad en vivo de la letra. Código propio de GhostMusic.

import ActivityKit
import Flutter
import Foundation
import ImageIO
import UIKit
import WidgetKit

final class GhostWidgetBridge: NSObject {
  static let shared = GhostWidgetBridge()
  static let group = "group.com.ghostmusic.ghostMusic.52C7KS49N3"
  static let pendingKey = "ghost_widget_pending"

  private var channel: FlutterMethodChannel?
  private var ready = false
  private var observing = false
  private var reloadScheduled = false
  private let work = DispatchQueue(label: "ghost.widgets", qos: .utility)
  private var state: [String: Any] = [:]
  /// Portadas de la cola que ya se achicaron (ruta → nombre).
  private var thumbs: [String: String] = [:]

  private var folder: URL? {
    guard
      let base = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: Self.group)
    else { return nil }
    let url = base.appendingPathComponent("art", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  private var defaults: UserDefaults? { UserDefaults(suiteName: Self.group) }

  func attach(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "ghost_music/home_widget", binaryMessenger: messenger)
    self.channel = channel
    ready = false
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
    let live = FlutterMethodChannel(name: "ghost_music/live_activity", binaryMessenger: messenger)
    live.setMethodCallHandler { call, result in
      GhostLyricsActivity.handle(call, result: result)
    }
    if observing { return }
    observing = true
    NotificationCenter.default.addObserver(
      self, selector: #selector(actionArrived(_:)),
      name: Notification.Name("GhostWidgetAction"), object: nil
    )
  }

  /// Un botón de los widgets, del Centro de Control o de la letra en vivo.
  @objc private func actionArrived(_ note: Notification) {
    guard ready, let channel = channel, let action = note.object as? String else { return }
    (note.userInfo?["box"] as? NSMutableDictionary)?["handled"] = true
    DispatchQueue.main.async { channel.invokeMethod("widgetAction", arguments: action) }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "registerActionHandler":
      ready = true
      result(nil)
    case "consumePendingAction":
      let pending = UserDefaults.standard.dictionary(forKey: Self.pendingKey)
      UserDefaults.standard.removeObject(forKey: Self.pendingKey)
      let at = pending?["at"] as? Double ?? 0
      result(Date().timeIntervalSince1970 - at < 60 ? pending?["action"] as? String : nil)
    case "update":
      work.async { self.store(args) }
      result(nil)
    case "updateArtwork":
      work.async {
        self.storeArtwork(
          args["trackId"] as? String ?? "",
          source: (args["artworkPath"] as? String).flatMap {
            CGImageSourceCreateWithURL(URL(fileURLWithPath: $0) as CFURL, nil)
          })
      }
      result(nil)
    case "updateArtworkBytes":
      work.async {
        self.storeArtwork(
          args["trackId"] as? String ?? "",
          source: (args["bytes"] as? FlutterStandardTypedData).flatMap {
            CGImageSourceCreateWithData($0.data as CFData, nil)
          })
      }
      result(nil)
    case "library":
      let items = args["items"] as? [[String: Any]] ?? []
      work.async { self.storeLibrary(items) }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func store(_ args: [String: Any]) {
    let track = args["trackId"] as? String ?? ""
    let sameTrack = track == state["trackId"] as? String
    var queue: [[String: Any]] = []
    if let text = args["queueJson"] as? String, let data = text.data(using: .utf8),
      let items = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
    {
      for item in items.prefix(8) {
        var row: [String: Any] = [
          "title": item["title"] as? String ?? "",
          "artist": item["artist"] as? String ?? "",
          "index": "\(item["queueIndex"] ?? "0")",
          "current": item["isCurrent"] as? Bool ?? false,
          "id": item["id"] as? String ?? "",
        ]
        if let path = item["artworkPath"] as? String, let name = thumbnail(path) {
          row["art"] = name
        } else if let old = (state["queue"] as? [[String: Any]])?.first(where: {
          $0["id"] as? String == row["id"] as? String
        })?["art"] as? String {
          row["art"] = old
        }
        queue.append(row)
      }
    }
    var next: [String: Any] = [
      "trackId": track,
      "title": args["title"] as? String ?? "",
      "artist": args["artist"] as? String ?? "",
      "playing": args["isPlaying"] as? Bool ?? false,
      "favorite": args["isFavorite"] as? Bool ?? false,
      "queue": queue,
    ]
    if sameTrack {
      if let art = state["art"] { next["art"] = art }
      if let color = state["color"] { next["color"] = color }
    }
    state = next
    save()
  }

  private func storeArtwork(_ track: String, source: CGImageSource?) {
    guard let source = source, let folder = folder, track == state["trackId"] as? String,
      let image = Self.square(source, side: 640)
    else { return }
    let name = "now_\(Self.hash(track + (state["title"] as? String ?? ""))).jpg"
    guard let data = UIImage(cgImage: image).jpegData(compressionQuality: 0.86) else { return }
    try? data.write(to: folder.appendingPathComponent(name), options: .atomic)
    // Solo queda la portada de ahora.
    for old in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    where old.hasPrefix("now_") && old != name && old != state["art"] as? String {
      try? FileManager.default.removeItem(at: folder.appendingPathComponent(old))
    }
    state["art"] = name
    state["color"] = Self.color(image)
    save()
    GhostLyricsActivity.artworkChanged(name, color: state["color"] as? Int ?? 0)
  }

  private func storeLibrary(_ items: [[String: Any]]) {
    var rows: [[String: Any]] = []
    for item in items.prefix(24) {
      guard let id = item["id"] as? String, let name = item["name"] as? String else { continue }
      var row: [String: Any] = [
        "id": id, "name": name,
        "subtitle": item["subtitle"] as? String ?? "",
        "kind": item["kind"] as? String ?? "",
      ]
      if let path = item["path"] as? String, let art = thumbnail(path, side: 320, prefix: "t_") {
        row["art"] = art
      }
      rows.append(row)
    }
    guard let data = try? JSONSerialization.data(withJSONObject: rows) else { return }
    if defaults?.data(forKey: "library") == data { return }
    defaults?.set(data, forKey: "library")
    reload()
  }

  private func save() {
    if let data = try? JSONSerialization.data(withJSONObject: state) {
      defaults?.set(data, forKey: "state")
    }
    reload()
  }

  /// Varios cambios seguidos cuentan como uno: iOS limita las recargas.
  private func reload() {
    DispatchQueue.main.async {
      if self.reloadScheduled { return }
      self.reloadScheduled = true
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
        self.reloadScheduled = false
        WidgetCenter.shared.reloadAllTimelines()
        if #available(iOS 18.0, *) {
          ControlCenter.shared.reloadAllControls()
        }
      }
    }
  }

  private func thumbnail(_ path: String, side: Int = 160, prefix: String = "q_") -> String? {
    let key = prefix + path
    if let name = thumbs[key] { return name }
    guard let folder = folder else { return nil }
    let name = prefix + Self.hash(path) + ".jpg"
    let file = folder.appendingPathComponent(name)
    if !FileManager.default.fileExists(atPath: file.path) {
      guard
        let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
        let image = Self.square(source, side: side),
        let data = UIImage(cgImage: image).jpegData(compressionQuality: 0.8)
      else { return nil }
      do { try data.write(to: file, options: .atomic) } catch { return nil }
      trim(folder, prefix: prefix)
    }
    if thumbs.count > 200 { thumbs.removeAll() }
    thumbs[key] = name
    return name
  }

  private func trim(_ folder: URL, prefix: String) {
    let keys: [URLResourceKey] = [.contentModificationDateKey]
    let files = ((try? FileManager.default.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: keys)) ?? [])
      .filter { $0.lastPathComponent.hasPrefix(prefix) }
    if files.count <= 90 { return }
    let sorted = files.sorted {
      let a = (try? $0.resourceValues(forKeys: Set(keys)))?.contentModificationDate ?? .distantPast
      let b = (try? $1.resourceValues(forKeys: Set(keys)))?.contentModificationDate ?? .distantPast
      return a < b
    }
    for file in sorted.prefix(files.count - 60) { try? FileManager.default.removeItem(at: file) }
    thumbs.removeAll()
  }

  /// Portada cuadrada: a las miniaturas de video se les quitan los lados.
  private static func square(_ source: CGImageSource, side: Int) -> CGImage? {
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: side * 2,
    ]
    guard
      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { return nil }
    let edge = min(image.width, image.height)
    let rect = CGRect(
      x: (image.width - edge) / 2, y: (image.height - edge) / 2, width: edge, height: edge)
    guard let cut = image.cropping(to: rect) else { return nil }
    if edge <= side { return cut }
    guard
      let context = CGContext(
        data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { return cut }
    context.interpolationQuality = .high
    context.draw(cut, in: CGRect(x: 0, y: 0, width: side, height: side))
    return context.makeImage() ?? cut
  }

  /// Color principal de la portada, con vida pero sin quemar los ojos.
  private static func color(_ image: CGImage) -> Int {
    let n = 24
    var pixels = [UInt8](repeating: 0, count: n * n * 4)
    let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
      guard
        let context = CGContext(
          data: buffer.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
          space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
      else { return false }
      context.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
      return true
    }
    if !drawn { return 0x6B4DE6 }
    var r = 0.0
    var g = 0.0
    var b = 0.0
    var total = 0.0
    for i in 0..<(n * n) {
      let pr = Double(pixels[i * 4]) / 255
      let pg = Double(pixels[i * 4 + 1]) / 255
      let pb = Double(pixels[i * 4 + 2]) / 255
      let high = max(pr, pg, pb)
      let low = min(pr, pg, pb)
      // Pesan más los colores vivos que los grises.
      let weight = 0.05 + (high - low) * high
      r += pr * weight
      g += pg * weight
      b += pb * weight
      total += weight
    }
    let base = UIColor(red: r / total, green: g / total, blue: b / total, alpha: 1)
    var h: CGFloat = 0
    var s: CGFloat = 0
    var v: CGFloat = 0
    base.getHue(&h, saturation: &s, brightness: &v, alpha: nil)
    let tuned = UIColor(
      hue: h, saturation: s < 0.08 ? s : min(0.85, s * 1.25), brightness: min(0.92, max(0.5, v)),
      alpha: 1)
    var tr: CGFloat = 0
    var tg: CGFloat = 0
    var tb: CGFloat = 0
    tuned.getRed(&tr, green: &tg, blue: &tb, alpha: nil)
    func byte(_ x: CGFloat) -> Int { Int((max(0, min(1, x)) * 255).rounded()) }
    return byte(tr) << 16 | byte(tg) << 8 | byte(tb)
  }

  static func hash(_ text: String) -> String {
    var value: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in text.utf8 { value = (value ^ UInt64(byte)) &* 0x100_0000_01b3 }
    return String(value, radix: 16)
  }
}

// MARK: - Letra en vivo (pantalla de bloqueo e isla dinámica)

/// Tiene que llamarse y ser igual que la de GhostWidgets.swift.
@available(iOS 16.2, *)
struct GhostLyricsAttributes: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    var title: String
    var artist: String
    var line: String
    var next: String
    var playing: Bool
    var favorite: Bool
    var art: String
    var color: Int
    var start: Date
    var end: Date
  }
}

enum GhostLyricsActivity {
  private static var art = ""
  private static var color = 0x6B4DE6

  static func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard #available(iOS 18.0, *) else {
      result(false)
      return
    }
    switch call.method {
    case "supported":
      result(ActivityAuthorizationInfo().areActivitiesEnabled)
    case "update":
      update(call.arguments as? [String: Any] ?? [:])
      result(true)
    case "end":
      end()
      result(true)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  static func artworkChanged(_ name: String, color newColor: Int) {
    guard #available(iOS 18.0, *) else { return }
    DispatchQueue.main.async {
      art = name
      color = newColor
      guard let activity = Activity<GhostLyricsAttributes>.activities.first else { return }
      var state = activity.content.state
      state.art = name
      state.color = newColor
      push(state, to: activity)
    }
  }

  @available(iOS 18.0, *)
  private static func update(_ args: [String: Any]) {
    let position = (args["positionMs"] as? NSNumber)?.doubleValue ?? 0
    let duration = max(1000, (args["durationMs"] as? NSNumber)?.doubleValue ?? 0)
    let start = Date().addingTimeInterval(-position / 1000)
    let state = GhostLyricsAttributes.ContentState(
      title: args["title"] as? String ?? "",
      artist: args["artist"] as? String ?? "",
      line: String((args["line"] as? String ?? "").prefix(180)),
      next: String((args["next"] as? String ?? "").prefix(140)),
      playing: args["playing"] as? Bool ?? false,
      favorite: args["favorite"] as? Bool ?? false,
      art: art,
      color: color,
      start: start,
      end: start.addingTimeInterval(duration / 1000)
    )
    let active = Activity<GhostLyricsAttributes>.activities.filter {
      $0.activityState == .active || $0.activityState == .stale
    }
    if let activity = active.first {
      push(state, to: activity)
      return
    }
    // iOS solo deja empezarla con la app abierta.
    guard state.playing, UIApplication.shared.applicationState == .active,
      ActivityAuthorizationInfo().areActivitiesEnabled
    else { return }
    _ = try? Activity.request(
      attributes: GhostLyricsAttributes(),
      content: ActivityContent(state: state, staleDate: nil)
    )
  }

  @available(iOS 18.0, *)
  private static func push(
    _ state: GhostLyricsAttributes.ContentState, to activity: Activity<GhostLyricsAttributes>
  ) {
    let stale = state.playing ? nil : Date().addingTimeInterval(1800)
    Task { await activity.update(ActivityContent(state: state, staleDate: stale)) }
  }

  @available(iOS 18.0, *)
  private static func end() {
    for activity in Activity<GhostLyricsAttributes>.activities {
      Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }
  }
}
