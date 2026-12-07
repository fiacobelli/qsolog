# Rig Control via Hamlib `rigctld` — Specification

Status: **Draft — not yet implemented.** This document specifies the
feature before any code is written. §13 lists decisions that should be
confirmed before implementation starts; each has a recommended default.

## 1. Goal

Let QSOLog talk to the user's radio through [Hamlib](https://hamlib.github.io/)'s
`rigctld` daemon, so that:

1. The app can discover and (best-effort) auto-start `rigctld` if it isn't
   already running.
2. The "Add/Edit Rig" dialog can offer a dropdown of every rig model Hamlib
   supports, instead of a free-text name.
3. After every QSO is logged — from the Standard entry form, Quick Entry, or
   any plugin — the app polls the rig's live VFO (frequency + mode) and uses
   it to seed the *next* entry's defaults.
4. When the user changes frequency/band/mode in the app's UI, that change is
   pushed to the rig, so the app can also act as the control surface.

This is an optional, best-effort integration. **If Hamlib/`rigctld` isn't
present, isn't running, or any rig call fails, the app must behave exactly
as it does today** — no dialogs, no blocked saves, no crashes. Manual
logging with no rig at all remains the primary, fully-supported path.

## 2. Platform scope

Windows, macOS, and Linux desktop builds only. `rigctld` is a desktop
daemon; there is no sensible equivalent on Android/iOS. All new code must
be guarded (e.g. with `Platform.isAndroid || Platform.isIOS` checks, or by
simply not invoking the rig-control service on those platforms) so mobile
builds are unaffected and don't pay any cost for this feature.

## 3. Dependencies

QSOLog does **not** bundle Hamlib. The user must install it themselves
(`brew install hamlib`, `apt install libhamlib-utils`, the Hamlib Windows
installer, etc.) and either have `rigctld` on `PATH` or point the app at it
explicitly (see §8). This should be documented in a new `rig_setup.md`,
following the pattern of the existing `location_setup.md`.

## 4. Terminology

- **`rigctld`** — Hamlib's rig-control daemon. Run standalone, it opens a
  TCP port (default `4532`) and speaks a simple line-based ASCII protocol
  (the same one WSJT-X/N1MM/etc. call "Hamlib NET rigctl").
- **`rigctl`** — Hamlib's one-shot CLI client. Not used by this feature
  directly, but `rigctld -l` (see §6.2) shares the same model list.
- **VFO** — the rig's currently tuned frequency + mode. Hamlib calls this
  "the current VFO" (`VFO_CURR`); multi-VFO rigs (A/B) are out of scope —
  see §13.
- **Model ID** — Hamlib's small integer identifying a rig make/model, e.g.
  `3081` for an Icom IC-7300. Needed to launch `rigctld -m <id> ...`.

## 5. Data model changes

### 5.1 `RigDefinition` (`lib/models/models.dart`)

Current:

```dart
class RigDefinition {
  final String id;
  String name;
  double power;
}
```

New fields (all nullable/defaulted so existing saved rigs round-trip
unchanged — same pattern already used by every other model's `fromJson`):

```dart
class RigDefinition {
  final String id;
  String name;
  double power;

  // Hamlib rig control (all optional — a rig with no model set has no
  // control capability and the app behaves as if this feature doesn't exist)
  int? hamlibModelId;       // Hamlib's numeric model id, e.g. 3081
  String? hamlibDevice;     // serial port, e.g. "COM5" / "/dev/ttyUSB0" — null for network rigs
  int? hamlibBaudRate;      // e.g. 19200; null = let rigctld pick the model default
  String rigctldHost = '127.0.0.1';
  int rigctldPort = 4532;
  bool rigControlEnabled = false; // explicit per-rig opt-in, see §13
}
```

`toJson`/`fromJson` updated accordingly, with every new key defaulted on
read exactly like `power` is today.

### 5.2 No new SQLite columns

This feature never touches the `qsos` table. Polled VFO values only ever
feed `AppState.lastBand/lastMode/lastFreq` (already-existing in-memory
fields) — see §9.3 for why the just-logged QSO itself is never retroactively
edited.

## 6. New service: `lib/services/rig_control_service.dart`

A new stateless-ish service class, following the existing
`QrzService`/`AdifService` convention (plain Dart, no Flutter imports,
called only from `AppState`). Responsibilities:

### 6.1 Discovery & auto-start

```dart
Future<bool> ensureRunning(RigDefinition rig);
```

1. Try a short-timeout TCP connect to `rig.rigctldHost:rig.rigctldPort`
   (e.g. 300ms). If it succeeds, something is already serving that port —
   assume it's `rigctld` (possibly started by the user, WSJT-X, etc.) and
   stop here. **The app must never try to start a second instance if the
   port is already taken.**
2. If the connect fails, look for a `rigctld` executable:
   - Check `PATH` (`Process.run('where', ['rigctld'])` on Windows,
     `Process.run('which', ['rigctld'])` on macOS/Linux).
   - Fall back to a short list of common install locations per OS (e.g.
     `C:\Program Files\hamlib\bin\rigctld.exe`,
     `/usr/local/bin/rigctld`, `/opt/homebrew/bin/rigctld`).
3. If not found: return `false`. Nothing else happens — this is the "if it
   doesn't run, nothing changes" path from the requirement.
4. If found, and the rig has enough config to start it (`hamlibModelId` set;
   `hamlibDevice` set unless the model is a network-only/dummy rig), launch
   it detached:
   `rigctld -m <modelId> [-r <device>] [-s <baud>] -t <port>`
   via `Process.start(..., mode: ProcessStartMode.detachedWithStdio)` so it
   keeps running if the app exits.
5. Poll the port every ~200ms for up to ~2s waiting for it to open. Return
   `true`/`false` accordingly.
6. Any exception anywhere in this method is caught and treated as `false`
   — this method must never throw.

### 6.2 Rig model listing

```dart
Future<List<RigModel>> listSupportedModels();
```

Runs `rigctld -l` (or `--list`) as a one-shot subprocess — **this does not
require a running daemon**, it just dumps Hamlib's compiled-in model table
and exits. Output is tabular, approximately:

```
Rig #  Mfg           Model             Vers.      Status
     1  Hamlib        Dummy             0.4        Stable
  3081  Icom          IC-7300           0.7        Stable
  3085  Icom          IC-7610           0.3        Beta
```

Parse each data line into `RigModel(id: int, mfg: String, model: String)`.
Exact column widths must be confirmed against a real Hamlib install during
implementation (see §13) — the parser should split on 2+ whitespace
characters as a resilient fallback if fixed-width slicing doesn't hold.

Cache the result in memory for the lifetime of the Settings screen session
(it never changes without a Hamlib reinstall); don't re-run the subprocess
on every dialog open.

### 6.3 Wire protocol (rigctld "netrigctl" text protocol)

A persistent `Socket` connection (opened lazily, reconnected on failure,
closed when the app backgrounds/exits) used for:

| Purpose | Command sent | Response |
|---|---|---|
| Get frequency | `f\n` | frequency in Hz, as text |
| Set frequency | `F <hz>\n` | `RPRT 0` on success |
| Get mode | `m\n` | mode name + passband width, two lines |
| Set mode | `M <mode> <passband>\n` | `RPRT 0` on success |

All reads/writes get a short timeout (~500ms). Any socket error closes and
nulls out the connection so the next call re-attempts `ensureRunning` +
reconnect rather than reusing a dead socket.

```dart
Future<RigVfo?> pollVfo(RigDefinition rig);           // §9.3
Future<void> pushVfo(RigDefinition rig, double freqMhz, String? mode); // §9.4
```

`RigVfo` is a tiny new model: `{ double freqMhz, String mode }`.

Hamlib mode names (`USB`, `LSB`, `CW`, `FM`, `AM`, `RTTY`, `PKTUSB`, …) don't
match QSOLog's ADIF-style mode strings 1:1 — needs a small mapping table
both directions (e.g. Hamlib `PKTUSB` ⇄ app `FT8`/`PSK31`/etc. is lossy in
the rig→app direction, since the rig has no idea which digital mode is
running on top of USB). See §13 for how to handle this.

## 7. `AppState` integration (`lib/services/app_state.dart`)

New state:

```dart
bool rigControlAvailable = false;   // true once ensureRunning() succeeds for the active rig
```

New/changed methods:

- **`initialize()`**: after `rigs = await SettingsService.loadRigs()`, if
  `activeRig?.rigControlEnabled == true`, fire-and-forget
  `_rigControl.ensureRunning(activeRig!)` and set `rigControlAvailable`
  on completion, then `notifyListeners()`. Must not delay app startup —
  don't `await` this inline before the first frame.
- **`setActiveRig(String rigId)`**: re-run `ensureRunning` for the newly
  active rig (switching rigs mid-session is supported).
- **`addQso(QsoEntry qso)`**: after the existing insert + `loadQsos()`
  (i.e. after the method's current final steps, still before `return true`),
  if `rigControlAvailable`, fire-and-forget a poll (§9.3). Must not block
  the `addQso` caller — every plugin awaits `addQso` and expects it to
  return promptly to clear its form.
- New: **`pushRigVfo(double freqMhz, String mode)`** — thin wrapper plugins/
  screens call when the user edits frequency/band/mode in the UI (§9.4).
  No-ops instantly if `!rigControlAvailable`.

## 8. UI changes

### 8.1 Settings → Rig tab (`lib/screens/settings_screen.dart`, `_RigTabState`)

Add/Edit Rig dialog gains, below the existing Name/Power fields:

- A checkbox: **"Enable Hamlib rig control for this rig"**.
- When checked, reveals:
  - A searchable `DropdownMenu`/autocomplete of rig models, populated from
    `RigControlService.listSupportedModels()` (shows a small loading spinner
    while the subprocess runs; if it fails/returns empty, show "Hamlib not
    found — rig model list unavailable" and leave the field as free text/
    disabled, never block saving the rig).
  - Serial device field (text, platform-appropriate hint: `COM5` on
    Windows, `/dev/ttyUSB0` on Linux/macOS) — hidden/optional for models
    that are network rigs.
  - Baud rate field (numeric, optional).
  - Host/port fields, defaulted to `127.0.0.1` / `4532`, collapsed under an
    "Advanced" expander since the vast majority of users run `rigctld`
    locally with the default port.

### 8.2 Status indicator

A small icon (e.g. in `log_screen.dart`'s `AppBar`, near the existing
Statistics/Map buttons) reflecting `AppState.rigControlAvailable`:
connected (green radio icon) / not configured (icon hidden entirely, since
most users won't use this feature) / configured-but-unreachable (grey/amber
icon with a tooltip explaining why, e.g. "rigctld not found on this
system"). Exact placement is a minor UI decision, not load-bearing for this
spec.

## 9. Behavioral spec

### 9.1 `rigctld` discovery & auto-start

Trigger points: app startup (`AppState.initialize`) and whenever the active
rig changes (`setActiveRig`). Implemented entirely by
`RigControlService.ensureRunning` (§6.1). No UI feedback is required when
this silently fails — that's the explicit requirement ("if it doesn't run,
nothing changes"). A failure is only surfaced passively via the status icon. 
(§8.2), never as a popup/snackbar, since this runs unattended at startup.

### 9.2 Model list in rig configuration

Trigger: opening the Add/Edit Rig dialog with rig control enabled.
Implemented by `RigControlService.listSupportedModels()` (§6.2). This does
**not** require `rigctld` to be running — only the executable needs to
exist — so it works even on first-time setup before any daemon has ever
been started.

### 9.3 Poll VFO on every logged QSO

Trigger: the tail of `AppState.addQso()`, after every successful insert,
**regardless of which screen/plugin called it** — this is why doc.md
singles out `addQso` as the one common logging path (§1 of doc.md); this
feature needs no per-plugin wiring for this half of the behavior.

Effect: `lastFreq`/`lastBand`/`lastMode` are overwritten with the rig's
*current* live VFO reading (not the frequency/mode just logged), then
`notifyListeners()`. The next screen the user opens (Standard entry form,
or any plugin that seeds from `AppState.lastFreq/lastBand/lastMode` per
doc.md §3) now reflects where the rig actually is — correcting for drift or
a QSY the operator made while between logging the last contact and now.

**Explicitly not done:** the QSO record that was just inserted is not
edited. By the time it's logged, its frequency/mode are already a settled
historical fact (either the user entered them, or a plugin derived them
from a spot) — polling afterward and overwriting that record would risk
attributing the *next* contact's frequency to the one just logged if the
operator has already started tuning away. Only the "what should the next
entry default to" state is updated.

Failure handling: a poll failure (timeout, socket error, rig powered off)
is swallowed; `lastFreq/lastBand/lastMode` simply keep their previous
values, i.e. behave exactly as they do today without this feature.

### 9.4 Push VFO/mode to rig on in-app change

Trigger: whenever the user changes frequency, band, or mode in any logging
UI. Two integration points, since the app has two different widgets for
this:

1. **`BandFrequencySelector`** (`lib/widgets/common_widgets.dart`) — used by
   `add_qso_screen.dart` and the `pota_hunter`, `pota_activator`, `mst`,
   `cwt`, and `sst` plugins. Add a debounced (~400ms, matching the existing
   QRZ-lookup debounce pattern already used in `add_qso_screen.dart`) call
   to `AppState.pushRigVfo(freq, mode)` inside its `onChanged` handling, so
   it fires from a single place and covers six of the eight
   logging screens automatically.
2. **`contest_plugin.dart`** and **`quick_entry_screen.dart`** manage
   frequency/band/mode with their own local fields rather than
   `BandFrequencySelector`. 
   Leave `quick_entry_screen` as is (no rig control), but make `contest_plugin.dart` use `BandFrequencySelector`.

Direction is strictly app → rig here; this is not a two-way live sync loop.
(The only rig → app direction is the post-log poll in §9.3, which is
naturally debounced by only happening once per logged QSO.)

Failure handling: identical to §9.3 — swallow, no UI feedback, no retry
storm. A `pushVfo` call should not retry on failure; the next edit (or the
next poll) will re-sync naturally.

## 10. Error handling & resilience rules (apply throughout)

- No method in `RigControlService` may throw past its own boundary —
  everything wraps in `try/catch` and resolves to `false`/`null`/no-op.
- No rig I/O may block a QSO save. All calls from `AppState` are
  fire-and-forget (`unawaited(...)` or simply not awaited, with internal
  timeouts short enough that even an awaited call wouldn't be noticeable —
  ≤500ms per socket op, ≤2s for the auto-start wait).
- No new permission prompts, dialogs, or snackbars are shown for routine
  rig-unavailable conditions. The only user-visible surface is the passive
  status icon (§8.2) and the inline "not found" message inside the rig
  config dialog (§8.1) when actively trying to populate the model list.

## 11. Persistence / migration notes

`RigDefinition.fromJson` must default every new field (`hamlibModelId:
json['hamlibModelId']`, etc., all nullable or defaulted) so rigs saved by
the current app version keep loading unchanged — same pattern `power`
already uses. No `SettingsService` schema version bump is needed since this
isn't a versioned migration system, just JSON with optional keys.

## 12. Testing plan

1. **No Hamlib installed**: confirm app behaves identically to today —
   no startup delay, no dialogs, rig dialog's model dropdown gracefully
   shows "unavailable."
2. **Hamlib installed, `rigctld` not running, no serial rig attached**:
   use Hamlib's model `#1` ("Dummy") to test auto-start and the VFO
   protocol end-to-end without real hardware.
3. **`rigctld` already running** (started manually or by another app):
   confirm QSOLog detects it and does not spawn a second instance.
4. **Real rig over serial**, at least one model, to validate `-m`/`-r`/`-s`
   argument correctness and real VFO polling/pushing.
5. **Poll-on-log**: log a QSO from the Standard form and from at least one
   plugin; confirm `lastFreq/lastBand/lastMode` update from the rig's
   actual VFO afterward.
6. **Push-on-change**: edit frequency/mode in `add_qso_screen.dart`; confirm
   the Dummy rig's reported frequency changes accordingly (verifiable via
   `rigctl -m 1 f` in a terminal while QSOLog is running).
7. **Kill `rigctld` mid-session**: confirm the app degrades silently
   (status icon flips, no crash, no dialog) rather than erroring on the
   next poll/push.

## 13. Open questions (recommended default in bold, confirm before coding)

1. **"Found" for model listing — executable present, or daemon running?**
   The requirement says "if rigctld is found, create a list..." This spec
   assumes **"found" = the `rigctld` executable exists on the system and it is able to be executed"**
   
2. **Per-rig opt-in vs. a single global toggle.** This spec adds
   `rigControlEnabled` **per `RigDefinition`** so rigs without a real
   serial/network path aren't shown rig-control UI. An alternative is one
   global "Enable rig control" switch in a new Settings tab. Recommend
   **per-rig**, since `hamlibModelId`/`hamlibDevice` are inherently
   per-rig data anyway.
3. **Hamlib mode name ↔ QSOLog mode string mapping**, especially for
   digital modes the rig can't distinguish (USB could mean FT8, FT4,
   PSK31, RTTY...). Recommend: **on poll (rig→app), only overwrite
   `lastMode` when the rig's reported mode maps unambiguously (CW, USB→SSB,
   LSB→SSB, FM, AM); otherwise leave `lastMode` untouched** so a digital
   operator's last-selected mode isn't clobbered by an ambiguous "USB."
4. **Multi-VFO (A/B) rigs.** Recommend **VFO_CURR only (whatever "current"
   VFO the rig reports) for v1**; split-VFO/dual-watch support is a
   separate future feature, not in scope here.
5. **Exact `rigctld -l` column layout** needs confirming against a real
   Hamlib install during implementation (§6.2) — the whitespace-split
   fallback should make this low-risk either way.
6. **Should `rigControlAvailable` cover "configured but currently
   unreachable" distinctly from "not configured at all"?** Affects §8.2's
   icon states. Recommend a 3-state enum
   (`disabled | unreachable | connected`) rather than a bool, decided at
   implementation time.

## 14. Explicitly out of scope
The following items are explicitly out of scope for now, but the routines that handle hamlib calls should be open enough for a later implementation of more hamlib features.

- Bundling Hamlib binaries with the app.
- Any rig control on Android/iOS.
- PTT/CAT keying for transmission, antenna/amp control, or any Hamlib
  capability beyond frequency + mode.
- Split VFO, memory channels, or multi-rig simultaneous control.
- A live, continuously-polling "S-meter"/waterfall style connection — all
  rig communication here is request/response, triggered by specific app
  events (§9.1–9.4), not a background polling loop.

