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
    now.title = raw["title"] as? String ?? ""
    now.artist = raw["artist"] as? String ?? ""
    now.art = raw["art"] as? String ?? ""
    now.color = raw["color"] as? Int ?? now.color
    now.playing = raw["playing"] as? Bool ?? false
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

// MARK: - 4. Letra en vivo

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

// MARK: - 5. Centro de Control, pantalla de bloqueo y botón de Acción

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

@main
struct GhostWidgetsBundle: WidgetBundle {
  var body: some Widget {
    GhostNowWidget()
    GhostLibraryWidget()
    GhostPickWidget()
    GhostLyricsWidget()
    GhostPlayControl()
    GhostFavoritesControl()
    GhostNextControl()
    GhostLikeControl()
  }
}
