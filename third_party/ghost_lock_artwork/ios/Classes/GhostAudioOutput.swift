import AVFoundation
import AVKit
import Flutter
import UIKit

/// Salida de audio en iPhone: abre la lista de Apple (parlantes, audífonos
/// Bluetooth, AirPlay) y avisa por dónde está sonando.
///
/// iOS no deja que una app cambie la salida por su cuenta: solo se puede abrir
/// esa lista, y la abre el botón de AVRoutePickerView.
final class GhostAudioOutput: NSObject, AVRoutePickerViewDelegate {
  static let shared = GhostAudioOutput()

  private var channel: FlutterMethodChannel?
  private var picker: AVRoutePickerView?
  private var watching = false

  func attach(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "ghost_music/audio_output",
      binaryMessenger: messenger
    )
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      switch call.method {
      case "startWatching":
        self.startWatching()
        result(nil)
      case "stopWatching":
        self.stopWatching()
        result(nil)
      case "getState":
        result(self.state())
      case "showSystemPicker":
        self.showPicker(result)
      case "selectRoute":
        // Cualquier opción se elige en la lista de Apple.
        self.showPicker(result)
      case "setVolume":
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  // MARK: La lista de Apple

  private func showPicker(_ result: @escaping FlutterResult) {
    guard let host = Self.topController()?.view else {
      result(false)
      return
    }
    removePicker()
    // Casi invisible, abajo al centro: en iPad la lista sale desde ahí.
    let view = AVRoutePickerView(
      frame: CGRect(x: host.bounds.midX - 22, y: host.bounds.maxY - 120, width: 44, height: 44)
    )
    view.prioritizesVideoDevices = false
    view.alpha = 0.02
    view.delegate = self
    host.addSubview(view)
    view.layoutIfNeeded()
    picker = view
    press(view, attempt: 0, result: result)
  }

  /// El botón a veces aparece un instante después que la vista.
  private func press(
    _ view: AVRoutePickerView,
    attempt: Int,
    result: @escaping FlutterResult
  ) {
    if let button = Self.button(in: view) {
      button.sendActions(for: .touchUpInside)
      result(true)
      return
    }
    guard attempt < 6 else {
      removePicker()
      result(false)
      return
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
      guard let self = self, self.picker === view else {
        result(false)
        return
      }
      self.press(view, attempt: attempt + 1, result: result)
    }
  }

  func routePickerViewDidEndPresentingRoutes(_ routePickerView: AVRoutePickerView) {
    if picker === routePickerView { removePicker() }
  }

  private func removePicker() {
    picker?.removeFromSuperview()
    picker = nil
  }

  private static func button(in view: UIView) -> UIButton? {
    for child in view.subviews {
      if let button = child as? UIButton { return button }
      if let button = button(in: child) { return button }
    }
    return nil
  }

  private static func topController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let windows = scenes.flatMap { $0.windows }
    let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first
    var top = window?.rootViewController
    while let presented = top?.presentedViewController, !presented.isBeingDismissed {
      top = presented
    }
    return top
  }

  // MARK: Por dónde suena

  private func startWatching() {
    guard !watching else { return }
    watching = true
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(routeChanged),
      name: AVAudioSession.routeChangeNotification,
      object: nil
    )
  }

  private func stopWatching() {
    guard watching else { return }
    watching = false
    NotificationCenter.default.removeObserver(
      self,
      name: AVAudioSession.routeChangeNotification,
      object: nil
    )
  }

  @objc private func routeChanged() {
    DispatchQueue.main.async { [weak self] in
      guard let self = self, self.watching else { return }
      self.channel?.invokeMethod("audioOutputChanged", arguments: self.state())
    }
  }

  private func state() -> [String: Any] {
    let session = AVAudioSession.sharedInstance()
    let routes: [[String: Any]] = session.currentRoute.outputs.map { port in
      [
        "id": port.uid,
        "name": port.portName,
        "type": Self.kind(port.portType),
        "selected": true,
        "selectable": true,
      ]
    }
    return [
      "supported": true,
      "routes": routes,
      "volume": Double(session.outputVolume),
      "hasSystemPicker": true,
      "volumeAdjustable": false,
      "selectionConfirmed": true,
    ]
  }

  private static func kind(_ port: AVAudioSession.Port) -> String {
    switch port {
    case .builtInSpeaker, .builtInReceiver: return "speaker"
    case .headphones, .lineOut: return "wired"
    case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP: return "bluetooth"
    case .usbAudio: return "usb"
    default: return "other"
    }
  }
}
