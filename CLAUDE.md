# openmotion-test-app — Claude guide

PyQt6 + QML engineering / debug UI. Same Qt stack as `openmotion-bloodflow-app`, but every hardware surface is exposed — FPGA register R/W, firmware update for 3 targets, TEC config, RGB LED, per-fan PWM, etc. Used for bring-up, debugging, and manufacturing test, not clinical use.

Cross-repo context: [../CLAUDE.md](../CLAUDE.md). SDK details: [../openmotion-sdk/CLAUDE.md](../openmotion-sdk/CLAUDE.md).

## Run / build

```powershell
# Dev setup — installs omotion from the wheel published as a GitHub Release
pip install -r requirements.txt

python main.py              # run
python main.py --debug      # verbose logging to console + debug.log
python main.py --no-github  # factory/offline: skip firmware-release queries

python -m PyInstaller -y openwater.spec  # package .exe
```

- Tested on **Python 3.13.5**; README says 3.9+ (actual minimum untested — SDK is 3.12+).
- **omotion is installed from a wheel, not editable.** CI fetches the latest `openmotion-pylib` wheel from `openmotion-sdk` GitHub Releases; falls back to a git source build. To dev against local SDK changes, manually `pip install -e ../openmotion-sdk` over the wheel.
- `requirements.txt` pins PyQt6 6.8.0, PyQt6-Charts 6.8.0, numpy, pandas, PyInstaller 6.15.0, pytest 7.4.0, flake8 7.1.1.

## Layout

| Path | What lives here |
|---|---|
| `main.py` | 119 lines. Entry point + `--debug` / `--no-github` flags. |
| `motion_connector.py` | **3681 lines.** Single `MOTIONConnector` QObject, 136 `@pyqtSlot`/`@pyqtSignal` decorators. |
| `fpga_laser_config.py` | 391 lines. FPGA register model + laser-param loader. Used by `motion_connector.fpgaAddressModel` and `Settings.qml`. |
| `histogram_classifier.py` | 351 lines. Signal-processing for histogram analysis (thresholds appear hardcoded — inspect before relying on outputs). |
| `motion_singleton.py` | Singleton wrapper for the SDK `MOTIONInterface`. |
| `procedures_controller.py` | Procedures pane backend — resolves and spawns WI-00015 procedures, streams their stdout, answers their prompts. |
| `procedures/` | App-local procedures on their way into the SDK (1.16.0): `safety_record.py` (EE/OPT UFM safety-record builder, mirrors console-fw `scripts/safety_ufm_record.py`) and `wi15_commit_safety_record.py` (writes a passed Safety Calibration into the safety FPGAs; Factory image only). |
| `utils/procedure_runner.py` | The `--run-procedure` hook: turns the app exe into a runner for a bundled `omotion.scripts.*` module. |
| `version.py` | Version string; updated from git tag in CI. |
| `rthook_libusb_paths.py` | PyInstaller runtime hook — points the bundle at vendored libusb DLLs at exe launch. |
| `dfu_driver.py` | ~170 lines. Windows DFU-driver preflight (#94): reads `HKLM\...\Enum\USB\VID_0483&PID_DF11` to verify a usable driver (WinUSB/libusbK) is recorded before any DFU entry. Blocks only on a positively-bad state; never-seen and unreadable instances pass, and driverless records pass as stale when the driver store (`DriverDatabase\DeviceIds\USB\VID_0483&PID_DF11`) holds a DF11 INF. |
| `pages/Procedures.qml` | Procedures pane — procedure picker, Start/Stop, status pill, terminal, operator prompt row. |
| `pages/Demo.qml` | **2242 lines.** Live monitoring — PDC tracking chart, per-camera telemetry, console updates. |
| `pages/Sensor.qml` | 1653 lines. Sensor telemetry, camera power, IMU/accel display. |
| `pages/Console.qml` | 1420 lines. Device info, fan control, RGB LED, safety limits. |
| `pages/Settings.qml` | 1992 lines. Firmware updates (console + sensor FW + FPGA), TEC config, laser params, FPGA register R/W. |
| `models/fpga_model.json` | FPGA register map — 4 modules (TA, Seed, Safety EE, Safety OPT), each on its own I2C channel via `mux_idx=1`. Per-register fields: `name`, `friendlyName`, `desc`, `start_address`, `data_size`, `direction` (RW/RD/WR), `unit`, `scale`. |
| `openwater.spec` | PyInstaller spec. |
| `.github/workflows/release-build.yml` | Single CI workflow — builds, packages, releases on tags / push / manual dispatch. |

## Procedures pane (WI-00015)

Procedures are `omotion.scripts.wi15_*` modules run as a **child process**, so
each run is byte-identical to a headless bench run and Stop is a hard kill. The
pane releases the app's console/sensor handles for the child and reacquires them
after, issuing a `stop_trigger` backstop so a killed procedure can't leave the
laser firing.

**The app runs only the procedures in the omotion it was built with.** There is
deliberately no override — no env var, no `PYTHONPATH`, no checkout selection.
A release that could be pointed at another copy would produce calibration
evidence whose provenance it cannot vouch for. To run a different copy, run it
from the SDK directly.

**Override mode** (epic bloodflow-app#482): the "Allow override" checkbox next
to Verbose arms a password-protected override for the *next run only* —
`overrideArmed` adds `--allow-override` to that one launch, nothing else. The
SDK script asks for the password itself, then (laser calibrations) for the
acceptance band and target in the terminal (10–1000 µJ, Enter keeps the
factory value); the pane masks any prompt containing "password" and logs the
answer as `********`. Exit code 3 (the SDK's `EXIT_OVERRIDE`) is the amber
"Override" verdict — never Pass. Safety Calibration has no override. The
checkbox only appears when the bundled SDK has `omotion.calibration.override`
(`overrideSupported`), so a build against an older SDK never passes a flag it
would reject.

| App is | Runs | Needs on the bench |
|---|---|---|
| A release (frozen) | `TestApp_console.exe --run-procedure <module> …` — itself | nothing |
| From source | `python -m <module>` under `sys.executable` | the omotion that interpreter imports must carry `omotion.scripts` |

`--run-procedure` is not a feature, it's a discriminator. A PyInstaller bundle
ships no `python.exe` — `sys.executable` *is* the app — so the child the pane
needs can only be the app itself, told to be a runner instead of the GUI.
`utils/procedure_runner.py` handles it above `main.py`'s imports, because
importing `motion_singleton` would construct a `MOTIONInterface` and grab the
device handles the parent just released for that child.

PyInstaller starts the child isolated, so it ignores `PYTHONPATH` (making the
no-override rule structural, not just policy) *and* `PYTHONUNBUFFERED` /
`PYTHONUTF8` — which is why the runner reconfigures its own streams to UTF-8
line-buffered.

**Seedless C_min (engineering)** runs `omotion.scripts.seedless_cmin` (SDK
`docs/SeedlessCmin.md`): seeded warm-up, seed off, TA pulse lengthened at
the unit's own drive current until the image mean matches the seeded one (or,
if 2150 us falls short, at 2150 us as it is), then three 1 s captures for a
per-camera C_min. The operator picks the side(s) in
the terminal. Report only, nothing is written to the unit. It widens the EE/OPT
safety limits for the run, which 1.8.2 Release and Debug images refuse (their
WI-00015 envelope caps the pulse-width limit at 660 us); it runs on 1.8.1 and
on a Factory image whose pass-through writes skip that range check
(console-fw PR #107). The script checks and refuses before the laser. Its reports go to `cmin_out/`, apart from the WI-00015 evidence.

**Service Mode (full self-test)** runs `omotion.scripts.service_mode` (SDK
`docs/ServiceMode.md`): the one-button service / RMA test. It asks no
questions: Start, wait about two minutes, read the verdict. It checks the
console (supplies, power-good signals, every chip on the I2C buses, firmware
and FPGA versions, temperatures, fans, TEC, FPGA attestation, safety
monitors), each sensor module (chips, IMU, fan), each camera (power, setup,
supply rails, temperature) and one 5 s laser scan (frames from every camera,
laser light seen, trigger counts, laser photodiode). The laser fires; the
sensor modules must be on the phantom. Nothing is written to the unit. The
report (HTML to read and print, plus text, CSV and JSON) goes to
`service_out/`, apart from the WI-00015 evidence; every row has the measured
value, the allowed range and, for a problem, what to do. No override.

`openwater.spec` asserts at build time that `omotion.scripts` carries the
`wi15_*` modules — the SDK it packages against must be new enough (they landed
in openmotion-sdk PR #232, branch `next`). A build against the latest *published*
SDK wheel will fail this until an SDK release includes them; the workflow's
`-dev.N` tag path installs from SDK `next` and does build.

## Working without hardware

- `--no-github` disables the firmware-release dropdowns, leaving `Upload File...` as the only entry (useful when network is locked down or you're on a factory floor without internet). All three flashing paths work from a local file in this mode: application firmware, FPGA `.jed`, and bootloader install from a `motion-*-production.bin` (#83). The production image is validated against the selected target first, by filename; the SDK then verifies the signed application inside it against that product's bootloader key before anything is written.
- For full mock-mode equivalent to bloodflow-app, point this app at a mocked SDK (the SDK exposes `OPENMOTION_DEMO=1` and `cameraFakeData` debug-flag pathways).

## Firmware update, bootloader install, update from release folder

All three go through `omotion.FirmwareUpdater.update()` (pure-Python DFU, no `dfu-util`); the SDK decides what the device is running once it is in DFU. What differs is what each thread in `motion_connector.py` is allowed to ask for:

| Path | Thread | Passes to `update()` |
|---|---|---|
| Firmware update (release or `Upload File...`) | `_DeviceFirmwareFlashThread` | the application only. Never `acknowledge_irreversible`, so it can never touch a bootloader; a unit that needs one changed fails with the SDK's explanation. |
| Install bootloader (lock button) | `_BootloaderInstallThread` | `production_image` + `acknowledge_irreversible=True`. For a unit with no bootloader; refused without writing if one is present. |
| Update from release folder (folder button next to the lock) | `_ReleaseFolderUpdateThread` | the signed application, `updater_image`, `production_image` and `acknowledge_irreversible=True`: one call that serves any starting state. |

**Update from release folder** is the app's counterpart of the SDK's `scripts/update_firmware.py` and makes the same call. The operator picks a folder; `_release_folder_plan` picks the device's images by name (`omotion.firmware_update.find_release_images`: product plus `signed` / `updater` / `production`), verifies them against the product's keys (`describe_images`) and refuses if an ST-LINK is on USB. `releaseFolderUpdateDialog` then shows what was found and asks once. The SDK does:

| Device has | Result |
|---|---|
| Bootloader 1.2.0 or newer | signed application only |
| Bootloader 1.0.0 / 1.1.0 | bootloader updater, then the signed application (irreversible) |
| No bootloader | production image: bootloader + application (irreversible) |

A folder may lack the updater or the production image; the confirmation says which starting state it then cannot serve. The device must not lose power or USB during an update that changes the bootloader.

## Un-bootloadering a device (test loop)

**Applies to bootloader 1.0.0/1.1.0 and Debug builds only.** A Release build of bootloader 1.2.0 applies RDP level 1, WRP and PCROP on its first boot, so a unit installed or upgraded to 1.2.0 is no longer recoverable by the plain erase described here, and its bootloader can only be changed again on the bench.

"Irreversible" in the install warning means **over USB**. Over SWD/JTAG a converted device
is fully recoverable today, so bench units are reusable across bootloader-install tests.

`openmotion-bl` is ST's SBSFU, but it currently ships with `SECBOOT_DISABLE_SECURITY_IPS`
defined (`SBSFU/App/Inc/app_sfu.h`), which compiles out the whole protection block — no RDP,
no WRP, no PCROP, no DAP lock, no MPU isolation. Its SBOM records the same:
`boot:config = dev mode (...) — RDP/WRP/PCROP/MPU isolation not enforced`. The debug port
stays open, so recovery is a plain sector erase + reflash of a bare-metal image at
`0x08000000`. No RDP regression needed.

Flash layout (STM32H743, 2 MB, 128 KB sectors — `openmotion-bl/Core/Inc/memory_map.h`):

| Range | Sectors | Contents |
|---|---|---|
| `0x08000000-0x0801FFFF` | 0 | Bootloader |
| `0x08020000-0x0809FFFF` | 1–4 | App slot 1 (active) |
| `0x080A0000-0x0811FFFF` | 5–8 | App slot 2 (spare) |
| `0x08120000-0x081DFFFF` | 9–14 | Reserved |
| `0x081E0000-0x081FFFFF` | 15 | **User config — holds serial number** |

**Erase sectors 0–14, not `-e all`.** A mass erase also wipes sector 15, taking the device's
serial number with it.

**This is contingent on the dev-mode build.** If `SECBOOT_DISABLE_SECURITY_IPS` is ever
removed for production: RDP Level 1 gets set (recovery then means an RDP regression, which
mass-erases *everything* including the serial), and `SFU_DAP_PROTECT_ENABLE` disconnects the
debugger. Worse, if `SFU_FINAL_SECURE_LOCK_ENABLE` is ever enabled it sets **RDP Level 2 —
permanent, debug disabled forever, no recovery at all.** At that point every bootloader test
consumes a module. Check `app_sfu.h` before assuming a unit is recoverable.

## FPGA register interface

The historical `models/FpgaModel.js` is gone — current model is **`models/fpga_model.json`**.

To add or change a register:
1. Edit `models/fpga_model.json` (add entry under the right module: `TA`, `Seed`, `Safety EE`, `Safety OPT`).
2. If the read/write semantics need code support, add the slot in `motion_connector.py` and bind in `pages/Settings.qml`.

`pages/Sensor.qml` does **not** access FPGA registers directly — that's `Settings.qml`'s job. Sensor.qml is for telemetry, camera power, IMU.

## Gotchas

- **No confirmation UI on dangerous flashing commands.** `beginFpgaFirmwareUpdate` / `beginFpgaFirmwareFromLocal` (motion_connector.py) and sensor FW DFU don't gate behind a confirm dialog. Treat these as "fires immediately."
- **No abort path** for in-progress sensor DFU — progress is tracked in `Settings.qml` but there's no cancel slot wired up.
- **`histogram_classifier.py` thresholds are hardcoded** (351 lines, no visible config). Inspect before trusting outputs for new conditions.
- **Single TODO** in `motion_connector.py` (~line 2985): "replace stub with actual SDK query when available" — flag if you hit it.
- **Windows libusb** must be reachable at runtime; PyInstaller bundles it via `rthook_libusb_paths.py`. If exe enumeration fails, check the hook.
- **DFU driver preflight can refuse a flash before DFU entry** (#94). `startConsoleFirmwareUpdate` and `_start_bootloader_thread` call `dfu_driver.dfu_driver_issue()` and emit the existing error signals with an actionable message if Windows records the DFU device (0483:DF11) bound to an unusable driver (message: Zadig, Device > Create New Device, 0483 DF11; the Open-Motion driver installer can't fix this case, an existing binding outranks its INF), or bound to none while the driver store has no DF11 INF (message: run the Open-Motion driver installer `OpenMotionDriver-x64.msi`, else Zadig) (driverless records alongside a store INF are treated as stale and pass). A machine that has never seen a DFU device passes the preflight — first-flash failures there still surface the old way (SDK-side, after DFU entry).

## Differences vs `openmotion-bloodflow-app`

Both use the same `motion_connector.py` pattern, but expose different surfaces:

| Feature | test-app | bloodflow-app |
|---|---|---|
| FPGA register R/W | ✓ (Settings.qml) | ✗ |
| Firmware updates | Console + Sensor FW + FPGA | Sensor FW only |
| TEC config | User-editable | Limited |
| RGB LED control | ✓ | ✗ |
| Live PDC chart | ✓ (Demo.qml) | ✗ |
| Per-camera power toggle | ✓ (cam_mask) | All-or-nothing |
| Per-fan PWM | ✓ | Basic on/off |
| SDK install | wheel from GitHub Release | editable from `../openmotion-sdk` |

## Branching and releases

- Default branch: `next` (current HEAD).
- Releases triggered by semver tags (e.g. `1.3.2`, `1.3.2-rc.1`); `*-rc.*` tags are marked pre-release on GitHub.
- `version.py._FALLBACK_VERSION` is the offline fallback if `git describe` fails; CI updates it from the tag before build.

## "Start here" by task

| Task | First files |
|---|---|
| Add a sensor or console diagnostic | Pick the right page (`Demo.qml` / `Sensor.qml` / `Console.qml`) → add a slot in `motion_connector.py` → call the relevant SDK method. |
| Add or change an FPGA register | `models/fpga_model.json` → slot in `motion_connector.py` → bind in `pages/Settings.qml`. |
| Tune a histogram classifier threshold | `histogram_classifier.py` — currently hardcoded; consider moving to config. |
| Add a CLI flag | `main.py` — argparse in `main()`. Anything that must run before Qt and before the SDK singleton (as `--run-procedure` does) goes above the imports instead. |
| Add a procedure to the pane | Append a `_sdk_module_procedure(...)` entry in `procedures_controller._build_procedures`. Nothing else — the pane is procedure-agnostic. An app-local module under `procedures/` uses `_app_module_procedure(...)`; `requires_pass=` gates it on another procedure having passed in this session (Start stays disabled with a note). |
| Trigger firmware update | `motion_connector.py` `beginFpgaFirmwareUpdate` / sensor DFU path. **No confirmation UI** — wrap in a dialog if you're worried about misclicks. Bootloader install and the release-folder update are the exceptions: `installBootloader` (release tag) and `installBootloaderFromLocal` (browsed `motion-*-production.bin`) gate behind `bootloaderWarningDialog`, `updateFromReleaseFolder` behind `releaseFolderUpdateDialog`. |
