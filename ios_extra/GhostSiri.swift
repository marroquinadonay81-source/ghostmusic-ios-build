
// MARK: - Siri y Atajos (se agrega al final de AppDelegate.swift al compilar)
//
// "Oye Siri, pon mis favoritos en GhostMusic". El pedido se guarda, se abre la
// app y GhostMusic lo reproduce. No usa permisos especiales de Apple.

import AppIntents
import Foundation

enum GhostSiriStore {
  static let pendingKey = "ghost_siri_pending"
  static let catalogKey = "ghost_siri_catalog"

  static func catalog() -> [[String: String]] {
    UserDefaults.standard.array(forKey: catalogKey) as? [[String: String]] ?? []
  }

  static func fold(_ text: String) -> String {
    text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// Devuelve true si la app ya estaba lista para hacerlo.
  @MainActor
  @discardableResult
  static func send(
    _ action: String, id: String = "", name: String = "", playlist: String = ""
  ) -> Bool {
    let order: [String: Any] = [
      "action": action, "id": id, "name": name, "playlist": playlist,
      "at": Date().timeIntervalSince1970,
    ]
    UserDefaults.standard.set(order, forKey: pendingKey)
    let box = NSMutableDictionary()
    NotificationCenter.default.post(
      name: Notification.Name("GhostSiriOrder"), object: nil, userInfo: ["box": box])
    return box["handled"] as? Bool == true
  }

  /// Lo que suena ahora, según lo que la app les pasa a los widgets.
  static func now(_ key: String) -> String {
    let shared = UserDefaults(suiteName: "group.com.ghostmusic.ghostMusic.52C7KS49N3")
    guard let data = shared?.data(forKey: "state"),
      let state = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    else { return "" }
    return state[key] as? String ?? ""
  }
}

@available(iOS 17.0, *)
struct GhostMediaEntity: AppEntity {
  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Música"
  static var defaultQuery = GhostMediaQuery()

  let id: String
  let name: String

  var displayRepresentation: DisplayRepresentation {
    DisplayRepresentation(title: "\(name)")
  }
}

@available(iOS 17.0, *)
struct GhostMediaQuery: EntityStringQuery {
  func entities(for identifiers: [String]) async throws -> [GhostMediaEntity] {
    let known = GhostSiriStore.catalog()
    return identifiers.compactMap { id in
      if id.hasPrefix("q:") {
        return GhostMediaEntity(id: id, name: String(id.dropFirst(2)))
      }
      guard let item = known.first(where: { $0["id"] == id }), let name = item["name"] else {
        return nil
      }
      return GhostMediaEntity(id: id, name: name)
    }
  }

  /// Lo que sea que digas: si es algo tuyo se usa eso; si no, se busca.
  func entities(matching string: String) async throws -> [GhostMediaEntity] {
    let wanted = GhostSiriStore.fold(string)
    if wanted.isEmpty { return [] }
    for item in GhostSiriStore.catalog() {
      if let id = item["id"], let name = item["name"], GhostSiriStore.fold(name) == wanted {
        return [GhostMediaEntity(id: id, name: name)]
      }
    }
    return [GhostMediaEntity(id: "q:" + string, name: string)]
  }

  func suggestedEntities() async throws -> [GhostMediaEntity] {
    GhostSiriStore.catalog().compactMap { item in
      guard let id = item["id"], let name = item["name"] else { return nil }
      return GhostMediaEntity(id: id, name: name)
    }
  }
}

@available(iOS 17.0, *)
struct GhostPlayIntent: AppIntent {
  static var title: LocalizedStringResource = "Poner música"
  static var description = IntentDescription("Pone una canción, un artista o una playlist.")
  static var openAppWhenRun: Bool = true

  @Parameter(title: "Qué", requestValueDialog: "¿Qué querés escuchar?")
  var what: GhostMediaEntity

  @MainActor
  func perform() async throws -> some IntentResult {
    GhostSiriStore.send("play", id: what.id, name: what.name)
    return .result()
  }
}

@available(iOS 17.0, *)
struct GhostFavoritesIntent: AppIntent {
  static var title: LocalizedStringResource = "Poner mis favoritos"
  static var description = IntentDescription("Pone tus favoritos en aleatorio.")
  static var openAppWhenRun: Bool = true

  @MainActor
  func perform() async throws -> some IntentResult {
    GhostSiriStore.send("favorites")
    return .result()
  }
}

@available(iOS 17.0, *)
struct GhostResumeIntent: AppIntent {
  static var title: LocalizedStringResource = "Seguir con mi música"
  static var description = IntentDescription("Sigue con lo último que sonaba.")
  static var openAppWhenRun: Bool = true

  @MainActor
  func perform() async throws -> some IntentResult {
    GhostSiriStore.send("resume")
    return .result()
  }
}

@available(iOS 17.0, *)
struct GhostShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: GhostPlayIntent(),
      phrases: [
        "Pon \(\.$what) en \(.applicationName)",
        "Reproduce \(\.$what) en \(.applicationName)",
        "Pon música en \(.applicationName)",
        "Busca una canción en \(.applicationName)",
      ],
      shortTitle: "Poner música",
      systemImageName: "music.note"
    )
    AppShortcut(
      intent: GhostFavoritesIntent(),
      phrases: [
        "Pon mis favoritos en \(.applicationName)",
        "Reproduce mis favoritos en \(.applicationName)",
        "Mis favoritos en \(.applicationName)",
      ],
      shortTitle: "Mis favoritos",
      systemImageName: "heart.fill"
    )
    AppShortcut(
      intent: GhostResumeIntent(),
      phrases: [
        "Sigue mi música en \(.applicationName)",
        "Continúa mi música en \(.applicationName)",
        "Reproduce mi música en \(.applicationName)",
      ],
      shortTitle: "Seguir escuchando",
      systemImageName: "play.fill"
    )
    AppShortcut(
      intent: GhostListenIntent(),
      phrases: [
        "Qué está sonando en \(.applicationName)",
        "Qué canción es esta en \(.applicationName)",
        "Reconoce esta canción con \(.applicationName)",
      ],
      shortTitle: "¿Qué está sonando?",
      systemImageName: "waveform.badge.magnifyingglass"
    )
  }
}

/// Lo llama GhostLockArtworkPlugin cuando cambian tus playlists o favoritos.
@objc(GhostSiriHook)
final class GhostSiriHook: NSObject {
  @objc static func refresh() {
    if #available(iOS 17.0, *) {
      GhostShortcuts.updateAppShortcutParameters()
    }
  }

  /// Para que Siri entienda "esta canción" como la que está sonando.
  @objc static func nowPlayingInfo() -> NSDictionary {
    #if canImport(MediaIntents)
      if #available(iOS 27.0, *) {
        return [
          MPNowPlayingInfoPropertyAppEntityIdentifiers: [
            EntityIdentifier(for: GhostSongEntity.self, identifier: GhostSiriSearch.current)
          ]
        ]
      }
    #endif
    return [:]
  }
}

// MARK: - Siri nuevo (iOS 27)
//
// El Siri con Apple Intelligence solo le pide música a las apps que usan el
// esquema de audio de Apple: una búsqueda (GhostAudioQuery) y una acción de
// reproducir (GhostPlayAudioIntent). Necesita Xcode 27; con uno anterior esta
// parte se salta y quedan los atajos de arriba (iOS 17 a 26).

#if canImport(MediaIntents)
import MediaIntents
import MediaPlayer

@available(iOS 27.0, *)
@AppEntity(schema: .audio.artist)
struct GhostArtistEntity {
  static let defaultQuery = GhostArtistEntityQuery()

  let id: String
  var name: String

  var displayRepresentation: DisplayRepresentation {
    DisplayRepresentation(title: "\(name)")
  }

  init(id: String, name: String) {
    self.id = id
    self.name = name
  }

  struct GhostArtistEntityQuery: EntityStringQuery {
    func entities(matching string: String) async throws -> [GhostArtistEntity] {
      GhostSiriSearch.find(string).compactMap { found -> GhostArtistEntity? in
        if case .artist(let value) = found { return value }
        return nil
      }
    }

    func entities(for identifiers: [GhostArtistEntity.ID]) async throws -> [GhostArtistEntity] {
      identifiers.map { GhostArtistEntity(id: $0, name: GhostSiriSearch.name(for: $0)) }
    }
  }
}

@available(iOS 27.0, *)
@AppEntity(schema: .audio.album)
struct GhostAlbumEntity {
  static let defaultQuery = GhostAlbumEntityQuery()

  let id: String
  var title: String
  var artistName: String
  var artists: [GhostArtistEntity]
  var universalProductCode: String?

  var displayRepresentation: DisplayRepresentation {
    DisplayRepresentation(title: "\(title)")
  }

  init(id: String, title: String) {
    self.id = id
    self.title = title
    self.artistName = ""
    self.artists = []
    self.universalProductCode = nil
  }

  struct GhostAlbumEntityQuery: EntityStringQuery {
    func entities(matching string: String) async throws -> [GhostAlbumEntity] {
      []
    }

    func entities(for identifiers: [GhostAlbumEntity.ID]) async throws -> [GhostAlbumEntity] {
      identifiers.map { GhostAlbumEntity(id: $0, title: GhostSiriSearch.name(for: $0)) }
    }
  }
}

@available(iOS 27.0, *)
@AppEntity(schema: .audio.song)
struct GhostSongEntity {
  static let defaultQuery = GhostSongEntityQuery()

  let id: String
  var title: String
  var artistName: String
  var composerName: String?
  var albumTitle: String?
  var artists: [GhostArtistEntity]
  var album: GhostAlbumEntity?
  var composers: [GhostArtistEntity]
  var internationalStandardRecordingCode: String?

  var displayRepresentation: DisplayRepresentation {
    artistName.isEmpty
      ? DisplayRepresentation(title: "\(title)")
      : DisplayRepresentation(title: "\(title)", subtitle: "\(artistName)")
  }

  /// Como se busca: título y artista.
  var spoken: String { artistName.isEmpty ? title : title + " " + artistName }

  init(id: String, title: String, artistName: String) {
    self.id = id
    self.title = title
    self.artistName = artistName
    self.composerName = nil
    self.albumTitle = nil
    self.artists = []
    self.album = nil
    self.composers = []
    self.internationalStandardRecordingCode = nil
  }

  struct GhostSongEntityQuery: EntityStringQuery {
    func entities(matching string: String) async throws -> [GhostSongEntity] {
      GhostSiriSearch.find(string).compactMap { found -> GhostSongEntity? in
        if case .song(let value) = found { return value }
        return nil
      }
    }

    func entities(for identifiers: [GhostSongEntity.ID]) async throws -> [GhostSongEntity] {
      identifiers.map {
        GhostSongEntity(
          id: $0, title: GhostSiriSearch.name(for: $0), artistName: GhostSiriSearch.artist(for: $0)
        )
      }
    }
  }
}

@available(iOS 27.0, *)
@UnionValue
enum GhostAudioOwner {
  case person(IntentPerson)
  case name(String)
}

@available(iOS 27.0, *)
@AppEntity(schema: .audio.playlist)
struct GhostPlaylistEntity {
  static let defaultQuery = GhostPlaylistEntityQuery()

  let id: String
  var title: String
  var owner: GhostAudioOwner?
  var createdByMe: Bool?
  var curatedForMe: Bool?

  var displayRepresentation: DisplayRepresentation {
    DisplayRepresentation(title: "\(title)")
  }

  init(id: String, title: String) {
    self.id = id
    self.title = title
    self.owner = nil
    self.createdByMe = true
    self.curatedForMe = nil
  }

  struct GhostPlaylistEntityQuery: EntityStringQuery {
    func entities(matching string: String) async throws -> [GhostPlaylistEntity] {
      GhostSiriSearch.playlists(string)
    }

    func entities(for identifiers: [GhostPlaylistEntity.ID]) async throws -> [GhostPlaylistEntity] {
      identifiers.map { GhostPlaylistEntity(id: $0, title: GhostSiriSearch.name(for: $0)) }
    }
  }
}

@available(iOS 27.0, *)
@AppEntity(schema: .audio.warmupAudioQueueResult)
struct GhostWarmupResult {
  static let defaultQuery = GhostWarmupResultQuery()

  let id: String

  var displayRepresentation: DisplayRepresentation {
    DisplayRepresentation(title: "GhostMusic")
  }

  struct GhostWarmupResultQuery: EntityStringQuery {
    func entities(matching string: String) async throws -> [GhostWarmupResult] {
      []
    }

    func entities(for identifiers: [GhostWarmupResult.ID]) async throws -> [GhostWarmupResult] {
      []
    }
  }
}

@available(iOS 27.0, *)
@AppEnum(schema: .audio.playbackAttributes)
enum GhostPlaybackAttributes: String {
  case shuffle
  case `repeat`

  static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
    .shuffle: "Aleatorio",
    .`repeat`: "Repetir",
  ]
}

@available(iOS 27.0, *)
@AppEnum(schema: .audio.queueInsertionLocation)
enum GhostQueueLocation: String {
  case next
  case tail

  static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
    .next: "Poner después",
    .tail: "Poner al final",
  ]
}

@available(iOS 27.0, *)
@UnionValue
enum GhostAudioItem {
  case song(GhostSongEntity)
  case artist(GhostArtistEntity)
  case playlist(GhostPlaylistEntity)
}

@available(iOS 27.0, *)
enum GhostSiriSearch {
  static let favorites = "fav"
  static let resume = "resume"
  /// La canción que está sonando.
  static let current = "now"

  static func item(_ id: String) -> [String: String]? {
    GhostSiriStore.catalog().first { $0["id"] == id }
  }

  static func name(for id: String) -> String {
    if id == favorites { return "Favoritos" }
    if id == resume { return "Tu música" }
    if id == current {
      let title = GhostSiriStore.now("title")
      return title.isEmpty ? "Esta canción" : title
    }
    if let name = item(id)?["name"] { return name }
    return id.hasPrefix("q:") ? String(id.dropFirst(2)) : id
  }

  static func artist(for id: String) -> String {
    id == current ? GhostSiriStore.now("artist") : item(id)?["artist"] ?? ""
  }

  static func currentSong() -> GhostSongEntity {
    GhostSongEntity(id: current, title: name(for: current), artistName: artist(for: current))
  }

  /// Playlists cuyo nombre se parece a lo que se dijo.
  static func playlists(_ text: String) -> [GhostPlaylistEntity] {
    let words = GhostSiriStore.fold(text).split { !$0.isLetter && !$0.isNumber }.map(String.init)
      .filter { !filler.contains($0) }
    if words.contains(where: { $0.hasPrefix("favorit") }) {
      return [GhostPlaylistEntity(id: favorites, title: "Favoritos")]
    }
    let lists = GhostSiriStore.catalog().filter { $0["kind"] == "playlist" }
    let found = lists.filter { item in
      let name = GhostSiriStore.fold(item["name"] ?? "")
      return words.isEmpty || words.allSatisfy { name.contains($0) }
    }
    return found.compactMap { item in
      guard let id = item["id"], let name = item["name"] else { return nil }
      return GhostPlaylistEntity(id: id, title: name)
    }
  }

  static func entity(_ item: [String: String]) -> GhostAudioItem? {
    guard let id = item["id"], let name = item["name"] else { return nil }
    switch item["kind"] {
    case "playlist": return .playlist(GhostPlaylistEntity(id: id, title: name))
    case "artist": return .artist(GhostArtistEntity(id: id, name: name))
    default:
      return .song(GhostSongEntity(id: id, title: name, artistName: item["artist"] ?? ""))
    }
  }

  /// Palabras que Siri a veces deja en el pedido y no son el nombre de nada.
  private static let filler: Set<String> = [
    "mi", "mis", "tu", "tus", "la", "las", "el", "los", "una", "un", "de", "en", "por", "favor",
    "pon", "ponme", "reproduce", "playlist", "playlists", "lista", "listas", "reproduccion",
    "musica", "cancion", "canciones", "algo", "ghostmusic", "ghost", "music", "my", "play", "some",
  ]

  static func find(_ text: String) -> [GhostAudioItem] {
    let wanted = GhostSiriStore.fold(text)
    let known = GhostSiriStore.catalog()
    let names = known.map { GhostSiriStore.fold($0["name"] ?? "") }

    if let index = names.firstIndex(of: wanted), let found = entity(known[index]) {
      return [found]
    }
    let words = wanted.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    let useful = words.filter { !filler.contains($0) }
    if useful.contains(where: { $0.hasPrefix("favorit") }) && useful.count == 1 {
      return [.playlist(GhostPlaylistEntity(id: favorites, title: "Favoritos"))]
    }
    if useful.isEmpty || useful == ["esta"] || useful == ["suena"] || useful == ["esta", "sonando"] {
      if words.contains("esta") { return [.song(currentSong())] }
      return words.contains(where: { $0.hasPrefix("playlist") || $0.hasPrefix("lista") })
        ? [.playlist(GhostPlaylistEntity(id: favorites, title: "Favoritos"))]
        : anything()
    }
    let short = useful.joined(separator: " ")
    if let index = names.firstIndex(of: short), let found = entity(known[index]) {
      return [found]
    }
    // "Judas de Lady Gaga": el título al inicio y el artista en el pedido.
    for (index, item) in known.enumerated() where item["kind"] == "song" {
      let artist = GhostSiriStore.fold(item["artist"] ?? "")
      if !names[index].isEmpty, !artist.isEmpty,
        wanted.hasPrefix(names[index] + " "), wanted.contains(artist),
        let found = entity(item)
      {
        return [found]
      }
    }
    // No es algo tuyo: la app lo busca al abrir.
    return [.song(GhostSongEntity(id: "q:" + text, title: text, artistName: ""))]
  }

  static func anything() -> [GhostAudioItem] {
    [.playlist(GhostPlaylistEntity(id: resume, title: "Tu música"))]
  }
}

@available(iOS 27.0, *)
struct GhostAudioQuery: IntentValueQuery {
  func values(for input: AudioSearch) async throws -> [GhostAudioItem] {
    switch input.criteria {
    case .searchQuery(let text):
      return GhostSiriSearch.find(text)
    default:
      return GhostSiriSearch.anything()
    }
  }
}

@available(iOS 27.0, *)
@AppIntent(schema: .audio.playAudio)
struct GhostPlayAudioIntent: AudioStartingIntent {
  static var openAppWhenRun: Bool = true

  var audioEntity: GhostAudioItem
  var playbackAttributes: Set<GhostPlaybackAttributes>
  var warmupAudioQueueResult: GhostWarmupResult?
  var queueLocation: GhostQueueLocation?

  @MainActor
  func perform() async throws -> some IntentResult {
    switch audioEntity {
    case .song(let song):
      // "Ponela después" o "agregala a la cola": no corta lo que suena.
      switch queueLocation {
      case .next: GhostSiriStore.send("next", id: song.id, name: song.spoken)
      case .tail: GhostSiriStore.send("tail", id: song.id, name: song.spoken)
      default:
        if song.id == GhostSiriSearch.current {
          GhostSiriStore.send("resume")
        } else {
          GhostSiriStore.send("play", id: song.id, name: song.spoken)
        }
      }
    case .artist(let artist):
      GhostSiriStore.send("play", id: artist.id, name: artist.name)
    case .playlist(let playlist):
      switch playlist.id {
      case GhostSiriSearch.favorites: GhostSiriStore.send("favorites")
      case GhostSiriSearch.resume: GhostSiriStore.send("resume")
      default: GhostSiriStore.send("play", id: playlist.id, name: playlist.title)
      }
    }
    return .result()
  }
}

@available(iOS 27.0, *)
@AppEnum(schema: .audio.affinityState)
enum GhostAffinity: String {
  case like
  case dislike
  case unset

  static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
    .like: "Me gusta",
    .dislike: "No me gusta",
    .unset: "Quitar",
  ]
}

/// "Me gusta esta canción": la guarda en Favoritos.
@available(iOS 27.0, *)
@AppIntent(schema: .audio.updateAudioAffinity)
struct GhostAffinityIntent {
  static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

  var affinityState: GhostAffinity
  var target: GhostAudioItem

  @MainActor
  func perform() async throws -> some IntentResult {
    guard case .song(let song) = target else { return .result() }
    let action = affinityState == .like ? "like" : "unlike"
    if GhostSiriStore.send(action, id: song.id, name: song.spoken) {
      try? await Task.sleep(nanoseconds: 1_200_000_000)
    } else {
      try await continueInForeground(alwaysConfirm: false)
    }
    return .result()
  }
}

/// "Agregá esta canción a mi playlist…"
@available(iOS 27.0, *)
@AppIntent(schema: .audio.addToPlaylist)
struct GhostAddToPlaylistIntent {
  static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

  var audioEntity: GhostAudioItem
  var playlist: GhostPlaylistEntity

  @MainActor
  func perform() async throws -> some IntentResult {
    guard case .song(let song) = audioEntity else { return .result() }
    if GhostSiriStore.send("add", id: song.id, name: song.spoken, playlist: playlist.id) {
      try? await Task.sleep(nanoseconds: 1_200_000_000)
    } else {
      try await continueInForeground(alwaysConfirm: false)
    }
    return .result()
  }
}
#endif
