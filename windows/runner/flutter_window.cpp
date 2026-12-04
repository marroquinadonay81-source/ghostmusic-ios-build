#include "flutter_window.h"

#include <optional>
#include <string>
#include <flutter/standard_method_codec.h>

#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  incoming_csv_ = std::make_unique<IncomingCsvBridge>(
      flutter_controller_->engine()->messenger());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "ghost/desktop_window",
          &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        if (call.method_name() == "setTaskbarProgress") {
          std::string state = "none";
          double value = 0;
          const auto* args =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (args) {
            auto s = args->find(flutter::EncodableValue(std::string("state")));
            if (s != args->end()) {
              if (const auto* text = std::get_if<std::string>(&s->second)) {
                state = *text;
              }
            }
            auto v = args->find(flutter::EncodableValue(std::string("value")));
            if (v != args->end()) {
              if (const auto* number = std::get_if<double>(&v->second)) {
                value = *number;
              }
            }
          }
          SetTaskbarProgress(state, value);
          result->Success();
          return;
        }
        if (call.method_name() != "toggleFullScreen") {
          result->NotImplemented();
        } else if (ToggleFullScreen()) {
          result->Success();
        } else {
          result->Error("window_unavailable", "Unable to change fullscreen mode");
        }
      });

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (taskbar_) {
    taskbar_->Release();
    taskbar_ = nullptr;
  }
  incoming_csv_ = nullptr;
  window_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::SetTaskbarProgress(const std::string& state,
                                       double value) {
  if (!taskbar_) {
    if (FAILED(CoCreateInstance(CLSID_TaskbarList, nullptr,
                                CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&taskbar_))) ||
        !taskbar_) {
      taskbar_ = nullptr;
      return;
    }
    if (FAILED(taskbar_->HrInit())) {
      taskbar_->Release();
      taskbar_ = nullptr;
      return;
    }
  }
  const HWND window = GetHandle();
  if (!window) return;
  TBPFLAG flag = TBPF_NOPROGRESS;
  if (state == "normal") {
    flag = TBPF_NORMAL;
  } else if (state == "indeterminate") {
    flag = TBPF_INDETERMINATE;
  } else if (state == "error") {
    flag = TBPF_ERROR;
  } else if (state == "paused") {
    flag = TBPF_PAUSED;
  }
  taskbar_->SetProgressState(window, flag);
  if (flag == TBPF_NORMAL || flag == TBPF_ERROR || flag == TBPF_PAUSED) {
    if (value < 0) value = 0;
    if (value > 1) value = 1;
    taskbar_->SetProgressValue(window,
                               static_cast<ULONGLONG>(value * 1000), 1000);
  }
}

bool FlutterWindow::ToggleFullScreen() {
  const HWND window = GetHandle();
  if (!is_full_screen_) {
    MONITORINFO monitor = {};
    monitor.cbSize = sizeof(monitor);
    windowed_placement_.length = sizeof(windowed_placement_);
    if (!GetWindowPlacement(window, &windowed_placement_) ||
        !GetMonitorInfo(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST),
                        &monitor)) {
      return false;
    }
    windowed_style_ = GetWindowLongPtr(window, GWL_STYLE);
    SetWindowLongPtr(window, GWL_STYLE,
                     windowed_style_ & ~WS_OVERLAPPEDWINDOW);
    SetWindowPos(window, HWND_TOP, monitor.rcMonitor.left, monitor.rcMonitor.top,
                 monitor.rcMonitor.right - monitor.rcMonitor.left,
                 monitor.rcMonitor.bottom - monitor.rcMonitor.top,
                 SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
  } else {
    SetWindowLongPtr(window, GWL_STYLE, windowed_style_);
    // WINDOWPLACEMENT preserves both the restored bounds and maximized state.
    SetWindowPlacement(window, &windowed_placement_);
    SetWindowPos(window, nullptr, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER |
                     SWP_FRAMECHANGED);
  }
  is_full_screen_ = !is_full_screen_;
  return true;
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (incoming_csv_ && incoming_csv_->HandleMessage(message, wparam, lparam)) {
    return TRUE;
  }
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
