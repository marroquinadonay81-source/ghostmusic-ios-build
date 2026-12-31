// Cambiar el ícono de GhostMusic en la pantalla de inicio (iPhone).
// Los íconos los agrega ghost_widgets.rb al armar la app.

import Flutter
import UIKit

enum GhostAppIcon {
  private static var channel: FlutterMethodChannel?

  static func attach(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "ghost_music/app_icon", binaryMessenger: messenger)
    self.channel = channel
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "current":
        result(UIApplication.shared.alternateIconName ?? "")
      case "set":
        guard UIApplication.shared.supportsAlternateIcons else {
          result(false)
          return
        }
        let name = call.arguments as? String ?? ""
        UIApplication.shared.setAlternateIconName(name.isEmpty ? nil : name) { error in
          DispatchQueue.main.async { result(error == nil) }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
