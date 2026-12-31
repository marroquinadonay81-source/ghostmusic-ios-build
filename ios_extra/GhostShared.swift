
// MARK: - Botones de los widgets (van en la app y en la extensión)
//
// Al tocar un botón, iOS corre esto dentro de GhostMusic. Si la app está viva,
// lo hace sin abrirse; si estaba cerrada, se abre y sigue ahí.

import AppIntents
import Foundation

enum GhostRemote {
  static let pendingKey = "ghost_widget_pending"

  /// Devuelve true si la app estaba lista y ya lo está haciendo.
  @MainActor
  static func send(_ action: String) -> Bool {
    let box = NSMutableDictionary()
    NotificationCenter.default.post(
      name: Notification.Name("GhostWidgetAction"), object: action, userInfo: ["box": box])
    if box["handled"] as? Bool == true { return true }
    UserDefaults.standard.set(
      ["action": action, "at": Date().timeIntervalSince1970] as [String: Any], forKey: pendingKey)
    return false
  }
}

@available(iOS 18.0, *)
struct GhostActionIntent: AudioPlaybackIntent, LiveActivityIntent {
  static var title: LocalizedStringResource = "Botón de GhostMusic"
  static var isDiscoverable: Bool = false

  @available(iOS 26.0, *)
  static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

  @Parameter(title: "Acción")
  var action: String

  init() { action = "toggle" }
  init(_ action: String) { self.action = action }

  @MainActor
  func perform() async throws -> some IntentResult {
    #if !GHOST_WIDGET
      if GhostRemote.send(action) {
        // Un momento para que cambie la música antes de redibujar el widget.
        try? await Task.sleep(nanoseconds: 900_000_000)
      } else if #available(iOS 26.0, *) {
        try? await continueInForeground(alwaysConfirm: false)
      }
    #endif
    return .result()
  }
}

@available(iOS 18.0, *)
struct GhostPlayingIntent: SetValueIntent, AudioPlaybackIntent {
  static var title: LocalizedStringResource = "Reproducir o pausar"
  static var isDiscoverable: Bool = false

  @available(iOS 26.0, *)
  static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

  @Parameter(title: "Sonando")
  var value: Bool

  @MainActor
  func perform() async throws -> some IntentResult {
    #if !GHOST_WIDGET
      if GhostRemote.send(value ? "play" : "pause") {
        try? await Task.sleep(nanoseconds: 900_000_000)
      } else if #available(iOS 26.0, *) {
        try? await continueInForeground(alwaysConfirm: false)
      }
    #endif
    return .result()
  }
}

/// "¿Qué está sonando?": abre la app y se pone a escuchar. Para usar el
/// micrófono, iOS pide que la app esté en pantalla.
@available(iOS 17.0, *)
struct GhostListenIntent: AppIntent {
  static var title: LocalizedStringResource = "¿Qué está sonando?"
  static var description = IntentDescription("Reconoce la canción que se oye a tu alrededor.")
  static var openAppWhenRun: Bool = true

  @MainActor
  func perform() async throws -> some IntentResult {
    #if !GHOST_WIDGET
      _ = GhostRemote.send("identify")
    #endif
    return .result()
  }
}
