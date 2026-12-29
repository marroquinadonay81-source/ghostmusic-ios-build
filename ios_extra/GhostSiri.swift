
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

  @MainActor
  static func send(_ action: String, id: String = "", name: String = "") {
    let order: [String: Any] = [
      "action": action, "id": id, "name": name,
      "at": Date().timeIntervalSince1970,
    ]
    UserDefaults.standard.set(order, forKey: pendingKey)
    NotificationCenter.default.post(name: Notification.Name("GhostSiriOrder"), object: nil)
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
}
