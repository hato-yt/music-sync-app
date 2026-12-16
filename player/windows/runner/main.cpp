#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

namespace {

// Same class name as win32_window.cpp kWindowClassName.
constexpr const wchar_t kFlutterWindowClass[] =
    L"FLUTTER_RUNNER_WIN32_WINDOW";
// Must match the title set in windows_integration.dart (kAppName).
constexpr const wchar_t kAppWindowTitle[] = L"MusicSync";
constexpr const wchar_t kSingleInstanceMutexName[] =
    L"Local\\MusicSyncPlayer.SingleInstance";

// A second launch must not start another playback process: show the window of
// the already-running instance instead and exit this process immediately.
bool EnsureSingleInstance() {
  const HANDLE mutex =
      ::CreateMutexW(nullptr, TRUE, kSingleInstanceMutexName);
  if (mutex == nullptr) {
    return false;
  }
  if (::GetLastError() == ERROR_ALREADY_EXISTS) {
    ::CloseHandle(mutex);
    const HWND existing =
        ::FindWindowW(kFlutterWindowClass, kAppWindowTitle);
    if (existing != nullptr) {
      if (::IsIconic(existing)) {
        ::ShowWindow(existing, SW_RESTORE);
      } else {
        ::ShowWindow(existing, SW_SHOW);
      }
      ::SetForegroundWindow(existing);
    }
    return false;
  }
  // Keep the handle for the process lifetime; the OS releases it on exit.
  return true;
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  if (!EnsureSingleInstance()) {
    return EXIT_SUCCESS;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"MusicSync", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
