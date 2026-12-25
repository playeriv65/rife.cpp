#include "app_window.h"

#include <commctrl.h>
#include <dwmapi.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <cmath>
#include <string>
#include <vector>

#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

namespace {

constexpr wchar_t kClass[] = L"RIFE_PICTURE";
constexpr UINT_PTR kRest = 1;     // timer: the mouse stands still
constexpr UINT kRestTime = 250;  // ms

// mpv disables its window in ours, so that the mouse finds this one; it lets
// the mouse through to the window behind, Flutter's.
LRESULT CALLBACK Procedure(HWND window, UINT message, WPARAM wparam,
                           LPARAM lparam) {
  if (message == WM_NCHITTEST) return HTTRANSPARENT;
  return DefWindowProc(window, message, wparam, lparam);
}

}  // namespace

AppWindow::AppWindow(HWND window, flutter::FlutterViewController* controller)
    : window_(window),
      view_(controller->view()->GetNativeWindow()),
      channel_(std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          controller->engine()->messenger(), "app_window",
          &flutter::StandardMethodCodec::GetInstance())) {
  channel_->SetMethodCallHandler(
      [this](const Call& call, std::unique_ptr<Result> result) {
        Respond(call, std::move(result));
      });
  SetWindowSubclass(view_, ViewProcedure, 0, reinterpret_cast<DWORD_PTR>(this));
}

AppWindow::~AppWindow() { RemoveWindowSubclass(view_, ViewProcedure, 0); }

LRESULT CALLBACK AppWindow::ViewProcedure(HWND window, UINT message,
                                          WPARAM wparam, LPARAM lparam,
                                          UINT_PTR, DWORD_PTR self) {
  auto* app = reinterpret_cast<AppWindow*>(self);
  if (message == WM_SIZE && app->sizing_) {
    app->Stretch(LOWORD(lparam), HIWORD(lparam));
    return 0;
  }
  return DefSubclassProc(window, message, wparam, lparam);
}

void AppWindow::Respond(const Call& call, std::unique_ptr<Result> result) {
  if (call.method_name() == "createPicture") {
    if (!area_) Create();
    // All handles fit into 32 bits, and mpv takes no negative number
    const auto handle = static_cast<uint32_t>(reinterpret_cast<uintptr_t>(area_));
    return result->Success(flutter::EncodableValue(static_cast<int64_t>(handle)));
  }
  if (call.method_name() == "placePicture") {
    const auto& place = std::get<flutter::EncodableList>(*call.arguments());
    const auto logical = [&](size_t i) { return std::get<int32_t>(place[i]); };
    const double scale = GetDpiForWindow(view_) / 96.0;
    const auto pixels = [&](int32_t edge) {
      return static_cast<int>(std::lround(edge * scale));
    };
    place_ = {pixels(logical(0)), pixels(logical(1)),
              pixels(logical(0) + logical(2)), pixels(logical(1) + logical(3))};
    RECT view;
    GetClientRect(view_, &view);
    if (sizing_) {
      Stretch(view.right, view.bottom);
    } else {
      PlaceArea(place_);
    }
    return result->Success();
  }
  if (call.method_name() == "hidePicture") {
    ShowWindow(area_, SW_HIDE);
    return result->Success();
  }
  if (call.method_name() == "setFullScreen") {
    SetFullScreen(std::get<bool>(*call.arguments()));
    return result->Success();
  }
  if (call.method_name() == "setSmall") {
    SetSmall(std::get_if<double>(call.arguments()));
    return result->Success();
  }
  if (call.method_name() == "setOnTop") {
    SetWindowPos(window_,
                 std::get<bool>(*call.arguments()) ? HWND_TOPMOST
                                                   : HWND_NOTOPMOST,
                 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    return result->Success();
  }
  if (call.method_name() == "copyPicture") {
    const auto& picture = std::get<flutter::EncodableList>(*call.arguments());
    return result->Success(flutter::EncodableValue(
        CopyPicture(std::get<int32_t>(picture[0]), std::get<int32_t>(picture[1]),
                    std::get<std::vector<uint8_t>>(picture[2]))));
  }
  if (call.method_name() == "drag") {
    result->Success();
    // As if the title bar were pressed; returns when the button is up. Flutter
    // has seen the button go down and has to see it go up again.
    if (GetAsyncKeyState(GetSystemMetrics(SM_SWAPBUTTON) ? VK_RBUTTON
                                                         : VK_LBUTTON) >= 0) {
      return;
    }
    ReleaseCapture();
    SendMessage(window_, WM_NCLBUTTONDOWN, HTCAPTION, 0);
    POINT at;
    GetCursorPos(&at);
    ScreenToClient(view_, &at);
    PostMessage(view_, WM_LBUTTONUP, 0, MAKELPARAM(at.x, at.y));
    return;
  }
  if (call.method_name() == "setTitle") {
    const std::string& title = std::get<std::string>(*call.arguments());
    const int length = static_cast<int>(title.size());
    std::wstring wide(
        MultiByteToWideChar(CP_UTF8, 0, title.data(), length, nullptr, 0), 0);
    MultiByteToWideChar(CP_UTF8, 0, title.data(), length, wide.data(),
                        static_cast<int>(wide.size()));
    SetWindowText(window_, wide.c_str());
    return result->Success();
  }
  if (call.method_name() == "setDark") {
    if (std::get<bool>(*call.arguments())) {
      const BOOL dark = TRUE;
      DwmSetWindowAttribute(window_, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark,
                            sizeof(dark));
    } else {
      SendMessage(window_, WM_DWMCOLORIZATIONCOLORCHANGED, 0, 0);
    }
    return result->Success();
  }
  result->NotImplemented();
}

void AppWindow::Watch(UINT message, WPARAM wparam) {
  if (message == WM_SIZING && !sizing_) {
    RECT view;
    GetClientRect(view_, &view);
    laid_out_ = {view.right, view.bottom};
    sizing_ = view.right > 0 && view.bottom > 0;
  }
  if (message == WM_SIZING) SetTimer(window_, kRest, kRestTime, nullptr);
  if (message == WM_TIMER && wparam == kRest) {
    KillTimer(window_, kRest);
    if (sizing_) LayOut();
  }
  if (message == WM_EXITSIZEMOVE && sizing_) {
    KillTimer(window_, kRest);
    LayOut();
    sizing_ = false;
  }

  // The system shuts down or the user logs off: this program will be ended
  // without being asked
  if (message == WM_QUERYENDSESSION) channel_->InvokeMethod("ending", nullptr);

  const char* drag = nullptr;
  if (message == WM_EXITSIZEMOVE) drag = "none";
  if (message == WM_MOVING && !dragged_) drag = "move";
  if (message == WM_SIZING && !dragged_) drag = "size";
  if (!drag) return;
  dragged_ = message != WM_EXITSIZEMOVE;
  channel_->InvokeMethod("dragged",
                         std::make_unique<flutter::EncodableValue>(drag));
}

void AppWindow::PlaceArea(const RECT& place) {
  SetWindowPos(area_, HWND_TOP, place.left, place.top,
               place.right - place.left, place.bottom - place.top,
               SWP_NOACTIVATE | SWP_SHOWWINDOW);
}

// The picture goes where the stretched frame of Flutter leaves room for it.
void AppWindow::Stretch(int width, int height) {
  if (!area_ || !IsWindowVisible(area_)) return;
  PlaceArea({MulDiv(place_.left, width, laid_out_.cx),
             MulDiv(place_.top, height, laid_out_.cy),
             MulDiv(place_.right, width, laid_out_.cx),
             MulDiv(place_.bottom, height, laid_out_.cy)});
}

// Gives Flutter the size that the window has now.
void AppWindow::LayOut() {
  RECT view;
  GetClientRect(view_, &view);
  laid_out_ = {view.right, view.bottom};
  sizing_ = false;
  SendMessage(view_, WM_SIZE, SIZE_RESTORED,
              MAKELPARAM(view.right, view.bottom));
  sizing_ = true;
}

void AppWindow::Create() {
  WNDCLASS window_class = {};
  window_class.lpszClassName = kClass;
  window_class.lpfnWndProc = Procedure;
  window_class.hInstance = GetModuleHandle(nullptr);
  window_class.hbrBackground = static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH));
  RegisterClass(&window_class);
  // Inside Flutter's window, which takes the dropped files: Windows looks for
  // that window from the one under the mouse outwards.
  area_ = CreateWindow(kClass, nullptr, WS_CHILD | WS_CLIPCHILDREN, 0, 0, 1, 1,
                       view_, nullptr, window_class.hInstance, nullptr);
}

// Red, green, blue and alpha of every pixel, from the top; the clipboard wants
// blue first and the lowest row first.
bool AppWindow::CopyPicture(int width, int height,
                            const std::vector<uint8_t>& pixels) {
  const HGLOBAL memory =
      GlobalAlloc(GMEM_MOVEABLE, sizeof(BITMAPINFOHEADER) + pixels.size());
  if (!memory) return false;
  auto* header = static_cast<BITMAPINFOHEADER*>(GlobalLock(memory));
  *header = {sizeof(BITMAPINFOHEADER), width, height, 1, 32, BI_RGB};
  auto* to = reinterpret_cast<uint8_t*>(header + 1);
  for (int y = height - 1; y >= 0; y--) {
    const uint8_t* from = pixels.data() + 4 * static_cast<size_t>(width) * y;
    for (int x = 0; x < width; x++, from += 4, to += 4) {
      to[0] = from[2];
      to[1] = from[1];
      to[2] = from[0];
      to[3] = 255;
    }
  }
  GlobalUnlock(memory);
  if (OpenClipboard(window_)) {
    // From here on the memory belongs to the clipboard
    const bool taken = EmptyClipboard() && SetClipboardData(CF_DIB, memory);
    CloseClipboard();
    if (taken) return true;
  }
  GlobalFree(memory);
  return false;
}

void AppWindow::SetFullScreen(bool on) {
  if (on == full_screen_) return;
  full_screen_ = on;
  const LONG_PTR style = GetWindowLongPtr(window_, GWL_STYLE);
  if (on) {
    GetWindowPlacement(window_, &placement_);
    MONITORINFO monitor = {sizeof(monitor)};
    GetMonitorInfo(MonitorFromWindow(window_, MONITOR_DEFAULTTONEAREST),
                   &monitor);
    const RECT& r = monitor.rcMonitor;
    SetWindowLongPtr(window_, GWL_STYLE, style & ~WS_OVERLAPPEDWINDOW);
    SetWindowPos(window_, HWND_TOP, r.left, r.top, r.right - r.left,
                 r.bottom - r.top, SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
  } else {
    SetWindowLongPtr(window_, GWL_STYLE, style | WS_OVERLAPPEDWINDOW);
    SetWindowPlacement(window_, &placement_);
    SetWindowPos(window_, nullptr, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER |
                     SWP_FRAMECHANGED);
  }
}

// A small window without a title in the corner of the screen, above all others,
// or without a ratio the one from before. Its edges can still be dragged.
void AppWindow::SetSmall(const double* ratio) {
  if ((ratio != nullptr) == small_) return;
  small_ = ratio != nullptr;
  const LONG_PTR style = GetWindowLongPtr(window_, GWL_STYLE);
  constexpr LONG_PTR kTitle =
      WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX | WS_MAXIMIZEBOX;
  if (small_) {
    GetWindowPlacement(window_, &before_small_);
    if (IsZoomed(window_)) ShowWindow(window_, SW_RESTORE);
    MONITORINFO monitor = {sizeof(monitor)};
    GetMonitorInfo(MonitorFromWindow(window_, MONITOR_DEFAULTTONEAREST),
                   &monitor);
    const double scale = GetDpiForWindow(window_) / 96.0;
    const RECT& r = monitor.rcWork;
    const int gap = static_cast<int>(16 * scale);
    const int width =
        (std::max)(static_cast<int>(400 * scale),
                 static_cast<int>((r.right - r.left) / 4));
    const int height = static_cast<int>(width / *ratio);
    SetWindowLongPtr(window_, GWL_STYLE, style & ~kTitle);
    SetWindowPos(window_, HWND_TOPMOST, r.right - width - gap,
                 r.bottom - height - gap, width, height, SWP_FRAMECHANGED);
  } else {
    SetWindowLongPtr(window_, GWL_STYLE, style | kTitle);
    SetWindowPlacement(window_, &before_small_);
    SetWindowPos(window_, HWND_NOTOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_FRAMECHANGED);
  }
}
