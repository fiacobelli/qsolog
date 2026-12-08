#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <shlwapi.h> //for the working path routing
#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Set working directory to where the .exe file is.
  wchar_t exePath[MAX_PATH];
  GetModuleFileNameW(nullptr, exePath, MAX_PATH);
  PathRemoveFileSpecW(exePath);
  SetCurrentDirectoryW(exePath);

  // Take care of not using GPUs
  ::SetEnvironmentVariable(L"FLUTTER_ENGINE_SWITCHES", L"2");
  ::SetEnvironmentVariable(L"FLUTTER_ENGINE_SWITCH_0", L"--disable-gpu");
  ::SetEnvironmentVariable(L"FLUTTER_ENGINE_SWITCH_1", L"--disable-gpu-compositing");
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
  // Wider than a typical mobile-style form factor so wide rows in plugin
  // screens (e.g. POTA hunter/activator) don't overflow horizontally.
  Win32Window::Size size(900, 910);
  if (!window.Create(L"qsolog", origin, size)) {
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
