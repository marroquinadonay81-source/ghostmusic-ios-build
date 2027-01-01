// Widgets de GhostMusic: lo que suena, tu música, uno para elegir, la letra
// en vivo y los botones del Centro de Control. Código propio de GhostMusic.

import ActivityKit
import AppIntents
import SwiftUI
import UIKit
import WidgetKit

// MARK: - Datos compartidos por la app

enum GhostData {
  static let group = "group.com.ghostmusic.ghostMusic.52C7KS49N3"
  static var defaults: UserDefaults? { UserDefaults(suiteName: group) }

  static func json(_ key: String) -> Any? {
    guard let data = defaults?.data(forKey: key) else { return nil }
    return try? JSONSerialization.jsonObject(with: data)
  }

  static func image(_ name: String?) -> UIImage? {
    guard let name = name, !name.isEmpty,
      let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    else { return nil }
    return UIImage(contentsOfFile: base.appendingPathComponent("art/" + name).path)
  }
}

struct GhostRow: Hashable {
  let index: String
  let title: String
  let artist: String
  let art: String
  let current: Bool
}

struct GhostNow {
  var track = ""
  var title = ""
  var artist = ""
  var art = ""
  var color = 0x6B4DE6
  var playing = false
  var favorite = false
  var queue: [GhostRow] = []

  var isEmpty: Bool { title.isEmpty }

  /// Lo que viene después de la canción actual.
  var upcoming: [GhostRow] {
    guard let at = queue.firstIndex(where: { $0.current }) else { return queue }
    return Array(queue.dropFirst(at + 1))
  }

  static func load() -> GhostNow {
    var now = GhostNow()
    guard let raw = GhostData.json("state") as? [String: Any] else { return now }
    now.track = raw["trackId"] as? String ?? ""
    now.title = raw["title"] as? String ?? ""
    now.artist = raw["artist"] as? String ?? ""
    now.art = raw["art"] as? String ?? ""
    now.color = raw["color"] as? Int ?? now.color
    // La app deja dicho cada 40 segundos que sigue viva. Si ya no, la música
    // también se cortó.
    let alive = GhostData.defaults?.double(forKey: "alive") ?? 0
    now.playing =
      (raw["playing"] as? Bool ?? false) && Date().timeIntervalSince1970 - alive < 60
    now.favorite = raw["favorite"] as? Bool ?? false
    now.queue = (raw["queue"] as? [[String: Any]] ?? []).map {
      GhostRow(
        index: $0["index"] as? String ?? "0",
        title: $0["title"] as? String ?? "",
        artist: $0["artist"] as? String ?? "",
        art: $0["art"] as? String ?? "",
        current: $0["current"] as? Bool ?? false)
    }
    return now
  }

  static let sample: GhostNow = {
    var now = GhostNow()
    now.title = "Tu canción"
    now.artist = "Tu artista"
    now.playing = true
    now.favorite = true
    now.queue = [
      GhostRow(index: "0", title: "Tu canción", artist: "Tu artista", art: "", current: true),
      GhostRow(index: "1", title: "La que sigue", artist: "GhostMusic", art: "", current: false),
      GhostRow(index: "2", title: "Otra más", artist: "GhostMusic", art: "", current: false),
      GhostRow(index: "3", title: "Y otra", artist: "GhostMusic", art: "", current: false),
    ]
    return now
  }()
}

struct GhostTile: Hashable, Identifiable {
  let id: String
  let name: String
  let subtitle: String
  let kind: String
  let art: String

  var action: String { id == "fav" ? "favorites" : "open:" + id + "|" + name }

  var symbol: String {
    switch kind {
    case "favorites": return "heart.fill"
    case "playlist": return "music.note.list"
    default: return "music.note"
    }
  }

  static func load() -> [GhostTile] {
    (GhostData.json("library") as? [[String: Any]] ?? []).compactMap {
      guard let id = $0["id"] as? String, let name = $0["name"] as? String else { return nil }
      return GhostTile(
        id: id, name: name, subtitle: $0["subtitle"] as? String ?? "",
        kind: $0["kind"] as? String ?? "", art: $0["art"] as? String ?? "")
    }
  }

  static let favorites = GhostTile(
    id: "fav", name: "Favoritos", subtitle: "Aleatorio", kind: "favorites", art: "")

  static let samples: [GhostTile] = [
    favorites,
    GhostTile(id: "s1", name: "Para el camino", subtitle: "Playlist", kind: "playlist", art: ""),
    GhostTile(id: "s2", name: "Gimnasio", subtitle: "Playlist", kind: "playlist", art: ""),
    GhostTile(id: "s3", name: "De noche", subtitle: "Playlist", kind: "playlist", art: ""),
    GhostTile(id: "s4", name: "Tu canción", subtitle: "Reciente", kind: "song", art: ""),
    GhostTile(id: "s5", name: "Otra más", subtitle: "Reciente", kind: "song", art: ""),
    GhostTile(id: "s6", name: "La de siempre", subtitle: "Reciente", kind: "song", art: ""),
    GhostTile(id: "s7", name: "Y otra", subtitle: "Reciente", kind: "song", art: ""),
  ]
}

extension Color {
  init(ghost value: Int) {
    self.init(
      red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
      blue: Double(value & 0xFF) / 255)
  }

  /// Un color fijo para cada lista que no tiene portada.
  init(ghostSeed text: String) {
    var sum = 7
    for byte in text.utf8 { sum = (sum &* 31 &+ Int(byte)) & 0xFFFFFF }
    self.init(hue: Double(sum % 360) / 360, saturation: 0.62, brightness: 0.72)
  }
}

// MARK: - Piezas

struct GhostArt: View {
  let name: String
  var symbol = "music.note"
  var seed = "ghost"
  var radius: CGFloat = 10

  var body: some View {
    Color.clear
      .aspectRatio(1, contentMode: .fit)
      .overlay {
        if let image = GhostData.image(name) {
          Image(uiImage: image)
            .resizable()
            .widgetAccentedRenderingMode(.fullColor)
            .scaledToFill()
        } else {
          LinearGradient(
            colors: [Color(ghostSeed: seed), Color(ghostSeed: seed).opacity(0.45)],
            startPoint: .topLeading, endPoint: .bottomTrailing
          )
          .overlay {
            Image(systemName: symbol)
              .font(.title3.weight(.semibold))
              .foregroundStyle(.white.opacity(0.9))
          }
        }
      }
      .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
  }
}

/// Fondo con la portada borrosa y su color, como el reproductor de la app.
struct GhostBackdrop: View {
  let art: String
  let color: Int

  var body: some View {
    ZStack {
      Color.black
      if let image = GhostData.image(art) {
        Image(uiImage: image)
          .resizable()
          .scaledToFill()
          .blur(radius: 34, opaque: true)
          .saturation(1.35)
      }
      LinearGradient(
        colors: [Color(ghost: color).opacity(0.42), .black.opacity(0.78)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
    }
  }
}

struct GhostButton: View {
  let action: String
  let symbol: String
  var size: CGFloat = 17
  var filled = false
  var tint: Color = .white

  var body: some View {
    Button(intent: GhostActionIntent(action)) {
      Image(systemName: symbol)
        .font(.system(size: size, weight: .bold))
        .foregroundStyle(filled ? Color.black : tint)
        .frame(width: size * 2.15, height: size * 2.15)
        .background {
          if filled { Circle().fill(.white) } else { Circle().fill(.white.opacity(0.14)) }
        }
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .widgetAccentable(filled)
  }
}

struct GhostTitle: View {
  let title: String
  let artist: String
  var size: Font = .headline

  var body: some View {
    VStack(alignment: .leading, spacing: 1) {
      Text(title)
        .font(size.weight(.bold))
        .foregroundStyle(.white)
        .lineLimit(1)
        .minimumScaleFactor(0.85)
      Text(artist)
        .font(.caption)
        .foregroundStyle(.white.opacity(0.7))
        .lineLimit(1)
    }
  }
}

/// Barritas que dicen que está sonando.
struct GhostBars: View {
  let playing: Bool

  var body: some View {
    Image(systemName: playing ? "waveform" : "pause.fill")
      .font(.caption.weight(.bold))
      .foregroundStyle(.white.opacity(0.85))
  }
}

// MARK: - 1. Lo que suena

struct GhostNowEntry: TimelineEntry {
  let date: Date
  let now: GhostNow
  let tiles: [GhostTile]
}

struct GhostNowProvider: TimelineProvider {
  func placeholder(in context: Context) -> GhostNowEntry {
    GhostNowEntry(date: Date(), now: .sample, tiles: GhostTile.samples)
  }

  func getSnapshot(in context: Context, completion: @escaping (GhostNowEntry) -> Void) {
    completion(entry(preview: context.isPreview))
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<GhostNowEntry>) -> Void) {
    completion(Timeline(entries: [entry(preview: false)], policy: .never))
  }

  private func entry(preview: Bool) -> GhostNowEntry {
    let now = GhostNow.load()
    let tiles = GhostTile.load()
    return GhostNowEntry(
      date: Date(), now: preview && now.isEmpty ? .sample : now,
      tiles: preview && tiles.isEmpty ? GhostTile.samples : tiles)
  }
}

struct GhostNowView: View {
  @Environment(\.widgetFamily) private var family
  let entry: GhostNowEntry

  private var now: GhostNow { entry.now }

  var body: some View {
    Group {
      switch family {
      case .accessoryInline: inline
      case .accessoryCircular: circular
      case .accessoryRectangular: rectangular
      case .systemMedium: medium
      case .systemLarge: large
      default: small
      }
    }
    .containerBackground(for: .widget) {
      GhostBackdrop(art: now.art, color: now.color)
    }
  }

  private var playSymbol: String { now.playing ? "pause.fill" : "play.fill" }
  private var heart: String { now.favorite ? "heart.fill" : "heart" }
  private var mainAction: String { now.isEmpty ? "favorites" : "toggle" }

  private var inline: some View {
    Label(
      now.isEmpty ? "GhostMusic" : "\(now.title) · \(now.artist)",
      systemImage: now.playing ? "waveform" : "music.note")
  }

  private var circular: some View {
    Button(intent: GhostActionIntent(mainAction)) {
      ZStack {
        AccessoryWidgetBackground()
        Image(systemName: playSymbol).font(.title2.weight(.bold))
      }
    }
    .buttonStyle(.plain)
  }

  private var rectangular: some View {
    HStack(spacing: 8) {
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 4) {
          Image(systemName: now.playing ? "waveform" : "music.note")
          Text(now.playing ? "Sonando" : "GhostMusic")
        }
        .font(.caption2.weight(.semibold))
        .opacity(0.75)
        Text(now.isEmpty ? "Poné tus favoritos" : now.title)
          .font(.headline)
          .lineLimit(1)
          .widgetAccentable()
        Text(now.isEmpty ? "Tocá para empezar" : now.artist)
          .font(.caption)
          .lineLimit(1)
          .opacity(0.8)
      }
      Spacer(minLength: 0)
      Button(intent: GhostActionIntent(mainAction)) {
        Image(systemName: playSymbol).font(.title3.weight(.bold)).padding(6)
      }
      .buttonStyle(.plain)
    }
  }

  private var small: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .top) {
        GhostArt(name: now.art, radius: 12)
          .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
        Spacer(minLength: 6)
        VStack(spacing: 6) {
          GhostButton(action: mainAction, symbol: playSymbol, size: 15, filled: true)
          if !now.isEmpty {
            GhostButton(
              action: "favorite", symbol: heart, size: 13,
              tint: now.favorite ? .pink : .white)
          }
        }
      }
      Spacer(minLength: 0)
      GhostTitle(
        title: now.isEmpty ? "Nada sonando" : now.title,
        artist: now.isEmpty ? "Tocá para poner favoritos" : now.artist, size: .subheadline)
    }
  }

  private var medium: some View {
    HStack(spacing: 14) {
      GhostArt(name: now.art, radius: 14)
        .shadow(color: .black.opacity(0.4), radius: 8, y: 4)
      VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .top) {
          GhostTitle(
            title: now.isEmpty ? "Nada sonando" : now.title,
            artist: now.isEmpty ? "Poné tus favoritos" : now.artist)
          Spacer(minLength: 4)
          GhostBars(playing: now.playing)
        }
        Spacer(minLength: 6)
        HStack(spacing: 8) {
          GhostButton(action: "previous", symbol: "backward.fill", size: 14)
          GhostButton(action: mainAction, symbol: playSymbol, size: 18, filled: true)
          GhostButton(action: "next", symbol: "forward.fill", size: 14)
          Spacer(minLength: 0)
          GhostButton(
            action: "favorite", symbol: heart, size: 14, tint: now.favorite ? .pink : .white)
        }
        Spacer(minLength: 6)
        if let next = now.upcoming.first {
          HStack(spacing: 5) {
            Text("Sigue").fontWeight(.bold).opacity(0.55)
            Text(next.title).lineLimit(1).opacity(0.85)
          }
          .font(.caption2)
          .foregroundStyle(.white)
        }
      }
    }
  }

  private var large: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 14) {
        GhostArt(name: now.art, radius: 16)
          .frame(height: 118)
          .shadow(color: .black.opacity(0.4), radius: 10, y: 5)
        VStack(alignment: .leading, spacing: 0) {
          HStack {
            Text(now.playing ? "Sonando" : "En pausa")
              .font(.caption2.weight(.bold))
              .foregroundStyle(.white.opacity(0.6))
            Spacer(minLength: 0)
            GhostBars(playing: now.playing)
          }
          Spacer(minLength: 2)
          GhostTitle(
            title: now.isEmpty ? "Nada sonando" : now.title,
            artist: now.isEmpty ? "Poné tus favoritos" : now.artist, size: .title3)
          Spacer(minLength: 6)
          HStack(spacing: 7) {
            GhostButton(action: "previous", symbol: "backward.fill", size: 13)
            GhostButton(action: mainAction, symbol: playSymbol, size: 17, filled: true)
            GhostButton(action: "next", symbol: "forward.fill", size: 13)
            GhostButton(
              action: "favorite", symbol: heart, size: 13, tint: now.favorite ? .pink : .white)
          }
        }
        .frame(height: 118)
      }
      Text(now.upcoming.isEmpty ? "Tu música" : "A continuación")
        .font(.caption.weight(.bold))
        .foregroundStyle(.white.opacity(0.6))
      if now.upcoming.isEmpty {
        ForEach(entry.tiles.prefix(4)) { tile in
          row(
            art: tile.art, title: tile.name, subtitle: tile.subtitle, symbol: tile.symbol,
            action: tile.action)
        }
      } else {
        ForEach(now.upcoming.prefix(4), id: \.self) { item in
          row(
            art: item.art, title: item.title, subtitle: item.artist, symbol: "music.note",
            action: "queue:" + item.index)
        }
      }
      Spacer(minLength: 0)
    }
  }

  private func row(
    art: String, title: String, subtitle: String, symbol: String, action: String
  ) -> some View {
    Button(intent: GhostActionIntent(action)) {
      HStack(spacing: 10) {
        GhostArt(name: art, symbol: symbol, seed: title, radius: 7).frame(width: 36, height: 36)
        GhostTitle(title: title, artist: subtitle, size: .footnote)
        Spacer(minLength: 0)
        Image(systemName: "play.fill")
          .font(.caption2)
          .foregroundStyle(.white.opacity(0.45))
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}

struct GhostNowWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "GhostNow", provider: GhostNowProvider()) {
      GhostNowView(entry: $0)
    }
    .configurationDisplayName("Lo que suena")
    .description("Tu canción con portada, controles y lo que viene después.")
    .supportedFamilies([
      .systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryCircular,
      .accessoryInline,
    ])
  }
}

// MARK: - 2. Tu música

struct GhostTileView: View {
  let tile: GhostTile
  var wide = false

  var body: some View {
    Button(intent: GhostActionIntent(tile.action)) {
      if wide {
        HStack(spacing: 8) {
          cover(radius: 8).frame(width: 46, height: 46)
          VStack(alignment: .leading, spacing: 1) {
            Text(tile.name)
              .font(.caption.weight(.bold))
              .foregroundStyle(.white)
              .lineLimit(2)
              .minimumScaleFactor(0.85)
            if !tile.subtitle.isEmpty {
              Text(tile.subtitle)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.6))
                .lineLimit(1)
            }
          }
          Spacer(minLength: 0)
        }
        .padding(5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      } else {
        VStack(alignment: .leading, spacing: 5) {
          cover(radius: 12)
          Text(tile.name)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
        }
      }
    }
    .buttonStyle(.plain)
  }

  private func cover(radius: CGFloat) -> some View {
    GhostArt(name: tile.art, symbol: tile.symbol, seed: tile.name, radius: radius)
      .overlay(alignment: .bottomTrailing) {
        if tile.kind == "favorites" && !tile.art.isEmpty {
          Image(systemName: "heart.fill")
            .font(.caption2)
            .foregroundStyle(.pink)
            .padding(4)
            .background(.black.opacity(0.55), in: Circle())
            .padding(3)
        }
      }
  }
}

struct GhostLibraryView: View {
  @Environment(\.widgetFamily) private var family
  let entry: GhostNowEntry

  private var tiles: [GhostTile] { entry.tiles.isEmpty ? [.favorites] : entry.tiles }

  var body: some View {
    Group {
      if family == .systemLarge { large } else { medium }
    }
    .containerBackground(for: .widget) {
      GhostBackdrop(art: entry.now.art, color: entry.now.color)
    }
  }

  private var header: some View {
    HStack {
      Text("Tu música").font(.subheadline.weight(.bold)).foregroundStyle(.white)
      Spacer()
      Button(intent: GhostActionIntent("resume")) {
        Label("Seguir", systemImage: "play.fill")
          .font(.caption.weight(.bold))
          .foregroundStyle(.black)
          .padding(.horizontal, 10)
          .padding(.vertical, 4)
          .background(.white, in: Capsule())
      }
      .buttonStyle(.plain)
      .widgetAccentable()
    }
  }

  private var medium: some View {
    VStack(spacing: 10) {
      header
      HStack(alignment: .top, spacing: 10) {
        ForEach(tiles.prefix(4)) { GhostTileView(tile: $0) }
        ForEach(0..<max(0, 4 - tiles.count), id: \.self) { _ in Color.clear }
      }
    }
  }

  private var large: some View {
    VStack(spacing: 10) {
      header
      LazyVGrid(
        columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8
      ) {
        ForEach(tiles.prefix(8)) { GhostTileView(tile: $0, wide: true).frame(height: 58) }
      }
      Spacer(minLength: 0)
    }
  }
}

struct GhostLibraryWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "GhostLibrary", provider: GhostNowProvider()) {
      GhostLibraryView(entry: $0)
    }
    .configurationDisplayName("Tu música")
    .description("Favoritos, tus playlists y lo último que escuchaste, a un toque.")
    .supportedFamilies([.systemMedium, .systemLarge])
  }
}

// MARK: - 3. Uno para elegir

struct GhostTileEntity: AppEntity {
  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Playlist"
  static var defaultQuery = GhostTileQuery()

  let id: String
  let name: String

  var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct GhostTileQuery: EntityQuery {
  private func all() -> [GhostTileEntity] {
    let tiles = GhostTile.load().filter { $0.kind != "song" }
    return (tiles.isEmpty ? [GhostTile.favorites] : tiles).map {
      GhostTileEntity(id: $0.id, name: $0.name)
    }
  }

  func entities(for identifiers: [String]) async throws -> [GhostTileEntity] {
    all().filter { identifiers.contains($0.id) }
  }

  func suggestedEntities() async throws -> [GhostTileEntity] { all() }

  func defaultResult() async -> GhostTileEntity? { all().first }
}

struct GhostPickIntent: WidgetConfigurationIntent {
  static var title: LocalizedStringResource = "Elegir playlist"
  static var description = IntentDescription("La playlist que querés tener a mano.")

  @Parameter(title: "Playlist")
  var tile: GhostTileEntity?
}

struct GhostPickEntry: TimelineEntry {
  let date: Date
  let tile: GhostTile
}

struct GhostPickProvider: AppIntentTimelineProvider {
  func placeholder(in context: Context) -> GhostPickEntry {
    GhostPickEntry(date: Date(), tile: .favorites)
  }

  func snapshot(for configuration: GhostPickIntent, in context: Context) async -> GhostPickEntry {
    entry(configuration)
  }

  func timeline(
    for configuration: GhostPickIntent, in context: Context
  ) async -> Timeline<GhostPickEntry> {
    Timeline(entries: [entry(configuration)], policy: .never)
  }

  private func entry(_ configuration: GhostPickIntent) -> GhostPickEntry {
    let tiles = GhostTile.load()
    let tile = tiles.first { $0.id == configuration.tile?.id } ?? tiles.first ?? .favorites
    return GhostPickEntry(date: Date(), tile: tile)
  }
}

struct GhostPickView: View {
  @Environment(\.widgetFamily) private var family
  let entry: GhostPickEntry

  var body: some View {
    Button(intent: GhostActionIntent(entry.tile.action)) {
      if family == .accessoryCircular {
        ZStack {
          AccessoryWidgetBackground()
          Image(systemName: entry.tile.symbol).font(.title2.weight(.bold))
        }
      } else {
        VStack(alignment: .leading, spacing: 2) {
          HStack {
            Image(systemName: entry.tile.symbol)
              .font(.headline)
              .foregroundStyle(entry.tile.kind == "favorites" ? .pink : .white)
            Spacer()
            Image(systemName: "play.fill")
              .font(.system(size: 14, weight: .bold))
              .foregroundStyle(.black)
              .frame(width: 34, height: 34)
              .background(.white, in: Circle())
              .widgetAccentable()
          }
          Spacer(minLength: 0)
          GhostTitle(title: entry.tile.name, artist: entry.tile.subtitle, size: .title3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
      }
    }
    .buttonStyle(.plain)
    .containerBackground(for: .widget) {
      ZStack {
        if let image = GhostData.image(entry.tile.art) {
          Image(uiImage: image).resizable().scaledToFill()
        } else {
          LinearGradient(
            colors: [Color(ghostSeed: entry.tile.name), .black],
            startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        LinearGradient(
          colors: [.black.opacity(0.25), .clear, .black.opacity(0.85)],
          startPoint: .top, endPoint: .bottom)
      }
    }
  }
}

struct GhostPickWidget: Widget {
  var body: some WidgetConfiguration {
    AppIntentConfiguration(
      kind: "GhostPick", intent: GhostPickIntent.self, provider: GhostPickProvider()
    ) {
      GhostPickView(entry: $0)
    }
    .configurationDisplayName("Una playlist a mano")
    .description("Elegí una playlist y ponela con un toque.")
    .supportedFamilies([.systemSmall, .accessoryCircular])
  }
}

// MARK: - 4. El fantasmita pixelado

/// Los fondos que cambian al tocar al fantasmita.
struct GhostPixelTheme {
  let swatch: Int
  let top: Int
  let bottom: Int
  let bezel: Int
  let dark: Int
  let glow: Int

  /// En el fondo negro el borde oscuro no se ve: lleva un brillito.
  var halo: Bool { swatch == 0x24212B }

  static let all: [GhostPixelTheme] = [
    // Blanco, verde, negro, rojo, azul y rosado.
    GhostPixelTheme(
      swatch: 0xFFFFFF, top: 0xFFFFFF, bottom: 0xDDD9EA, bezel: 0x6B6390, dark: 0x3A2E56,
      glow: 0xCFC8EE),
    GhostPixelTheme(
      swatch: 0x5FD08F, top: 0xB4F3CE, bottom: 0x5CC78B, bezel: 0x2E7A53, dark: 0x1D4A35,
      glow: 0xA9F0C6),
    GhostPixelTheme(
      swatch: 0x24212B, top: 0x3B3746, bottom: 0x17151C, bezel: 0x625A7C, dark: 0x57506C,
      glow: 0xCFC8EE),
    GhostPixelTheme(
      swatch: 0xE84855, top: 0xFF9A9A, bottom: 0xDB4450, bezel: 0x8E1F2C, dark: 0x5C1620,
      glow: 0xFFB5B5),
    GhostPixelTheme(
      swatch: 0x4C8FE6, top: 0xA9D2FF, bottom: 0x4C8FE6, bezel: 0x26569C, dark: 0x1B3765,
      glow: 0xB4D7FF),
    GhostPixelTheme(
      swatch: 0xF286B6, top: 0xFFD0E4, bottom: 0xF08AB8, bezel: 0xAF487B, dark: 0x6B2549,
      glow: 0xFFC6DE),
  ]

  static func index(_ slot: GhostPixelSlot) -> Int {
    let saved = GhostData.defaults?.integer(forKey: slot.themeKey) ?? 0
    return all.indices.contains(saved) ? saved : 0
  }
}

/// Los personajes.
enum GhostPixelPet {
  case ghost
  case cat
  case skull
  case spike

  private static let swayFrames = [0, 1, 3, 4]

  /// El gatito, la calavera y Spike descansan cuando no hay música.
  func image(_ mood: GhostPixelMood, beat: Int = 0) -> UIImage {
    switch (self, mood) {
    case (.ghost, .dance(let left)): return left ? GhostPixels.ghostDance : GhostPixels.ghostSing
    case (.ghost, _): return GhostPixels.ghost
    case (.cat, .still): return GhostPixels.catAsleep
    case (.cat, .sway(let left)): return left ? GhostPixels.cat : GhostPixels.catWag
    case (.cat, .dance(let left)): return left ? GhostPixels.catHappy : GhostPixels.catHappyWag
    case (.skull, .still): return GhostPixels.skullAsleep
    case (.skull, .sway(let left)): return left ? GhostPixels.skullLeft : GhostPixels.skullRight
    case (.skull, .dance(let left)): return left ? GhostPixels.skullDance : GhostPixels.skullSing
    case (.spike, .still): return GhostPixels.spikeSit
    case (.spike, .sway):
      return GhostPixels.spikeDance[Self.swayFrames[abs(beat) % Self.swayFrames.count]]
    case (.spike, .dance):
      return GhostPixels.spikeDance[abs(beat) % GhostPixels.spikeDance.count]
    }
  }

  /// En blanco y transparente, para la pantalla de bloqueo.
  func lock(_ mood: GhostPixelMood, beat: Int = 0) -> UIImage {
    switch (self, mood) {
    case (.ghost, .dance(let left)): return left ? GhostLock.ghostDance : GhostLock.ghostSing
    case (.ghost, _): return GhostLock.ghost
    case (.cat, .still): return GhostLock.catAsleep
    case (.cat, .sway(let left)): return left ? GhostLock.cat : GhostLock.catWag
    case (.cat, .dance(let left)): return left ? GhostLock.catHappy : GhostLock.catHappyWag
    case (.skull, .still): return GhostLock.skullAsleep
    case (.skull, .sway(let left)): return left ? GhostLock.skullLeft : GhostLock.skullRight
    case (.skull, .dance(let left)): return left ? GhostLock.skullDance : GhostLock.skullSing
    case (.spike, .still): return GhostLock.spikeSit
    case (.spike, .sway):
      return GhostLock.spikeDance[Self.swayFrames[abs(beat) % Self.swayFrames.count]]
    case (.spike, .dance):
      return GhostLock.spikeDance[abs(beat) % GhostLock.spikeDance.count]
    }
  }

  /// El mismo dibujo en los cuatro verdes de la consolita.
  func green(_ mood: GhostPixelMood, beat: Int = 0) -> UIImage {
    switch (self, mood) {
    case (.ghost, .dance(let left)): return left ? GhostGreen.ghostDance : GhostGreen.ghostSing
    case (.ghost, _): return GhostGreen.ghost
    case (.cat, .still): return GhostGreen.catAsleep
    case (.cat, .sway(let left)): return left ? GhostGreen.cat : GhostGreen.catWag
    case (.cat, .dance(let left)): return left ? GhostGreen.catHappy : GhostGreen.catHappyWag
    case (.skull, .still): return GhostGreen.skullAsleep
    case (.skull, .sway(let left)): return left ? GhostGreen.skullLeft : GhostGreen.skullRight
    case (.skull, .dance(let left)): return left ? GhostGreen.skullDance : GhostGreen.skullSing
    case (.spike, .still): return GhostGreen.spikeSit
    case (.spike, .sway):
      return GhostGreen.spikeDance[Self.swayFrames[abs(beat) % Self.swayFrames.count]]
    case (.spike, .dance):
      return GhostGreen.spikeDance[abs(beat) % GhostGreen.spikeDance.count]
    }
  }
}

/// Cada widget pixelado. Cada uno guarda su propio color de fondo.
enum GhostPixelSlot: String {
  case ghost = "GhostPixel"
  case cat = "GhostPixelCat"
  case skull = "GhostPixelSkull"
  case spike = "GhostPixelSpike"
  case ghostConsole = "GhostConsole"
  case catConsole = "GhostConsoleCat"
  case skullConsole = "GhostConsoleSkull"
  case spikeConsole = "GhostConsoleSpike"

  var kind: String { rawValue }

  var pet: GhostPixelPet {
    switch self {
    case .ghost, .ghostConsole: return .ghost
    case .cat, .catConsole: return .cat
    case .skull, .skullConsole: return .skull
    case .spike, .spikeConsole: return .spike
    }
  }

  var isConsole: Bool {
    switch self {
    case .ghost, .cat, .skull, .spike: return false
    default: return true
    }
  }

  var themeKey: String {
    switch self {
    case .ghost: return "pixel_theme"
    case .cat: return "pixel_cat_theme"
    default: return "pixel_theme_" + rawValue
    }
  }
}

/// Cómo está el personaje según lo que suena en ese momento.
enum GhostPixelMood: Equatable {
  /// En pausa.
  case still
  /// Parte tranquila: se mece de un lado al otro.
  case sway(left: Bool)
  /// Parte movida: salta y canta.
  case dance(left: Bool)

  init(playing: Bool, levels: [Int], beat: Int) {
    guard playing else {
      self = .still
      return
    }
    let left = beat % 2 == 0
    let energy = Double(levels.reduce(0, +)) / Double(max(1, levels.count))
    self = energy >= 3.2 ? .dance(left: left) : .sway(left: left)
  }

  var tilt: Double {
    switch self {
    case .still: return 0
    case .sway(let left): return left ? -2.5 : 2.5
    case .dance(let left): return left ? -7 : 7
    }
  }

  /// Cuánto se despega del piso.
  var hop: CGFloat {
    if case .dance(let left) = self { return left ? 4 : 1 }
    return 0
  }
}

/// Cambia el fondo sin abrir la app. Con -1 pasa al color que sigue.
struct GhostPixelThemeIntent: AppIntent {
  static var title: LocalizedStringResource = "Cambiar el fondo del widget"
  static var isDiscoverable: Bool = false

  @Parameter(title: "Color")
  var index: Int

  @Parameter(title: "Widget")
  var slot: String

  init() {
    index = -1
    slot = GhostPixelSlot.ghost.rawValue
  }

  init(_ slot: GhostPixelSlot, index: Int = -1) {
    self.index = index
    self.slot = slot.rawValue
  }

  func perform() async throws -> some IntentResult {
    let count = GhostPixelTheme.all.count
    let who = GhostPixelSlot(rawValue: slot) ?? .ghost
    let next = index < 0 ? (GhostPixelTheme.index(who) + 1) % count : min(index, count - 1)
    GhostData.defaults?.set(next, forKey: who.themeKey)
    WidgetCenter.shared.reloadTimelines(ofKind: who.kind)
    return .result()
  }
}

/// Dibujos hechos cuadrito por cuadrito.
enum GhostPixels {
  static let ghostRows = [
    ".....ddddddd......",
    "...ddppppppddd....",
    "..ddkkkkkkkkkdd...",
    "..dkwwwwwwwwwkd...",
    ".dkwwwwwwwwwwskd..",
    "ddkwwwwwwwwwwskdd.",
    "dpkwwwkwwwwkwskdd.",
    "dpkwwkkwwwkkwskdd.",
    "ddkwwkkwwwkkwskdd.",
    ".dkwrrwkwkwrrskd..",
    "..kwwwwwkwwwwsk...",
    ".kwwkwwwwwwwkwsk..",
    ".kwwkwwwwwwwkssk..",
    "..kkwwwwwwwwwkkkk.",
    "...kwwwwwwwwwssswk",
    "...kwwwwwwwwwwssk.",
    "....kwwwswwwsskk..",
    ".....kkkkkkkkk....",
  ]

  /// Bailando: canta, levanta el brazo y le salen notas.
  static let ghostDanceRows = [
    ".....ddddddd...nnn",
    "...ddppppppddd.n.n",
    "..ddkkkkkkkkkddn.n",
    "..dkwwwwwwwwwkd...",
    ".dkwwwwwwwwwwskd..",
    "ddkwwwwwwwwwwskdd.",
    "dpkwwwkwwwwkwskdd.",
    "dpkwwkkwwwkkwskdd.",
    "kdkwwkkwwwkkwskdd.",
    "kwkwrrwkkkwrrskd..",
    "kwwwwwwkrkwwwsk...",
    ".kwwwwwwkwwwkwsk..",
    "..kwwwwwwwwwkssk..",
    "..kkwwwwwwwwwkkkk.",
    "...kwwwwwwwwwssswk",
    "...kwwwwwwwwwwssk.",
    "....kwwwswwwsskk..",
    ".....kkkkkkkkk....",
  ]

  static let ghostSingRows = [
    "nnn..ddddddd......",
    "n.nddppppppddd....",
    "n.ddkkkkkkkkkdd...",
    "..dkwwwwwwwwwkd...",
    ".dkwwwwwwwwwwskd..",
    "ddkwwwwwwwwwwskdd.",
    "dpkwwwkwwwwkwskdd.",
    "dpkwwkkwwwkkwskdd.",
    "ddkwwkkwwwkkwskdd.",
    ".dkwrrwkkkwrrskd..",
    "..kwwwwkrkwwwsk...",
    ".kwwkwwwkwwwkwsk..",
    ".kwwkwwwwwwwkssk..",
    "..kkwwwwwwwwwkkkk.",
    "...kwwwwwwwwwssswk",
    "...kwwwwwwwwwwssk.",
    "....kwwwswwwsskk..",
    ".....kkkkkkkkk....",
  ]

  static let skullLeftRows = [
    "....ddddddddd.....",
    "..ddpppppppppdd...",
    ".ddkkkkkkkkkkkdd..",
    ".dkwwwwwwwwwwwkd..",
    ".kwwwwwwwwwwwwsk..",
    "dkwwwwwwwwwwwwskd.",
    "pkwkkkkwwwkkkkskp.",
    "pkwkgkkwwwkgkkskp.",
    "pkwkgkkwkwkgkkskp.",
    "dkwkkkkwkwkkkkskd.",
    ".kwwwwwwwwwwwssk..",
    "..kkkwwwwwwwkkk...",
    "....kwkwkwkwk.....",
    "....kwwwwwwwk.....",
    "...kkkkkkkkkkk....",
    "..kwwkwwwwwkwwk...",
    "..kwkwkkkkkwkwk...",
    "...k.kkkkkkk.k....",
  ]

  static let skullRightRows = [
    "....ddddddddd.....",
    "..ddpppppppppdd...",
    ".ddkkkkkkkkkkkdd..",
    ".dkwwwwwwwwwwwkd..",
    ".kwwwwwwwwwwwwsk..",
    "dkwwwwwwwwwwwwskd.",
    "pkwkkkkwwwkkkkskp.",
    "pkwkkgkwwwkkgkskp.",
    "pkwkkgkwkwkkgkskp.",
    "dkwkkkkwkwkkkkskd.",
    ".kwwwwwwwwwwwssk..",
    "..kkkwwwwwwwkkk...",
    "....kwkwkwkwk.....",
    "....kwwwwwwwk.....",
    "...kkkkkkkkkkk....",
    "..kwwkwwwwwkwwk...",
    "..kwkwkkkkkwkwk...",
    "...k.kkkkkkk.k....",
  ]

  static let skullDanceRows = [
    "....ddddddddd..nnn",
    "..ddpppppppppddn.n",
    ".ddkkkkkkkkkkkddn.",
    ".dkwwwwwwwwwwwkd..",
    ".kwwwwwwwwwwwwsk..",
    "dkwwwwwwwwwwwwskd.",
    "pkwkkkkwwwkkkkskp.",
    "pkwkggkwwwkggkskp.",
    "pkwkggkwkwkggkskp.",
    "dkwkkkkwkwkkkkskd.",
    ".kwwwwwwwwwwwssk..",
    "..kkkwwwwwwwkkk...",
    "....kwkwkwkwk.....",
    "....kkrrrrrkk.....",
    "....kwkwkwkwk.....",
    "..kkkkkkkkkkkkk...",
    "..kwkwwwwwwwkwk...",
    "...kkkkkkkkkkk....",
  ]

  static let skullSingRows = [
    "nn..ddddddddd.....",
    "n.ddpppppppppdd...",
    ".ddkkkkkkkkkkkdd..",
    ".dkwwwwwwwwwwwkd..",
    ".kwwwwwwwwwwwwsk..",
    "dkwwwwwwwwwwwwskd.",
    "pkwkkkkwwwkkkkskp.",
    "pkwkggkwwwkggkskp.",
    "pkwkggkwkwkggkskp.",
    "dkwkkkkwkwkkkkskd.",
    ".kwwwwwwwwwwwssk..",
    "..kkkwwwwwwwkkk...",
    "....kwkwkwkwk.....",
    "....kkrrrrrkk.....",
    "....kwkwkwkwk.....",
    "..kkkkkkkkkkkkk...",
    "..kwkwwwwwwwkwk...",
    "...kkkkkkkkkkk....",
  ]

  static let skullAsleepRows = [
    "....ddddddddd.....",
    "..ddpppppppppdd...",
    ".ddkkkkkkkkkkkdd..",
    ".dkwwwwwwwwwwwkd..",
    ".kwwwwwwwwwwwwsk..",
    "dkwwwwwwwwwwwwskd.",
    "pkwwwwwwwwwwwwskp.",
    "pkwwwwwwwwwwwwskp.",
    "pkwkkkkwkwkkkkskp.",
    "dkwwwwwwkwwwwwskd.",
    ".kwwwwwwwwwwwssk..",
    "..kkkwwwwwwwkkk...",
    "....kwkwkwkwk.....",
    "....kwwwwwwwk.....",
    "...kkkkkkkkkkk....",
    "..kwwkwwwwwkwwk...",
    "..kwkwkkkkkwkwk...",
    "...k.kkkkkkk.k....",
  ]

  static let heartRows = [
    ".kk.kk.",
    "kllkllk",
    "kwllllk",
    "kllllsk",
    ".kllsk.",
    "..ksk..",
    "...k...",
  ]

  static let catRows = [
    "..kk........kk....",
    ".kbbk......kbbk...",
    ".kbrbkddddkbrbk...",
    ".kbrbdppppdbrbk...",
    ".kbbbbbbbbbbbbk...",
    "kbbbhbbbbbbhbbbk..",
    "dbbbbbbbbbbbbbbd..",
    "pbbyykbbbbkyybbp..",
    "pbbyykbbbbkyybbp..",
    "dbbbbbbrrbbbbbbd..",
    ".kbbbbkbbkbbbbk...",
    "..kkbbbbbbbbkk.kk.",
    "...kbbbbbbbbk.kbbk",
    "..kbbbbhhbbbbk.kbk",
    "..kbbbhhhhbbbk.kbk",
    "..kbbbhhhhbbbkkbbk",
    "..kbbkbbbbkbbbbbk.",
    "...kkkkkkkkkkkkk..",
  ]

  /// Mueve la cola; en lo movido, además, cierra los ojos de contento.
  static let catWagRows = [
    "..kk........kk....",
    ".kbbk......kbbk...",
    ".kbrbkddddkbrbk...",
    ".kbrbdppppdbrbk...",
    ".kbbbbbbbbbbbbk...",
    "kbbbhbbbbbbhbbbk..",
    "dbbbbbbbbbbbbbbd..",
    "pbbyykbbbbkyybbp..",
    "pbbyykbbbbkyybbp..",
    "dbbbbbbrrbbbbbbd..",
    ".kbbbbkbbkbbbbk...",
    "..kkbbbbbbbbkk....",
    "...kbbbbbbbbk.kkk.",
    "..kbbbbhhbbbbkbbbk",
    "..kbbbhhhhbbbkkkbk",
    "..kbbbhhhhbbbkkbbk",
    "..kbbkbbbbkbbbbbk.",
    "...kkkkkkkkkkkkk..",
  ]

  static let catHappyRows = [
    "..kk........kk.nnn",
    ".kbbk......kbbkn.n",
    ".kbrbkddddkbrbkn.n",
    ".kbrbdppppdbrbk...",
    ".kbbbbbbbbbbbbk...",
    "kbbbhbbbbbbhbbbk..",
    "dbbbbbbbbbbbbbbd..",
    "pbbkbbbbbbbbkbbp..",
    "pbkbkbbbbbbkbkbp..",
    "dbbbbbbrrbbbbbbd..",
    ".kbbbbkbbkbbbbk...",
    "..kkbbbbbbbbkk.kk.",
    "...kbbbbbbbbk.kbbk",
    "..kbbbbhhbbbbk.kbk",
    "..kbbbhhhhbbbk.kbk",
    "..kbbbhhhhbbbkkbbk",
    "..kbbkbbbbkbbbbbk.",
    "...kkkkkkkkkkkkk..",
  ]

  static let catHappyWagRows = [
    "..kk........kk....",
    ".kbbk......kbbk...",
    ".kbrbkddddkbrbk...",
    ".kbrbdppppdbrbk...",
    ".kbbbbbbbbbbbbk...",
    "kbbbhbbbbbbhbbbk..",
    "dbbbbbbbbbbbbbbd..",
    "pbbkbbbbbbbbkbbp..",
    "pbkbkbbbbbbkbkbp..",
    "dbbbbbbrrbbbbbbd..",
    ".kbbbbkbbkbbbbk...",
    "..kkbbbbbbbbkk....",
    "...kbbbbbbbbk.kkk.",
    "..kbbbbhhbbbbkbbbk",
    "..kbbbhhhhbbbkkkbk",
    "..kbbbhhhhbbbkkbbk",
    "..kbbkbbbbkbbbbbk.",
    "...kkkkkkkkkkkkk..",
  ]

  static let catAsleepRows = [
    "..kk........kk....",
    ".kbbk......kbbk...",
    ".kbrbkddddkbrbk...",
    ".kbrbdppppdbrbk...",
    ".kbbbbbbbbbbbbk...",
    "kbbbhbbbbbbhbbbk..",
    "dbbbbbbbbbbbbbbd..",
    "pbbbbbbbbbbbbbbp..",
    "pbbkkkbbbbkkkbbp..",
    "dbbbbbbrrbbbbbbd..",
    ".kbbbbkbbkbbbbk...",
    "..kkbbbbbbbbkk.kk.",
    "...kbbbbbbbbk.kbbk",
    "..kbbbbhhbbbbk.kbk",
    "..kbbbhhhhbbbk.kbk",
    "..kbbbhhhhbbbkkbbk",
    "..kbbkbbbbkbbbbbk.",
    "...kkkkkkkkkkkkk..",
  ]

  private static let catColors: [Character: Int] = [
    "k": 0x17131F, "b": 0x3F3854, "h": 0x5D5478, "y": 0xF7DC7E, "r": 0xF0A3B7, "d": 0x6A4FC0,
    "p": 0xA78BFA, "n": 0x7C5CE0,
  ]

  private static let ghostColors: [Character: Int] = [
    "k": 0x231C30, "d": 0x3A2E56, "p": 0x8374BE, "w": 0xFFFFFF, "s": 0xCECBE6, "r": 0xF0A3B7,
    "n": 0x7C5CE0,
  ]

  static let cat = draw(catRows, catColors)
  static let catAsleep = draw(catAsleepRows, catColors)
  private static let skullColors: [Character: Int] = [
    "k": 0x231C30, "d": 0x9E2238, "p": 0xFF6B7A, "w": 0xF7F2E6, "s": 0xD5CBB6, "g": 0xFF4D6D,
    "r": 0xB3263A, "n": 0xE23B4E,
  ]

  static let skullLeft = draw(skullLeftRows, skullColors)
  static let skullRight = draw(skullRightRows, skullColors)
  static let skullDance = draw(skullDanceRows, skullColors)
  static let skullSing = draw(skullSingRows, skullColors)
  static let skullAsleep = draw(skullAsleepRows, skullColors)
  static let catWag = draw(catWagRows, catColors)
  static let catHappy = draw(catHappyRows, catColors)
  static let catHappyWag = draw(catHappyWagRows, catColors)
  static let ghost = draw(ghostRows, ghostColors)
  static let ghostDance = draw(ghostDanceRows, ghostColors)
  static let ghostSing = draw(ghostSingRows, ghostColors)
  static let spikeSit = sprite("spike_sit")
  static let spikeDance = (0..<6).map { sprite("spike_dance_\($0)") }

  static func sprite(_ name: String) -> UIImage {
    if let img = UIImage(named: name, in: .main, with: nil) { return img }
    if let path = Bundle.main.path(forResource: name, ofType: "png"),
      let img = UIImage(contentsOfFile: path)
    {
      return img
    }
    return ghost
  }
  static let heart = draw(
    heartRows, ["k": 0x231C30, "l": 0xF1EDFB, "w": 0xFFFFFF, "s": 0xCFC7E2])
  static let heartOn = draw(
    heartRows, ["k": 0x231C30, "l": 0xFF5C8A, "w": 0xFFD3E0, "s": 0xD93A6B])

  static func draw(_ rows: [String], _ colors: [Character: Int]) -> UIImage {
    let cell = 10
    let columns = rows.map { $0.count }.max() ?? 1
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = false
    let size = CGSize(width: columns * cell, height: rows.count * cell)
    return UIGraphicsImageRenderer(size: size, format: format).image { context in
      for (y, row) in rows.enumerated() {
        for (x, key) in row.enumerated() {
          guard let value = colors[key] else { continue }
          UIColor(Color(ghost: value)).setFill()
          context.fill(CGRect(x: x * cell, y: y * cell, width: cell, height: cell))
        }
      }
    }
  }
}

/// Los personajes en los verdes de una pantallita vieja.
enum GhostGreen {
  static let light = 0xBFE3A9
  static let mist = 0x93C48C
  static let leaf = 0x4C8A5B
  static let night = 0x1C3A2B

  private static let catTones: [Character: Int] = [
    "k": night, "b": leaf, "h": mist, "y": light, "r": mist, "d": night, "p": mist, "n": night,
  ]
  private static let pale: [Character: Int] = [
    "k": night, "d": leaf, "p": mist, "w": 0xE2F5D2, "s": mist, "r": mist, "g": light, "n": night,
  ]

  static let ghost = GhostPixels.draw(GhostPixels.ghostRows, pale)
  static let ghostDance = GhostPixels.draw(GhostPixels.ghostDanceRows, pale)
  static let ghostSing = GhostPixels.draw(GhostPixels.ghostSingRows, pale)
  static let cat = GhostPixels.draw(GhostPixels.catRows, catTones)
  static let catWag = GhostPixels.draw(GhostPixels.catWagRows, catTones)
  static let catHappy = GhostPixels.draw(GhostPixels.catHappyRows, catTones)
  static let catHappyWag = GhostPixels.draw(GhostPixels.catHappyWagRows, catTones)
  static let catAsleep = GhostPixels.draw(GhostPixels.catAsleepRows, catTones)
  static let skullLeft = GhostPixels.draw(GhostPixels.skullLeftRows, pale)
  static let skullRight = GhostPixels.draw(GhostPixels.skullRightRows, pale)
  static let skullDance = GhostPixels.draw(GhostPixels.skullDanceRows, pale)
  static let skullSing = GhostPixels.draw(GhostPixels.skullSingRows, pale)
  static let skullAsleep = GhostPixels.draw(GhostPixels.skullAsleepRows, pale)
  static let spikeSit = GhostPixels.sprite("spike_green_sit")
  static let spikeDance = (0..<6).map { GhostPixels.sprite("spike_green_dance_\($0)") }
}

/// La pantalla de bloqueo no usa colores: solo cuenta qué tan claro es cada
/// cuadrito. Lo negro queda transparente y se ve el fondo de pantalla.
enum GhostLock {
  private static let pale: [Character: Int] = [
    "d": 0x8A8A8A, "p": 0xB4B4B4, "w": 0xFFFFFF, "s": 0xC8C8C8, "r": 0x9A9A9A, "g": 0xFFFFFF,
    "n": 0xE0E0E0,
  ]
  private static let catTones: [Character: Int] = [
    "b": 0xF2F2F2, "h": 0xC4C4C4, "r": 0x8A8A8A, "d": 0x8A8A8A, "p": 0xB4B4B4, "n": 0xE0E0E0,
  ]

  static let ghost = GhostPixels.draw(GhostPixels.ghostRows, pale)
  static let ghostDance = GhostPixels.draw(GhostPixels.ghostDanceRows, pale)
  static let ghostSing = GhostPixels.draw(GhostPixels.ghostSingRows, pale)
  static let cat = GhostPixels.draw(GhostPixels.catRows, catTones)
  static let catWag = GhostPixels.draw(GhostPixels.catWagRows, catTones)
  static let catHappy = GhostPixels.draw(GhostPixels.catHappyRows, catTones)
  static let catHappyWag = GhostPixels.draw(GhostPixels.catHappyWagRows, catTones)
  static let catAsleep = GhostPixels.draw(GhostPixels.catAsleepRows, catTones)
  static let skullLeft = GhostPixels.draw(GhostPixels.skullLeftRows, pale)
  static let skullRight = GhostPixels.draw(GhostPixels.skullRightRows, pale)
  static let skullDance = GhostPixels.draw(GhostPixels.skullDanceRows, pale)
  static let skullSing = GhostPixels.draw(GhostPixels.skullSingRows, pale)
  static let skullAsleep = GhostPixels.draw(GhostPixels.skullAsleepRows, pale)
  static let spikeSit = GhostPixels.sprite("spike_lock_sit")
  static let spikeDance = (0..<6).map { GhostPixels.sprite("spike_lock_dance_\($0)") }
}

struct GhostPixelImage: View {
  let image: UIImage

  var body: some View {
    Image(uiImage: image)
      .resizable()
      .interpolation(.none)
      .widgetAccentedRenderingMode(.fullColor)
      .aspectRatio(contentMode: .fit)
  }
}

/// La sombrita de cuadros bajo el personaje.
struct GhostPixelShadow: View {
  let color: Color

  var body: some View {
    Canvas { context, size in
      let cell = size.width / 18
      for row in 0..<3 {
        var column = 3 + row
        while column <= 13 - row {
          let rect = CGRect(
            x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell)
          context.fill(Path(rect), with: .color(color))
          column += 2
        }
      }
    }
    .aspectRatio(6, contentMode: .fit)
  }
}

/// El personaje se toca para pasar de color; los cuadritos van directo a uno.
struct GhostPixelBuddy: View {
  let slot: GhostPixelSlot
  let mood: GhostPixelMood
  let theme: GhostPixelTheme
  let selected: Int
  let swatch: CGFloat
  var beat = 0
  /// En el cuadrito no caben los colores: ahí se cambia tocando al personaje.
  var chips = true

  var body: some View {
    VStack(spacing: 6) {
      Button(intent: GhostPixelThemeIntent(slot)) {
        VStack(spacing: 2) {
          GhostPixelImage(image: slot.pet.image(mood, beat: beat))
            .shadow(color: .white.opacity(theme.halo ? 0.55 : 0), radius: 1.2)
            .rotationEffect(.degrees(mood.tilt), anchor: .bottom)
            .offset(y: -mood.hop)
            .animation(.easeInOut(duration: 1.4), value: mood)
          GhostPixelShadow(color: Color(ghost: theme.dark).opacity(0.45))
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      if chips {
        HStack(spacing: swatch * 0.5) {
          ForEach(GhostPixelTheme.all.indices, id: \.self) { index in
            Button(intent: GhostPixelThemeIntent(slot, index: index)) { chip(index) }
              .buttonStyle(.plain)
          }
        }
      }
    }
  }

  private func chip(_ index: Int) -> some View {
    let on = index == selected
    let side = on ? swatch * 1.3 : swatch
    return Rectangle()
      .fill(Color(ghost: GhostPixelTheme.all[index].swatch))
      .frame(width: side, height: side)
      .border(on ? Color.white : Color(ghost: 0x231C30), width: on ? 1 : 1.5)
      .padding(on ? 1.5 : 0)
      .background(on ? Color(ghost: 0x231C30) : Color.clear)
  }
}

/// La pantallita negra con rayitas.
struct GhostPixelScreen<Content: View>: View {
  @Environment(\.widgetRenderingMode) private var mode
  let theme: GhostPixelTheme
  var compact = false
  @ViewBuilder let content: Content

  private var flat: Bool { mode != .fullColor }

  var body: some View {
    content
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .padding(.horizontal, compact ? 9 : 12)
      .padding(.vertical, compact ? 6 : 9)
      .background {
        ZStack {
          Color(ghost: 0x110E19).opacity(flat ? 0.12 : 1)
          Canvas { context, size in
            var y: CGFloat = 6
            while y < size.height - 4 {
              context.fill(
                Path(CGRect(x: 6, y: y, width: size.width - 12, height: 0.7)),
                with: .color(.white.opacity(0.07)))
              y += 6
            }
          }
        }
      }
      .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 11, style: .continuous)
          .strokeBorder(Color(ghost: theme.bezel), lineWidth: 2.5)
      }
      .background {
        // El filo claro de abajo. No es una sombra: se les pegaba a las letras.
        RoundedRectangle(cornerRadius: 11, style: .continuous)
          .fill(.white.opacity(flat ? 0 : 0.55))
          .offset(y: 1.5)
      }
  }
}

struct GhostPixelTitle: View {
  let title: String
  let artist: String
  let glow: Color
  let size: CGFloat

  var body: some View {
    VStack(alignment: .leading, spacing: 1) {
      Text(title)
        .font(.system(size: size, weight: .bold, design: .monospaced))
        .foregroundStyle(.white)
        .lineLimit(size > 18 ? 2 : 1)
        .minimumScaleFactor(0.75)
      Text(artist)
        .font(.system(size: size * 0.74, weight: .medium, design: .monospaced))
        .foregroundStyle(glow)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
  }
}

/// Las frecuencias de la canción, medidas por la app una vez cada 2 segundos.
struct GhostPixelSound {
  static let step: TimeInterval = 2
  static let bands = 32

  let start: Date
  let end: Date
  /// Un número del 1 al 7 por banda, todos seguidos. Vacío si no hay archivo.
  let wave: [UInt8]
  let seed: String

  /// Solo si la app avisó por dónde va la canción que está puesta.
  static func load(_ now: GhostNow) -> GhostPixelSound? {
    guard now.playing, let clock = GhostData.json("clock") as? [String: Any],
      let track = clock["track"] as? String, track == now.track,
      let start = (clock["start"] as? NSNumber)?.doubleValue
    else { return nil }
    let length = (clock["duration"] as? NSNumber)?.doubleValue ?? 0
    var wave: [UInt8] = []
    if GhostData.defaults?.string(forKey: "wave_track") == track,
      let data = GhostData.defaults?.data(forKey: "wave")
    {
      wave = [UInt8](data)
    }
    return GhostPixelSound(
      start: Date(timeIntervalSince1970: start),
      end: Date(timeIntervalSince1970: start + (length > 1 ? length : 300)), wave: wave,
      seed: track)
  }

  func levels(at date: Date) -> [Int] {
    let frame = max(0, Int(date.timeIntervalSince(start) / Self.step + 0.5))
    let from = frame * Self.bands
    if from + Self.bands <= wave.count {
      return wave[from..<(from + Self.bands)].map { Int($0) }
    }
    return Self.made(seed: seed, frame: frame)
  }

  /// Sin archivo que medir: un movimiento inventado, distinto por canción.
  static func made(seed: String, frame: Int) -> [Int] {
    var value: UInt64 = 0xcbf2_9ce4_8422_2325 &+ UInt64(frame) &* 0x9E37_79B9_7F4A_7C15
    for byte in seed.utf8 { value = (value ^ UInt64(byte)) &* 0x100_0000_01b3 }
    return (0..<bands).map { _ in
      value = value &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      let roll = Int((value >> 33) % 12)
      return roll > 10 ? 7 : roll > 8 ? 5 : roll > 6 ? 4 : roll > 4 ? 3 : roll > 2 ? 2 : 1
    }
  }

  static let quiet = [Int](repeating: 1, count: bands)
}

/// Barritas del ecualizador. Al pasar de una medida a la otra suben y bajan
/// con calma; una rejilla encima las deja en cuadritos.
struct GhostPixelBars: View {
  let levels: [Int]
  let glow: Color

  var body: some View {
    GeometryReader { box in
      let cell = max(1, box.size.height / 7)
      let columns = max(1, Int(box.size.width / cell))
      HStack(alignment: .bottom, spacing: 0) {
        ForEach(0..<columns, id: \.self) { column in
          bar(level(column, of: columns), cell: cell)
        }
      }
      .frame(width: box.size.width, height: box.size.height, alignment: .bottomLeading)
      .mask { grid(cell) }
      .animation(.easeInOut(duration: 1.7), value: levels)
    }
  }

  private func level(_ column: Int, of columns: Int) -> CGFloat {
    guard !levels.isEmpty else { return 1 }
    let band = min(levels.count - 1, column * levels.count / columns)
    return CGFloat(max(1, min(7, levels[band])))
  }

  private func bar(_ level: CGFloat, cell: CGFloat) -> some View {
    VStack(spacing: 0) {
      Rectangle().fill(.white).frame(height: cell)
      Rectangle().fill(glow).frame(height: cell * (level - 1))
    }
    .frame(width: cell, height: cell * level, alignment: .top)
  }

  private func grid(_ cell: CGFloat) -> some View {
    Canvas { context, size in
      for column in 0..<Int(size.width / cell) {
        for row in 1...7 {
          let rect = CGRect(
            x: CGFloat(column) * cell, y: size.height - CGFloat(row) * cell,
            width: cell * 0.84, height: cell * 0.84)
          context.fill(Path(rect), with: .color(.black))
        }
      }
    }
  }
}

struct GhostPixelKey: View {
  @Environment(\.widgetRenderingMode) private var mode
  let action: String
  let symbol: String
  let size: CGFloat
  let theme: GhostPixelTheme
  var main = false

  private var flat: Bool { mode != .fullColor }

  var body: some View {
    Button(intent: GhostActionIntent(action)) {
      Image(systemName: symbol)
        .font(.system(size: size * 0.42, weight: .black))
        .foregroundStyle(main && !flat ? Color(ghost: 0x231C30) : .white)
        .frame(width: size, height: size)
        .background {
          Circle().fill(.black.opacity(flat ? 0 : 0.35)).offset(y: 2)
          Circle().fill(
            LinearGradient(
              colors: main
                ? [.white, Color(ghost: 0xE6E1F3)]
                : [Color(ghost: theme.dark), Color(ghost: 0x231C30)],
              startPoint: .top, endPoint: .bottom)
          )
          .opacity(flat ? 0.2 : 1)
        }
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
  }
}

struct GhostPixelEntry: TimelineEntry {
  let date: Date
  let now: GhostNow
  let tiles: [GhostTile]
  let theme: Int
  let levels: [Int]
  let slot: GhostPixelSlot
  /// Número de medida: decide para qué lado se mueve el personaje.
  var beat = 0
}

extension GhostPixelEntry {
  func with(date: Date, levels: [Int], beat: Int) -> GhostPixelEntry {
    GhostPixelEntry(
      date: date, now: now, tiles: tiles, theme: theme, levels: levels, slot: slot, beat: beat)
  }

  /// Como si estuviera en pausa.
  func stopped(at date: Date) -> GhostPixelEntry {
    var quiet = now
    quiet.playing = false
    return GhostPixelEntry(
      date: date, now: quiet, tiles: tiles, theme: theme, levels: GhostPixelSound.quiet,
      slot: slot)
  }
}

struct GhostPixelProvider: TimelineProvider {
  let slot: GhostPixelSlot

  func placeholder(in context: Context) -> GhostPixelEntry {
    GhostPixelEntry(date: Date(), now: .sample, tiles: GhostTile.samples, theme: 0,
      levels: GhostPixelSound.made(seed: "ghost", frame: 0), slot: slot)
  }

  func getSnapshot(in context: Context, completion: @escaping (GhostPixelEntry) -> Void) {
    completion(entry(preview: context.isPreview))
  }

  func getTimeline(
    in context: Context, completion: @escaping (Timeline<GhostPixelEntry>) -> Void
  ) {
    let first = entry(preview: false)
    let limit = first.date.addingTimeInterval(70)
    guard first.now.playing else {
      guard slot.isConsole else {
        completion(Timeline(entries: [first], policy: .never))
        return
      }
      // La consolita da la hora: una vista por minuto, dos horas por tanda.
      var entries = [first]
      let minute = 60.0
      var next = (first.date.timeIntervalSince1970 / minute).rounded(.down) * minute + minute
      for _ in 0..<120 {
        entries.append(first.stopped(at: Date(timeIntervalSince1970: next)))
        next += minute
      }
      completion(Timeline(entries: entries, policy: .atEnd))
      return
    }
    guard let sound = GhostPixelSound.load(first.now), first.date < sound.end else {
      completion(Timeline(entries: [first, first.stopped(at: limit)], policy: .atEnd))
      return
    }
    // Una medida cada 2 segundos, para poco más de un minuto. La app renueva
    // la tanda cada 40 segundos; si se cerró de golpe, la última la detiene.
    let step = GhostPixelSound.step
    var tick = Int(first.date.timeIntervalSince(sound.start) / step) + 1
    var entries = [first.with(date: first.date, levels: first.levels, beat: tick - 1)]
    while true {
      let date = sound.start.addingTimeInterval(Double(tick) * step)
      if date >= sound.end || date >= limit { break }
      if date > first.date {
        entries.append(first.with(date: date, levels: sound.levels(at: date), beat: tick))
      }
      tick += 1
    }
    if sound.end < limit {
      entries.append(first.with(date: sound.end, levels: GhostPixelSound.quiet, beat: tick))
    }
    entries.append(first.stopped(at: limit))
    completion(Timeline(entries: entries, policy: .atEnd))
  }

  private func entry(preview: Bool) -> GhostPixelEntry {
    let saved = GhostNow.load()
    let now = preview && saved.isEmpty ? GhostNow.sample : saved
    let tiles = GhostTile.load()
    let date = Date()
    let levels =
      GhostPixelSound.load(now)?.levels(at: date)
      ?? (now.playing
        ? GhostPixelSound.made(seed: now.title, frame: 0) : GhostPixelSound.quiet)
    return GhostPixelEntry(
      date: date, now: now, tiles: preview && tiles.isEmpty ? GhostTile.samples : tiles,
      theme: GhostPixelTheme.index(slot), levels: levels, slot: slot)
  }
}

struct GhostPixelView: View {
  @Environment(\.widgetFamily) private var family
  let entry: GhostPixelEntry

  private var now: GhostNow { entry.now }
  private var theme: GhostPixelTheme { GhostPixelTheme.all[entry.theme] }
  private var glow: Color { Color(ghost: theme.glow) }
  private var title: String { now.isEmpty ? "GhostMusic" : now.title }
  private var artist: String { now.isEmpty ? "Tocá play" : now.artist }
  private var mainAction: String { now.isEmpty ? "favorites" : "toggle" }

  var body: some View {
    Group {
      if family == .accessoryRectangular || family == .accessoryCircular {
        GhostPixelLock(entry: entry)
      } else {
        GeometryReader { box in
          switch family {
          case .systemSmall: small(box.size)
          case .systemLarge: large(box.size)
          default: medium(box.size)
          }
        }
        .padding(family == .systemSmall ? 12 : 14)
      }
    }
    .containerBackground(for: .widget) {
      LinearGradient(
        colors: [Color(ghost: theme.top), Color(ghost: theme.bottom)],
        startPoint: .top, endPoint: .bottom)
    }
  }

  private var bars: some View {
    GhostPixelBars(levels: entry.levels, glow: glow)
  }

  private func keys(_ size: CGFloat, spacing: CGFloat) -> some View {
    HStack(spacing: spacing) {
      GhostPixelKey(action: "previous", symbol: "backward.fill", size: size, theme: theme)
      GhostPixelKey(
        action: mainAction, symbol: now.playing ? "pause.fill" : "play.fill", size: size * 1.15,
        theme: theme, main: true)
      GhostPixelKey(action: "next", symbol: "forward.fill", size: size, theme: theme)
    }
  }

  private func heart(_ size: CGFloat) -> some View {
    Button(intent: GhostActionIntent("favorite")) {
      GhostPixelImage(image: now.favorite ? GhostPixels.heartOn : GhostPixels.heart)
        .frame(width: size, height: size)
        .shadow(color: .white.opacity(theme.halo ? 0.55 : 0), radius: 1)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  private func buddy(_ swatch: CGFloat, chips: Bool = true) -> some View {
    GhostPixelBuddy(
      slot: entry.slot,
      mood: GhostPixelMood(playing: now.playing, levels: entry.levels, beat: entry.beat),
      theme: theme, selected: entry.theme, swatch: swatch, beat: entry.beat,
      chips: chips)
  }

  /// El cuadrito: el personaje, el corazón, play y la pantallita.
  private func small(_ size: CGSize) -> some View {
    VStack(spacing: 7) {
      HStack(spacing: 6) {
        buddy(0, chips: false)
          .frame(maxWidth: .infinity)
        VStack(spacing: 7) {
          heart(24)
          GhostPixelKey(
            action: mainAction, symbol: now.playing ? "pause.fill" : "play.fill", size: 38,
            theme: theme, main: true)
        }
      }
      .frame(height: size.height * 0.56)
      GhostPixelScreen(theme: theme, compact: true) {
        VStack(alignment: .leading, spacing: 3) {
          Text(title)
            .font(.system(size: 12, weight: .bold, design: .monospaced))
            .foregroundStyle(.white)
            .lineLimit(1)
          bars
        }
      }
    }
    .frame(width: size.width, height: size.height)
  }

  private func medium(_ size: CGSize) -> some View {
    HStack(spacing: 12) {
      buddy(8)
        .frame(width: size.width * 0.3)
      VStack(spacing: 9) {
        GhostPixelScreen(theme: theme) {
          VStack(alignment: .leading, spacing: 4) {
            GhostPixelTitle(title: title, artist: artist, glow: glow, size: 15)
            bars
          }
        }
        HStack {
          keys(36, spacing: 10)
          Spacer(minLength: 6)
          heart(30)
        }
      }
    }
    .frame(width: size.width, height: size.height)
  }

  private func large(_ size: CGSize) -> some View {
    VStack(spacing: 12) {
      HStack(spacing: 12) {
        buddy(9)
          .frame(width: size.width * 0.38)
        GhostPixelScreen(theme: theme) {
          VStack(alignment: .leading, spacing: 6) {
            GhostPixelTitle(title: title, artist: artist, glow: glow, size: 20)
            Spacer(minLength: 0)
            bars.frame(height: 32)
          }
        }
      }
      .frame(height: size.height * 0.42)
      GhostPixelScreen(theme: theme) { list }
      HStack {
        grille
        Spacer(minLength: 6)
        keys(44, spacing: 14)
        Spacer(minLength: 6)
        heart(38)
      }
    }
    .frame(width: size.width, height: size.height)
  }

  /// La bocinita de adorno.
  private var grille: some View {
    VStack(spacing: 3.5) {
      ForEach(0..<4, id: \.self) { _ in
        Capsule()
          .fill(Color(ghost: theme.bezel))
          .frame(width: 32, height: 3)
          .shadow(color: .white.opacity(0.6), radius: 0, y: 1)
      }
    }
  }

  private struct Line: Identifiable {
    let id: Int
    let title: String
    let artist: String
    let action: String
  }

  /// Lo que sigue; si no hay cola, tu música.
  private var lines: [Line] {
    let next = now.upcoming.prefix(3)
    if !next.isEmpty {
      return next.enumerated().map {
        Line(
          id: $0.offset, title: $0.element.title, artist: $0.element.artist,
          action: "queue:" + $0.element.index)
      }
    }
    let tiles = entry.tiles.isEmpty ? [GhostTile.favorites] : entry.tiles
    return tiles.prefix(3).enumerated().map {
      Line(
        id: $0.offset, title: $0.element.name, artist: $0.element.subtitle,
        action: $0.element.action)
    }
  }

  private var list: some View {
    VStack(spacing: 0) {
      ForEach(lines) { line in
        if line.id > 0 {
          Rectangle().fill(Color(ghost: theme.bezel).opacity(0.6)).frame(height: 1)
        }
        Button(intent: GhostActionIntent(line.action)) {
          HStack(spacing: 10) {
            Text(line.title)
              .font(.system(size: 14, weight: .bold, design: .monospaced))
              .foregroundStyle(.white)
              .frame(maxWidth: .infinity, alignment: .leading)
            Text(line.artist)
              .font(.system(size: 12, weight: .medium, design: .monospaced))
              .foregroundStyle(glow)
              .frame(maxWidth: .infinity, alignment: .leading)
          }
          .lineLimit(1)
          .frame(maxHeight: .infinity)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
    }
  }
}

/// Para la pantalla de bloqueo: chiquito, con el nombre de la canción. Tocar
/// al personaje pone o pausa la música.
struct GhostPixelLock: View {
  @Environment(\.widgetFamily) private var family
  let entry: GhostPixelEntry

  private var now: GhostNow { entry.now }
  private var mood: GhostPixelMood {
    GhostPixelMood(playing: now.playing, levels: entry.levels, beat: entry.beat)
  }

  var body: some View {
    if family == .accessoryCircular {
      ZStack {
        AccessoryWidgetBackground()
        buddy.padding(9)
      }
    } else {
      HStack(spacing: 8) {
        buddy.frame(width: 50, height: 50)
        VStack(alignment: .leading, spacing: 2) {
          Text(now.isEmpty ? "GhostMusic" : now.title)
            .font(.system(size: 15, weight: .bold, design: .monospaced))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
          Text(now.isEmpty ? "Tocá play" : now.artist)
            .font(.system(size: 12, weight: .medium, design: .monospaced))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .opacity(0.75)
          GhostPixelBars(levels: entry.levels, glow: .white.opacity(0.6))
            .frame(height: 14)
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  private var buddy: some View {
    Button(intent: GhostActionIntent(now.isEmpty ? "favorites" : "toggle")) {
      GhostPixelImage(image: entry.slot.pet.lock(mood, beat: entry.beat))
        .rotationEffect(.degrees(mood.tilt), anchor: .bottom)
        .offset(y: -mood.hop / 2)
        .animation(.easeInOut(duration: 1.4), value: mood)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}

struct GhostPixelWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "GhostPixel", provider: GhostPixelProvider(slot: .ghost)) {
      GhostPixelView(entry: $0)
    }
    .configurationDisplayName("Fantasmita")
    .description("Tu música en una consolita. Tocá al fantasmita y cambia el color del fondo.")
    .supportedFamilies([
      .systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryCircular,
    ])
    .contentMarginsDisabled()
  }
}

struct GhostPixelCatWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "GhostPixelCat", provider: GhostPixelProvider(slot: .cat)) {
      GhostPixelView(entry: $0)
    }
    .configurationDisplayName("Gatito")
    .description("Se duerme cuando pausás la música. Tocalo y cambia el color del fondo.")
    .supportedFamilies([
      .systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryCircular,
    ])
    .contentMarginsDisabled()
  }
}

struct GhostPixelSkullWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "GhostPixelSkull", provider: GhostPixelProvider(slot: .skull)) {
      GhostPixelView(entry: $0)
    }
    .configurationDisplayName("Calaverita")
    .description("Mueve los ojos y la mandíbula con tu música. Tocala y cambia el fondo.")
    .supportedFamilies([
      .systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryCircular,
    ])
    .contentMarginsDisabled()
  }
}

struct GhostPixelSpikeWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "GhostPixelSpike", provider: GhostPixelProvider(slot: .spike)) {
      GhostPixelView(entry: $0)
    }
    .configurationDisplayName("Spike")
    .description("Baila con tus canciones y descansa en pausa. Tocalo y cambia el fondo.")
    .supportedFamilies([
      .systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryCircular,
    ])
    .contentMarginsDisabled()
  }
}

// MARK: - 5. La consolita

/// La hora en cuadritos, para la pantallita.
struct GhostPixelClock: View {
  let date: Date
  let color: Color

  private static let digits: [Character: [String]] = [
    "0": ["###", "#.#", "#.#", "#.#", "###"],
    "1": [".#.", "##.", ".#.", ".#.", "###"],
    "2": ["###", "..#", "###", "#..", "###"],
    "3": ["###", "..#", "###", "..#", "###"],
    "4": ["#.#", "#.#", "###", "..#", "..#"],
    "5": ["###", "#..", "###", "..#", "###"],
    "6": ["###", "#..", "###", "#.#", "###"],
    "7": ["###", "..#", "..#", "..#", "..#"],
    "8": ["###", "#.#", "###", "#.#", "###"],
    "9": ["###", "#.#", "###", "..#", "###"],
    ":": [".", "#", ".", "#", "."],
  ]

  /// Con 12 o 24 horas, según tenga el teléfono.
  private var text: String {
    let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
    var hour = parts.hour ?? 0
    let format = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? ""
    if format.contains("a") { hour = hour % 12 == 0 ? 12 : hour % 12 }
    return "\(hour):" + String(format: "%02d", parts.minute ?? 0)
  }

  var body: some View {
    let glyphs = text.compactMap { Self.digits[$0] }
    let columns = glyphs.reduce(0) { $0 + $1[0].count + 1 } - 1
    Canvas { context, size in
      let cell = min(size.width / CGFloat(max(1, columns)), size.height / 5)
      var x = (size.width - cell * CGFloat(columns)) / 2
      for glyph in glyphs {
        for (row, line) in glyph.enumerated() {
          for (column, mark) in line.enumerated() where mark == "#" {
            let rect = CGRect(
              x: x + CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell + 0.3,
              height: cell + 0.3)
            context.fill(Path(rect), with: .color(color))
          }
        }
        x += cell * CGFloat(glyph[0].count + 1)
      }
    }
    .accessibilityLabel(Text(date, style: .time))
  }
}

/// El pastito del piso, en cuadritos.
struct GhostPixelGround: View {
  let color: Color

  var body: some View {
    Canvas { context, size in
      let cell: CGFloat = 2.5
      for column in 0..<Int(size.width / cell) {
        let tall = [2, 1, 1, 2, 1, 2, 2, 1][column % 8]
        let rect = CGRect(
          x: CGFloat(column) * cell, y: size.height - CGFloat(tall) * cell, width: cell,
          height: CGFloat(tall) * cell)
        context.fill(Path(rect), with: .color(color))
      }
    }
    .frame(height: 5)
  }
}

/// La cruz: izquierda es la anterior y derecha la que sigue.
struct GhostConsoleCross: View {
  let size: CGFloat
  let flat: Bool
  /// En la consolita negra va más clara, si no se pierde.
  let light: Bool

  private var arm: CGFloat { size * 0.34 }
  private var ink: Color { Color(ghost: light ? 0x625A7C : 0x231C30).opacity(flat ? 0.45 : 1) }

  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: 3).fill(ink).frame(width: arm, height: size)
      RoundedRectangle(cornerRadius: 3).fill(ink).frame(width: size, height: arm)
      HStack(spacing: 0) {
        side("previous", "arrowtriangle.left.fill")
        side("next", "arrowtriangle.right.fill")
      }
    }
    .frame(width: size, height: size)
  }

  private func side(_ action: String, _ symbol: String) -> some View {
    Button(intent: GhostActionIntent(action)) {
      Image(systemName: symbol)
        .font(.system(size: size * 0.13))
        .foregroundStyle(.white.opacity(0.6))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.leading, action == "next" ? size * 0.18 : 0)
        .padding(.trailing, action == "previous" ? size * 0.18 : 0)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}

struct GhostConsoleView: View {
  @Environment(\.widgetFamily) private var family
  @Environment(\.widgetRenderingMode) private var mode
  let entry: GhostPixelEntry

  private var now: GhostNow { entry.now }
  private var theme: GhostPixelTheme { GhostPixelTheme.all[entry.theme] }
  private var flat: Bool { mode != .fullColor }
  private var night: Color { Color(ghost: GhostGreen.night) }
  /// En la consolita roja los botones rojos no se verían.
  private var buttonColor: Color {
    Color(ghost: theme.swatch == 0xE84855 ? 0x3A2E56 : 0xE23B4E)
  }
  private var mood: GhostPixelMood {
    GhostPixelMood(playing: now.playing, levels: entry.levels, beat: entry.beat)
  }

  var body: some View {
    GeometryReader { box in
      if family == .systemLarge { tall(box.size) } else { wide(box.size) }
    }
    .padding(14)
    .containerBackground(for: .widget) {
      LinearGradient(
        colors: [Color(ghost: theme.top), Color(ghost: theme.bottom)],
        startPoint: .top, endPoint: .bottom)
    }
  }

  /// Acostada: cruz, pantallita y botones.
  private func wide(_ size: CGSize) -> some View {
    HStack(spacing: 14) {
      VStack(spacing: 10) {
        GhostConsoleCross(size: 62, flat: flat, light: theme.halo)
        VStack(spacing: 6) {
          pill("Cambiar el color", icon: "paintpalette.fill") { GhostPixelThemeIntent(entry.slot) }
          pill("Favorito", icon: "heart.fill", on: now.favorite) { GhostActionIntent("favorite") }
        }
      }
      .frame(width: 66)
      screen(time: 20)
      VStack(alignment: .trailing, spacing: 8) {
        grille
        Spacer(minLength: 0)
        round("A", size: 40, action: main, label: now.playing ? "Pausa" : "Reproducir")
        round("B", size: 40, action: "next", label: "Siguiente")
          .padding(.trailing, 24)
      }
      .frame(width: 66)
    }
    .frame(width: size.width, height: size.height)
  }

  /// Parada: pantallota arriba y los controles abajo.
  private func tall(_ size: CGSize) -> some View {
    VStack(spacing: 14) {
      screen(time: 38)
        .frame(height: size.height * 0.62)
      HStack(alignment: .center) {
        GhostConsoleCross(size: 84, flat: flat, light: theme.halo)
        Spacer(minLength: 0)
        VStack(spacing: 9) {
          pill("Cambiar el color", icon: "paintpalette.fill") { GhostPixelThemeIntent(entry.slot) }
          pill("Favorito", icon: "heart.fill", on: now.favorite) { GhostActionIntent("favorite") }
        }
        .frame(width: 58)
        Spacer(minLength: 0)
        ZStack {
          round("B", size: 48, action: "next", label: "Siguiente").offset(x: -27, y: 17)
          round("A", size: 48, action: main, label: now.playing ? "Pausa" : "Reproducir")
            .offset(x: 27, y: -17)
        }
        .frame(width: 104, height: 84)
      }
      .frame(maxHeight: .infinity)
    }
    .frame(width: size.width, height: size.height)
  }

  private var main: String { now.isEmpty ? "favorites" : "toggle" }

  private func screen(time: CGFloat) -> some View {
    VStack(spacing: 4) {
      GhostPixelClock(date: entry.date, color: night)
        .frame(height: time)
      // Tocar al personaje también cambia el color de la consolita.
      Button(intent: GhostPixelThemeIntent(entry.slot)) {
        GhostPixelImage(image: entry.slot.pet.green(mood, beat: entry.beat))
          .rotationEffect(.degrees(mood.tilt), anchor: .bottom)
          .offset(y: -mood.hop)
          .animation(.easeInOut(duration: 1.4), value: mood)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Cambiar el color")
      GhostPixelGround(color: night)
      Text(now.isEmpty ? "GhostMusic" : now.title)
        .font(.system(size: family == .systemLarge ? 14 : 10, weight: .bold, design: .monospaced))
        .foregroundStyle(night)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
    .padding(8)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background {
      LinearGradient(
        colors: [Color(ghost: 0xCBEAB4), Color(ghost: 0xA9D49B)],
        startPoint: .top, endPoint: .bottom)
    }
    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    .padding(6)
    .background {
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .fill(Color(ghost: 0x2A2436).opacity(flat ? 0.4 : 1))
    }
  }

  private func round(_ letter: String, size: CGFloat, action: String, label: String) -> some View {
    Button(intent: GhostActionIntent(action)) {
      Text(letter)
        .font(.system(size: size * 0.4, weight: .heavy, design: .rounded))
        .foregroundStyle(.white)
        .frame(width: size, height: size)
        .background {
          Circle().fill(.black.opacity(flat ? 0 : 0.35)).offset(y: 2.5)
          Circle().fill(buttonColor.opacity(flat ? 0.3 : 1))
        }
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(label)
  }

  /// Los botoncitos largos: la paleta cambia el color y el otro es el corazón.
  private func pill<Action: AppIntent>(
    _ label: String, icon: String, on: Bool = false, _ action: () -> Action
  ) -> some View {
    Button(intent: action()) {
      Capsule()
        .fill(on ? Color(ghost: 0xFF5C8A) : Color(ghost: theme.dark))
        .frame(height: 17)
        .overlay { Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 1) }
        .overlay {
          Image(systemName: icon)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.white)
        }
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(label)
  }

  private var grille: some View {
    VStack(spacing: 3.5) {
      ForEach(0..<3, id: \.self) { _ in
        Capsule().fill(Color(ghost: theme.bezel)).frame(width: 34, height: 3)
      }
    }
  }
}

struct GhostConsoleWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "GhostConsole", provider: GhostPixelProvider(slot: .ghostConsole)) {
      GhostConsoleView(entry: $0)
    }
    .configurationDisplayName("Consolita del fantasmita")
    .description("La hora y tu canción. Tocá la paleta o al personaje para cambiarle el color.")
    .supportedFamilies([.systemMedium, .systemLarge])
    .contentMarginsDisabled()
  }
}

struct GhostConsoleCatWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "GhostConsoleCat", provider: GhostPixelProvider(slot: .catConsole)) {
      GhostConsoleView(entry: $0)
    }
    .configurationDisplayName("Consolita del gatito")
    .description("La hora y tu canción. Tocá la paleta o al personaje para cambiarle el color.")
    .supportedFamilies([.systemMedium, .systemLarge])
    .contentMarginsDisabled()
  }
}

struct GhostConsoleSkullWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(
      kind: "GhostConsoleSkull", provider: GhostPixelProvider(slot: .skullConsole)
    ) {
      GhostConsoleView(entry: $0)
    }
    .configurationDisplayName("Consolita de la calavera")
    .description("La hora y tu canción. Tocá la paleta o al personaje para cambiarle el color.")
    .supportedFamilies([.systemMedium, .systemLarge])
    .contentMarginsDisabled()
  }
}

struct GhostConsoleSpikeWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(
      kind: "GhostConsoleSpike", provider: GhostPixelProvider(slot: .spikeConsole)
    ) {
      GhostConsoleView(entry: $0)
    }
    .configurationDisplayName("Consolita de Spike")
    .description("La hora y tu canción. Tocá la paleta o al personaje para cambiarle el color.")
    .supportedFamilies([.systemMedium, .systemLarge])
    .contentMarginsDisabled()
  }
}

// MARK: - 6. Letra en vivo

/// Tiene que llamarse y ser igual que la de GhostWidgetBridge.swift.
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

struct GhostLyricsProgress: View {
  let state: GhostLyricsAttributes.ContentState

  var body: some View {
    if state.playing && state.end > state.start {
      ProgressView(timerInterval: state.start...state.end, countsDown: false) {
        EmptyView()
      } currentValueLabel: {
        EmptyView()
      }
      .progressViewStyle(.linear)
      .tint(.white)
    }
  }
}

struct GhostLyricsLines: View {
  let state: GhostLyricsAttributes.ContentState
  var big: Font = .title3

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(state.line.isEmpty ? "♪" : state.line)
        .font(big.weight(.bold))
        .foregroundStyle(.white)
        .lineLimit(2)
        .minimumScaleFactor(0.8)
        .contentTransition(.opacity)
      if !state.next.isEmpty {
        Text(state.next)
          .font(.footnote.weight(.semibold))
          .foregroundStyle(.white.opacity(0.45))
          .lineLimit(1)
          .contentTransition(.opacity)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

struct GhostLyricsWidget: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: GhostLyricsAttributes.self) { context in
      let state = context.state
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 10) {
          GhostArt(name: state.art, radius: 8).frame(width: 38, height: 38)
          GhostTitle(title: state.title, artist: state.artist, size: .subheadline)
          Spacer(minLength: 0)
          GhostButton(
            action: "favorite", symbol: state.favorite ? "heart.fill" : "heart", size: 13,
            tint: state.favorite ? .pink : .white)
          GhostButton(
            action: "toggle", symbol: state.playing ? "pause.fill" : "play.fill", size: 14,
            filled: true)
          GhostButton(action: "next", symbol: "forward.fill", size: 13)
        }
        GhostLyricsLines(state: state)
        GhostLyricsProgress(state: state)
      }
      .padding(14)
      .background {
        LinearGradient(
          colors: [Color(ghost: state.color).opacity(0.55), .black.opacity(0.35)],
          startPoint: .topLeading, endPoint: .bottomTrailing)
      }
      .activityBackgroundTint(.black.opacity(0.6))
      .activitySystemActionForegroundColor(.white)
    } dynamicIsland: { context in
      let state = context.state
      return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          GhostArt(name: state.art, radius: 9).frame(width: 46, height: 46)
        }
        DynamicIslandExpandedRegion(.trailing) {
          HStack(spacing: 6) {
            GhostButton(
              action: "toggle", symbol: state.playing ? "pause.fill" : "play.fill", size: 14,
              filled: true)
            GhostButton(action: "next", symbol: "forward.fill", size: 13)
          }
        }
        DynamicIslandExpandedRegion(.center) {
          GhostTitle(title: state.title, artist: state.artist, size: .subheadline)
        }
        DynamicIslandExpandedRegion(.bottom) {
          VStack(spacing: 8) {
            GhostLyricsLines(state: state, big: .headline)
            GhostLyricsProgress(state: state)
          }
        }
      } compactLeading: {
        GhostArt(name: state.art, radius: 5).frame(width: 22, height: 22)
      } compactTrailing: {
        Text(state.line.isEmpty ? "♪" : state.line)
          .font(.caption2.weight(.semibold))
          .lineLimit(1)
          .frame(maxWidth: 72)
      } minimal: {
        Image(systemName: "quote.bubble.fill")
          .font(.caption2)
          .foregroundStyle(Color(ghost: state.color))
      }
      .keylineTint(Color(ghost: state.color))
    }
  }
}

// MARK: - 7. Centro de Control, pantalla de bloqueo y botón de Acción

struct GhostPlayingValue: ControlValueProvider {
  var previewValue: Bool { false }
  func currentValue() async throws -> Bool { GhostNow.load().playing }
}

struct GhostPlayControl: ControlWidget {
  var body: some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: "GhostPlayControl", provider: GhostPlayingValue()) { playing in
      ControlWidgetToggle("GhostMusic", isOn: playing, action: GhostPlayingIntent()) { on in
        Label(on ? "Sonando" : "En pausa", systemImage: on ? "pause.fill" : "play.fill")
      }
      .tint(.purple)
    }
    .displayName("Reproducir o pausar")
    .description("Pausa o sigue tu música.")
  }
}

struct GhostFavoritesControl: ControlWidget {
  var body: some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: "GhostFavoritesControl") {
      ControlWidgetButton(action: GhostActionIntent("favorites")) {
        Label("Mis favoritos", systemImage: "heart.fill")
      }
      .tint(.pink)
    }
    .displayName("Mis favoritos")
    .description("Pone tus favoritos en aleatorio.")
  }
}

struct GhostNextControl: ControlWidget {
  var body: some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: "GhostNextControl") {
      ControlWidgetButton(action: GhostActionIntent("next")) {
        Label("Siguiente", systemImage: "forward.fill")
      }
    }
    .displayName("Siguiente canción")
    .description("Salta a la que sigue.")
  }
}

struct GhostLikeControl: ControlWidget {
  var body: some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: "GhostLikeControl") {
      ControlWidgetButton(action: GhostActionIntent("favorite")) {
        Label("Me gusta", systemImage: "hand.thumbsup.fill")
      }
      .tint(.pink)
    }
    .displayName("Me gusta")
    .description("Guarda o quita la canción que suena de tus favoritos.")
  }
}

struct GhostListenControl: ControlWidget {
  var body: some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: "GhostListenControl") {
      ControlWidgetButton(action: GhostListenIntent()) {
        Label("¿Qué está sonando?", systemImage: "waveform.badge.magnifyingglass")
      }
      .tint(.purple)
    }
    .displayName("¿Qué está sonando?")
    .description("Reconoce la canción que se oye a tu alrededor.")
  }
}

@main
struct GhostWidgetsBundle: WidgetBundle {
  var body: some Widget {
    GhostNowWidget()
    GhostLibraryWidget()
    GhostPickWidget()
    GhostPixelBundle().body
    GhostLyricsWidget()
    GhostControlsBundle().body
  }
}

/// Los pixelados.
struct GhostPixelBundle: WidgetBundle {
  var body: some Widget {
    GhostPixelWidget()
    GhostPixelCatWidget()
    GhostPixelSkullWidget()
    GhostPixelSpikeWidget()
    GhostConsoleWidget()
    GhostConsoleCatWidget()
    GhostConsoleSkullWidget()
    GhostConsoleSpikeWidget()
  }
}

/// Aparte porque en una sola lista caben diez.
struct GhostControlsBundle: WidgetBundle {
  var body: some Widget {
    GhostPlayControl()
    GhostFavoritesControl()
    GhostNextControl()
    GhostLikeControl()
    GhostListenControl()
  }
}
