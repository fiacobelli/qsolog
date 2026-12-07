// lib/services/win32_job_object.dart
//
// Windows-only: wraps the handful of Win32 "Job Object" APIs needed to make
// the OS kernel itself kill a spawned child process (rigctld) the instant
// this app's own process ends — gracefully closed, crashed, or force-killed
// alike. This doesn't depend on any Flutter/Dart-side shutdown hook firing
// (Flutter's didRequestAppExit() isn't wired up for the Windows window
// close button by the stock `flutter create` template), so it's the
// reliable way to guarantee cleanup on this platform.
//
// Hand-rolled via dart:ffi (plus package:ffi for native allocation) rather
// than the full `win32` package, to avoid pulling in its much larger API
// surface for five functions.
import 'dart:ffi';
import 'package:ffi/ffi.dart';

final class _JobObjectBasicLimitInformation extends Struct {
  @Int64()
  external int perProcessUserTimeLimit;
  @Int64()
  external int perJobUserTimeLimit;
  @Uint32()
  external int limitFlags;
  @Uint64()
  external int minimumWorkingSetSize;
  @Uint64()
  external int maximumWorkingSetSize;
  @Uint32()
  external int activeProcessLimit;
  @Uint64()
  external int affinity;
  @Uint32()
  external int priorityClass;
  @Uint32()
  external int schedulingClass;
}

final class _IoCounters extends Struct {
  @Uint64()
  external int readOperationCount;
  @Uint64()
  external int writeOperationCount;
  @Uint64()
  external int otherOperationCount;
  @Uint64()
  external int readTransferCount;
  @Uint64()
  external int writeTransferCount;
  @Uint64()
  external int otherTransferCount;
}

final class _JobObjectExtendedLimitInformation extends Struct {
  external _JobObjectBasicLimitInformation basicLimitInformation;
  external _IoCounters ioInfo;
  @Uint64()
  external int processMemoryLimit;
  @Uint64()
  external int jobMemoryLimit;
  @Uint64()
  external int peakProcessMemoryUsed;
  @Uint64()
  external int peakJobMemoryUsed;
}

const int _jobObjectExtendedLimitInformation = 9;
const int _jobObjectLimitKillOnJobClose = 0x00002000;
const int _processTerminate = 0x0001;
const int _processSetQuota = 0x0100;

typedef _CreateJobObjectWNative = Pointer<Void> Function(Pointer<Void> lpJobAttributes, Pointer<Utf16> lpName);
typedef _CreateJobObjectWDart = Pointer<Void> Function(Pointer<Void> lpJobAttributes, Pointer<Utf16> lpName);

typedef _SetInformationJobObjectNative = Int32 Function(
    Pointer<Void> hJob, Int32 jobObjectInformationClass, Pointer<Void> lpJobObjectInformation, Uint32 cbJobObjectInformationLength);
typedef _SetInformationJobObjectDart = int Function(
    Pointer<Void> hJob, int jobObjectInformationClass, Pointer<Void> lpJobObjectInformation, int cbJobObjectInformationLength);

typedef _AssignProcessToJobObjectNative = Int32 Function(Pointer<Void> hJob, Pointer<Void> hProcess);
typedef _AssignProcessToJobObjectDart = int Function(Pointer<Void> hJob, Pointer<Void> hProcess);

typedef _OpenProcessNative = Pointer<Void> Function(Uint32 dwDesiredAccess, Int32 bInheritHandle, Uint32 dwProcessId);
typedef _OpenProcessDart = Pointer<Void> Function(int dwDesiredAccess, int bInheritHandle, int dwProcessId);

typedef _CloseHandleNative = Int32 Function(Pointer<Void> hObject);
typedef _CloseHandleDart = int Function(Pointer<Void> hObject);

/// Ensures a spawned process is killed the moment this app's own process
/// ends, by assigning it to a Windows "Job Object" with
/// JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE set. Call-site must guard with
/// `Platform.isWindows` — this file assumes kernel32.dll exists.
class Win32JobObject {
  Pointer<Void>? _hJob;

  bool _ensureJobCreated() {
    if (_hJob != null) return true;
    try {
      final kernel32 = DynamicLibrary.open('kernel32.dll');
      final createJobObjectW =
          kernel32.lookupFunction<_CreateJobObjectWNative, _CreateJobObjectWDart>('CreateJobObjectW');
      final setInformationJobObject = kernel32
          .lookupFunction<_SetInformationJobObjectNative, _SetInformationJobObjectDart>('SetInformationJobObject');

      final hJob = createJobObjectW(nullptr, nullptr);
      if (hJob.address == 0) return false;

      final info = calloc<_JobObjectExtendedLimitInformation>();
      try {
        info.ref.basicLimitInformation.limitFlags = _jobObjectLimitKillOnJobClose;
        final ok = setInformationJobObject(
          hJob,
          _jobObjectExtendedLimitInformation,
          info.cast<Void>(),
          sizeOf<_JobObjectExtendedLimitInformation>(),
        );
        if (ok == 0) return false;
      } finally {
        calloc.free(info);
      }

      _hJob = hJob;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Assigns the process with [pid] to the kill-on-close job object.
  /// Returns false (never throws) on any failure — callers should treat
  /// that as "no extra guarantee," not a fatal error.
  bool assignProcess(int pid) {
    try {
      if (!_ensureJobCreated()) return false;
      final kernel32 = DynamicLibrary.open('kernel32.dll');
      final openProcess = kernel32.lookupFunction<_OpenProcessNative, _OpenProcessDart>('OpenProcess');
      final assignProcessToJobObject = kernel32
          .lookupFunction<_AssignProcessToJobObjectNative, _AssignProcessToJobObjectDart>('AssignProcessToJobObject');
      final closeHandle = kernel32.lookupFunction<_CloseHandleNative, _CloseHandleDart>('CloseHandle');

      final hProcess = openProcess(_processTerminate | _processSetQuota, 0, pid);
      if (hProcess.address == 0) return false;
      try {
        return assignProcessToJobObject(_hJob!, hProcess) != 0;
      } finally {
        closeHandle(hProcess);
      }
    } catch (_) {
      return false;
    }
  }
}
