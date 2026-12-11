"""Procedures pane backend — runs operator procedures as subprocesses.

Design: a procedure is an external command (today: the SDK's WI-00015
calibration scripts) executed as a child process with its stdout piped into
the pane's terminal and its interactive prompts answered through a free-text
input that writes to the child's stdin. Running out of process keeps each
procedure byte-identical to what a headless bench run executes, and gives
Stop a hard boundary.

Adding a procedure means appending one registry entry in ``_build_procedures``
(name, program, args, working directory) — the pane itself is
procedure-agnostic: any script that prompts via ``input()`` and exits 0 on
pass / nonzero otherwise works unchanged.

Where the child comes from: **the app runs only the procedures in the omotion
it was built with, and cannot be pointed at another copy.** A released build
re-executes itself (``--run-procedure``, see ``utils/procedure_runner.py``)
and imports from its own bundle; a source run launches ``python -m <module>``
under the app's own interpreter. Nothing on the bench — no env var, no
PYTHONPATH, no stray checkout — can substitute different procedure code into
a release, so the app version pins the procedure version for the evidence a
run produces. To run a different copy, run it from the SDK directly.

Device handling: the child needs exclusive access to the console COM port and
the sensors' USB interfaces, so Start releases the app's device handles
(monitor stopped + explicit disconnects) and completion reacquires them. As a
safety backstop, after any stop/kill the console is reconnected and issued a
``stop_trigger`` — a killed child cannot run its own cleanup, and the laser
must never be left firing.

Prompt detection: ``input()`` prompts arrive on stdout without a trailing
newline. An unterminated tail that ends with ": " is flushed and shown
immediately; any other tail is flushed after a short quiet interval. Both arm
the operator input field. When the prompt ends with a small option group -
``(left/right)``, ``(yes/no)``, ``[y/N]``, ``(single-left/single-right/dual)``
- the pane additionally renders one answer button per option; clicking sends
that option to the child's stdin verbatim.

Override mode: the operator can arm a password-protected override for the
next run (the SDK's ``omotion.calibration.override``). Arming adds
``--allow-override`` to that one launch; the child asks for the password
itself - which the pane masks and never logs - and then, for the laser
calibrations, for the acceptance band and target in the terminal. A run that
writes under override exits with the SDK's ``EXIT_OVERRIDE`` and is shown as
an amber "Override" verdict, never as a pass. Arming never carries over to
the next run.

Audit logging: every line the pane terminal records - child output, operator
answers (button presses and typed sends both funnel through
``answerPrompt``), pane status messages, and the final PASS/FAIL verdict -
is also mirrored to the application log via this module's logger, regardless
of the Verbose display filter. Pane opening and procedure selection are
logged too, so the app's session logfile carries a complete audit trail of
procedure activity.
"""

from __future__ import annotations

import getpass
import importlib.util
import logging
import os
import re
import sys
import threading
import time

from PyQt6.QtCore import (
    QObject,
    QProcess,
    QProcessEnvironment,
    QTimer,
    pyqtProperty,
    pyqtSignal,
    pyqtSlot,
)

from omotion.connection_state import ConnectionState

try:
    from omotion.calibration.script_support import (
        DETAIL_PREFIX as _DETAIL_PREFIX,
    )
except Exception:
    # SDK predating the detail-line convention: keep the same literal.
    _DETAIL_PREFIX = "# "

from motion_singleton import motion_interface
from utils.procedure_runner import RUN_PROCEDURE_FLAG

logger = logging.getLogger(__name__)

STATUS_IDLE = "idle"
STATUS_RUNNING = "running"
STATUS_PASS = "pass"
STATUS_FAIL = "fail"
# The procedure wrote a calibration under operator override (the SDK's
# omotion.calibration.override): neither a pass nor a fail, shown amber.
STATUS_OVERRIDE = "override"

# Exit code of a procedure that ended OVERRIDDEN. Mirrors the SDK constant;
# the literal fallback keeps the verdict mapping stable against an SDK that
# predates override mode (which then never exits with it).
try:
    from omotion.calibration.override import EXIT_OVERRIDE as _EXIT_OVERRIDE
except Exception:
    _EXIT_OVERRIDE = 3

# The module whose presence means the bundled SDK understands
# --allow-override.
_OVERRIDE_MODULE = "omotion.calibration.override"

# Procedure names other code refers to (registry gating).
SAFETY_CALIBRATION = "Safety Calibration"
COMMIT_SAFETY_RECORD = "Commit Safety Calibration to Unit"
SEEDLESS_CMIN = "Seedless C_min (engineering)"
SERVICE_MODE = "Service Mode (full self-test)"

MAX_LOG_LINES = 5000

# How long an unterminated stdout tail may sit before it is treated as an
# interactive prompt and shown. Ordinary output is line-buffered
# (PYTHONUNBUFFERED), so only prompts linger without a newline.
PROMPT_QUIET_MS = 400

# Non-verbose ("factory") mode hides engineer-facing narration: lines the
# SDK's WI-00015 scripts prefix with "# " (hardware call detail, echoed
# evidence events, forwarded library logging - see
# omotion.calibration.script_support.DETAIL_PREFIX; the pane's own chrome
# uses the same convention via _detail), plus log-record-shaped noise that
# leaks onto the child's stderr. Every other child line is operator output
# and must stay visible - a hidden instruction once left an operator waiting
# on a power-cycle prompt that never appeared. The full log is always
# retained - the filter is display-only and applies retroactively when
# toggled.
_LOG_RECORD_LINE = re.compile(
    r"^\d{4}-\d{2}-\d{2} [\d:,.]+ - \S+ - (DEBUG|INFO|WARNING|ERROR|CRITICAL)"
    r"|^(DEBUG|INFO|WARNING|ERROR|CRITICAL)[ :]"
)


def _display_line(line: str, verbose: bool) -> str | None:
    """What (if anything) to show for a raw log line."""
    if verbose:
        return line
    s = line.strip()
    if not s or s.startswith(_DETAIL_PREFIX) or _LOG_RECORD_LINE.match(s):
        return None
    return line


# A prompt whose trailing group is a short slash-separated list - e.g.
# "(left/right): ", "[y/N]: ", "(single-left/single-right/dual): " - gets
# one answer button per option in addition to the free-text field.
_OPTION_GROUP = re.compile(r"[(\[]([^()\[\]]+)[)\]]\s*:?\s*$")


def _prompt_options(prompt: str) -> list[str]:
    match = _OPTION_GROUP.search(prompt.strip())
    if match is None:
        return []
    options = [part.strip() for part in match.group(1).split("/")]
    if not 2 <= len(options) <= 4:
        return []
    if any(not option or len(option) > 20 or " " in option
           for option in options):
        return []
    return options


def _app_dir() -> str:
    """The folder the app runs from: the release folder in a frozen build
    (one-dir COLLECT - both exes and their support files live there), the
    checkout in a source run."""
    if getattr(sys, "frozen", False):
        return os.path.dirname(os.path.abspath(sys.executable))
    return os.path.dirname(os.path.abspath(__file__))


# Where procedure evidence lands on this bench: in the app's own folder, so
# an install carries its evidence with it. Assumes the install sits somewhere
# user-writable (factory practice is an unzipped folder); a create failure
# surfaces in the pane when a run starts. Each run prints its exact evidence
# paths.
_PROCEDURE_OUTPUT_ROOT = _app_dir()


# Name suffix of the console-subsystem exe built alongside the windowed one
# (openwater.spec: APP_NAME vs APP_NAME + this).
_CONSOLE_SUFFIX = "_console"


def _bundled_procedure_runner() -> str | None:
    """This frozen build re-executed as a procedure runner, or None.

    A PyInstaller bundle ships no ``python.exe`` - ``sys.executable`` is the
    app - so the child the pane needs can only be the app itself, told to be
    a runner rather than the GUI. That is all ``--run-procedure`` is: the
    signal that distinguishes the two (see ``utils/procedure_runner.py``).
    The procedure code, the omotion it drives and the Python running both
    then come from the release, with nothing installed on the bench.
    """
    if not getattr(sys, "frozen", False):
        return None
    stem, ext = os.path.splitext(sys.executable)
    # The build ships a windowed exe and a console-subsystem twin. Prefer the
    # twin: its stdio is a plain console stream, which is what the pane's
    # pipes expect, whereas the windowed exe starts with its streams detached.
    twin = f"{stem}{_CONSOLE_SUFFIX}{ext}"
    if not stem.endswith(_CONSOLE_SUFFIX) and os.path.isfile(twin):
        return twin
    return sys.executable


def _has_module(module: str) -> bool:
    """Can the child import ``module``? Answered from this process.

    Sound for both launch shapes, because both give the child exactly this
    process's imports: a release re-executes its own bundle, and a source run
    spawns this same interpreter, which inherits this ``sys.path`` through the
    environment. So no probe subprocess is needed - and none is possible in a
    release, where there is no other interpreter to probe.
    """
    try:
        return importlib.util.find_spec(module) is not None
    except Exception:
        return False


def _omotion_location() -> str:
    try:
        import omotion
        return os.path.dirname(os.path.abspath(omotion.__file__))
    except Exception:
        return "unavailable"


def _sdk_module_procedure(name: str, module: str,
                          args: list[str] | None = None,
                          *, override: bool = False) -> dict:
    """Registry entry for an SDK procedure module.

    The procedures ship inside the ``omotion`` package (``omotion.scripts``,
    see docs/WI15Procedures.md in the SDK), and the app runs **only** the copy
    it was built with:

    * **Released build** - re-executes itself as a runner, importing from its
      own bundle. Nothing on the bench can redirect it.
    * **From source** - ``python -m <module>`` under the app's own
      interpreter, against the omotion that interpreter imports.

    There is deliberately no override. A release that could be pointed at some
    other checkout's procedures would produce calibration evidence whose
    provenance the app cannot vouch for; to run a different copy, run it from
    the SDK directly.
    """
    runner = _bundled_procedure_runner()
    if runner is not None:
        program, argv = runner, [RUN_PROCEDURE_FLAG, module]
        source = "bundled with this build of the app"
        remedy = "install a release built against an SDK that ships it"
    else:
        program, argv = sys.executable, ["-u", "-m", module]
        source = _omotion_location()
        remedy = (f"install an openmotion-sdk that ships {module} into "
                  f"{program}")
    return {
        "name": name,
        "program": program,
        "args": [*argv, *(args or [])],
        "cwd": _PROCEDURE_OUTPUT_ROOT,
        "source": source,
        "missing": (None if _has_module(module)
                    else f"{module} is not available - {remedy}"),
        # Whether the procedure honours operator override mode
        # (--allow-override): the laser and measurement calibrations do,
        # Safety Calibration never does.
        "override": override,
    }


def _app_module_procedure(name: str, module: str,
                          args: list[str] | None = None,
                          *, requires_pass: str | None = None) -> dict:
    """Registry entry for a procedure module that ships with this app.

    Launched exactly like an SDK procedure (``_sdk_module_procedure``): from
    the release's own bundle, or ``python -m`` from the checkout, which is
    the child's working directory and so on its import path. Used for
    procedures on their way into the SDK (``procedures/``).

    ``requires_pass`` names a procedure that must have passed in this app
    session before this one can start.
    """
    entry = _sdk_module_procedure(name, module, args)
    if not getattr(sys, "frozen", False):
        entry["source"] = _app_dir()
        if entry["missing"]:
            entry["missing"] = (f"{module} is not available - run the app "
                                f"from its checkout ({_app_dir()})")
    entry["requires_pass"] = requires_pass
    return entry


def _operator_prefill_args() -> list[str]:
    """Prefill the operator (logged-in username) so that prompt is skipped.

    The fixture ID is deliberately NOT prefilled (#119): collecting the test
    fixture is mandatory for every run, and the earlier Wi-Fi-MAC prefill
    recorded machine identity where the evidence needs what the operator
    attests. An undeterminable username is omitted, so the script prompts
    for it instead of recording a wrong value.
    """
    try:
        user = getpass.getuser().strip()
        if user:
            return ["--operator", user]
    except Exception:
        pass
    return []


def _build_procedures() -> list[dict]:
    """The procedure registry. Append entries here to add procedures."""
    common = [
        *_operator_prefill_args(),
        "--output-dir", os.path.join(_PROCEDURE_OUTPUT_ROOT, "wi15_out"),
    ]
    return [
        _sdk_module_procedure(
            "Single-Sensor Laser Calibration",
            "omotion.scripts.wi15_single_sensor_laser_calibration",
            common,
            override=True,
        ),
        _sdk_module_procedure(
            "Dual-Sensor Laser Calibration",
            "omotion.scripts.wi15_dual_sensor_laser_calibration",
            common,
            override=True,
        ),
        # Safety Calibration writes the laser-safety interlock limits; its
        # gates are evidence checks, not an acceptance band. No override
        # (bloodflow-app#482, open decision 1).
        _sdk_module_procedure(
            SAFETY_CALIBRATION,
            "omotion.scripts.wi15_safety_calibration",
            common,
        ),
        _sdk_module_procedure(
            "Measurement Calibration (one sensor)",
            "omotion.scripts.wi15_measurement_calibration",
            common,
            override=True,
        ),
        # Writes the passed Safety Calibration into the EE/OPT safety FPGA
        # UFM records, so it survives the Release image (which drops the
        # configuration's safety keys). Factory image only; app-local until
        # the SDK carries it.
        _app_module_procedure(
            COMMIT_SAFETY_RECORD,
            "procedures.wi15_commit_safety_record",
            common,
            requires_pass=SAFETY_CALIBRATION,
        ),
        # Engineering measurement, not WI-00015: speckle contrast of the
        # unseeded TA (C_min) at the nominal image mean, on the static
        # phantom. Reports only - never writes C_min to the unit. Temporarily
        # widens the EE/OPT safety limits beyond the WI-00015 envelope that
        # console 1.8.2 enforces on pass-through writes, so the script refuses
        # 1.8.2 before the laser fires. Every other version is allowed (1.8.1
        # works, 1.8.3 is expected to), as is the patched 1.8.2 Factory build
        # (console-fw #107). No override: it has no acceptance band to override.
        _sdk_module_procedure(
            SEEDLESS_CMIN,
            "omotion.scripts.seedless_cmin",
            [
                *_operator_prefill_args(),
                "--output-dir", os.path.join(_PROCEDURE_OUTPUT_ROOT, "cmin_out"),
            ],
        ),
        # Service / RMA self-test, not WI-00015: every electrical and
        # functional check the unit can make of itself (supplies, chips on
        # the I2C buses, firmware versions, fans, TEC, cameras, one short
        # laser scan), written up as a pass/fail report with measured values
        # and limits. Asks no questions and writes nothing to the unit, so
        # Start is the only button. Reports go to service_out/, apart from
        # the WI-00015 evidence. No override: there is nothing to override.
        _sdk_module_procedure(
            SERVICE_MODE,
            "omotion.scripts.service_mode",
            [
                *_operator_prefill_args(),
                "--output-dir",
                os.path.join(_PROCEDURE_OUTPUT_ROOT, "service_out"),
            ],
        ),
    ]


def _override_args(entry: dict, *, armed: bool) -> list[str]:
    """The override flag for one launch.

    Nothing unless the operator armed override for this run AND the selected
    procedure honours it. The command line otherwise stays byte-identical to
    a normal run, so an SDK predating override mode is never handed a flag it
    would reject. The acceptance band and target are deliberately not passed:
    the script asks the operator for them in the terminal after the password.
    """
    if not armed or not entry.get("override"):
        return []
    return ["--allow-override"]


def _is_password_prompt(prompt: str) -> bool:
    """A child prompt asking for a secret: the pane masks the typed answer
    and keeps it out of the audit log."""
    return "password" in prompt.lower()


class ProceduresController(QObject):
    logLine = pyqtSignal(str, arguments=["line"])
    statusChanged = pyqtSignal()
    promptChanged = pyqtSignal()
    logCleared = pyqtSignal()
    verboseChanged = pyqtSignal()
    overrideChanged = pyqtSignal()
    gateChanged = pyqtSignal()
    # Internal: device release finished on the worker thread; queued back to
    # the main thread, which owns QProcess creation.
    _releaseFinished = pyqtSignal(int)

    def __init__(self, parent: QObject | None = None) -> None:
        super().__init__(parent)
        self._status = STATUS_IDLE
        self._prompt = ""          # "" or "text"
        self._prompt_options: list[str] = []
        self._lines: list[str] = []
        self._linebuf = ""
        self._process: QProcess | None = None
        self._stop_requested = False
        self._current_index = 0
        # Verbose is a session-only display filter and starts OFF on every
        # launch (#121): the plain operator view is the default, and an
        # engineer's leftover verbose state must not carry into the next
        # operator session. The full log is always retained and audit-logged
        # regardless, so nothing is lost by starting hidden.
        self._verbose = False
        # Override mode is armed per run and never persisted.
        self._override_armed = False
        # Procedures that passed in this app session (requires_pass gating).
        # Session-only on purpose: a gated procedure follows the run it
        # depends on, on the bench that ran it.
        self._passed: set[str] = set()
        self._releaseFinished.connect(self._spawn_procedure)
        self._prompt_timer = QTimer(self)
        self._prompt_timer.setSingleShot(True)
        self._prompt_timer.setInterval(PROMPT_QUIET_MS)
        self._prompt_timer.timeout.connect(self._flush_prompt_tail)
        self._procedures = _build_procedures()

    # ------------------------------------------------------------------ QML
    @pyqtProperty("QVariantList", constant=True)
    def procedureNames(self):
        return [p["name"] for p in self._procedures]

    @pyqtProperty(str, notify=statusChanged)
    def status(self) -> str:
        return self._status

    @pyqtProperty(bool, notify=statusChanged)
    def running(self) -> bool:
        return self._status == STATUS_RUNNING

    @pyqtProperty(str, notify=promptChanged)
    def promptType(self) -> str:
        return self._prompt

    @pyqtProperty("QVariantList", notify=promptChanged)
    def promptOptions(self):
        return list(self._prompt_options)

    @pyqtProperty(str, constant=False)
    def fullLog(self) -> str:
        return "\n".join(self._lines)

    @pyqtProperty(str, constant=False)
    def visibleLog(self) -> str:
        """The log as it should appear under the current verbosity."""
        out = []
        for l in self._lines:
            d = _display_line(l, self._verbose)
            if d is not None:
                out.append(d)
        return "\n".join(out)

    def _get_verbose(self) -> bool:
        return self._verbose

    def _set_verbose(self, value: bool) -> None:
        if value != self._verbose:
            self._verbose = bool(value)
            self.verboseChanged.emit()

    verbose = pyqtProperty(bool, fget=_get_verbose, fset=_set_verbose,
                           notify=verboseChanged)

    # ------------------------------------------------------------ gating
    def _blocked_reason(self, index: int) -> str:
        if not 0 <= index < len(self._procedures):
            return ""
        required = self._procedures[index].get("requires_pass")
        if required and required not in self._passed:
            return f"Run {required} to PASS first."
        return ""

    @pyqtProperty(bool, notify=gateChanged)
    def currentProcedureReady(self) -> bool:
        """Whether Start may launch the selected procedure."""
        return not self._blocked_reason(self._current_index)

    @pyqtProperty(str, notify=gateChanged)
    def currentProcedureNote(self) -> str:
        """Why the selected procedure cannot start yet, or ""."""
        return self._blocked_reason(self._current_index)

    # -------------------------------------------------------- override mode
    @pyqtProperty(bool, constant=True)
    def overrideSupported(self) -> bool:
        """Whether the bundled SDK understands override mode at all."""
        return _has_module(_OVERRIDE_MODULE)

    @pyqtProperty(bool, notify=overrideChanged)
    def currentProcedureSupportsOverride(self) -> bool:
        if 0 <= self._current_index < len(self._procedures):
            return bool(self._procedures[self._current_index].get("override"))
        return False

    def _get_override_armed(self) -> bool:
        return self._override_armed

    def _set_override_armed(self, value: bool) -> None:
        value = bool(value)
        if value != self._override_armed:
            self._override_armed = value
            logger.info("override %s for the next run",
                        "armed" if value else "disarmed")
            self.overrideChanged.emit()

    overrideArmed = pyqtProperty(bool, fget=_get_override_armed,
                                 fset=_set_override_armed,
                                 notify=overrideChanged)

    def _override_launch_args(self, proc: dict) -> list[str]:
        return _override_args(proc, armed=self._override_armed)

    # ---------------------------------------------------------------- slots
    @pyqtSlot()
    def paneOpened(self) -> None:
        """QML calls this when the Procedures page is instantiated."""
        logger.info("Procedures pane opened")

    @pyqtSlot(int)
    def selectProcedure(self, index: int) -> None:
        """Changing procedure resets the status indicator (and prompt)."""
        if self._status == STATUS_RUNNING:
            return  # UI disables the combo while running; belt and braces
        if 0 <= index < len(self._procedures):
            logger.info(
                "procedure selected: %s", self._procedures[index]["name"]
            )
        self._current_index = index
        self._set_status(STATUS_IDLE)
        self._set_prompt("")
        self.overrideChanged.emit()   # currentProcedureSupportsOverride
        self.gateChanged.emit()       # currentProcedureReady / Note

    @pyqtSlot(int)
    def startProcedure(self, index: int) -> None:
        if self._process is not None:
            self._log("! a procedure is already running")
            return
        if not 0 <= index < len(self._procedures):
            return
        proc = self._procedures[index]
        self._current_index = index
        if proc.get("missing"):
            self._log(f"! cannot start: {proc['missing']}")
            self._set_status(STATUS_FAIL)
            return
        blocked = self._blocked_reason(index)
        if blocked:
            self._log(f"! cannot start: {blocked}")
            return
        self._lines.clear()
        self._linebuf = ""
        self.logCleared.emit()
        self._stop_requested = False
        self._log(f"=== {proc['name']} ===")
        if self._override_armed:
            if proc.get("override"):
                self._log(
                    "Override mode is ARMED for this run: the procedure asks "
                    "for the override password first, then for the "
                    "acceptance values, and asks again before writing "
                    "anything outside the factory limits.")
            else:
                self._log("! override mode is not available for this "
                          "procedure - running it normally")
        self._log("Preparing to start ...")
        self._set_status(STATUS_RUNNING)

        # Device release must NOT run on the Qt main thread: the SDK's USB
        # teardown happens on the ConnectionMonitor's thread via submitted
        # UserStop events, and doing it synchronously here crashed the app
        # (0xc0000005 in libusb teardown, 2026-08-06). Order matters too:
        # disconnect the handles while the monitor is still alive to process
        # the events, wait for each DISCONNECTED transition, and only then
        # stop the monitor. QProcess creation returns to the main thread via
        # _releaseFinished.
        threading.Thread(target=self._release_devices_worker,
                         args=(index,), daemon=True,
                         name="procedures-release").start()

    def _release_devices_worker(self, index: int) -> None:
        self._detail("releasing device handles to the procedure ...")
        try:
            for name, handle in (("left", motion_interface.left),
                                 ("right", motion_interface.right),
                                 ("console", motion_interface.console)):
                try:
                    if handle.is_connected():
                        handle.request_disconnect()
                        if handle.wait_for(ConnectionState.DISCONNECTED,
                                           timeout=10.0):
                            self._detail(f"{name} released")
                        else:
                            self._log(f"! {name} did not confirm disconnect "
                                      f"within 10 s - continuing")
                except Exception as e:
                    self._log(f"! {name} release problem: {e}")
            motion_interface.stop()
            time.sleep(1.0)  # let USB re-enumeration settle for the child
        except Exception as e:
            self._log(f"! device release problem: {e}")
        self._releaseFinished.emit(index)

    def _spawn_procedure(self, index: int) -> None:
        proc = self._procedures[index]
        if self._stop_requested:
            self._log("start aborted before launch")
            self._set_status(STATUS_IDLE)
            self._reacquire_devices()
            return
        self._process = QProcess(self)
        self._process.setProcessChannelMode(
            QProcess.ProcessChannelMode.MergedChannels)
        env = QProcessEnvironment.systemEnvironment()
        env.insert("PYTHONUNBUFFERED", "1")
        # The child's pipes must be UTF-8; the Windows default (cp1252) can
        # crash a child print that carries non-ASCII output.
        env.insert("PYTHONUTF8", "1")
        # The working directory is only the evidence root - the procedure
        # modules ship inside omotion itself, so cwd never selects which
        # procedure code runs.
        if proc.get("cwd"):
            try:
                os.makedirs(proc["cwd"], exist_ok=True)
            except OSError as e:
                self._log(f"! cannot create {proc['cwd']}: {e}")
            self._process.setWorkingDirectory(proc["cwd"])
        # Nothing is added to the child's import path: it imports what this
        # process imports, by construction. A frozen child could not be
        # steered anyway - PyInstaller starts it isolated, so it ignores
        # PYTHONPATH (and PYTHONUNBUFFERED/PYTHONUTF8 above, which is why the
        # runner reconfigures its own streams).
        self._process.setProcessEnvironment(env)
        self._process.readyReadStandardOutput.connect(self._on_stdout)
        self._process.finished.connect(self._on_finished)
        self._process.errorOccurred.connect(self._on_error)

        args = [*proc["args"], *self._override_launch_args(proc)]
        self._detail(f"launching: {proc['program']} {' '.join(args)}")
        # Provenance belongs in the audit log, not on the operator terminal.
        logger.info("procedure source: %s",
                    proc.get("source") or "interpreter's installed package")
        self._set_status(STATUS_RUNNING)
        self._process.start(proc["program"], args)

    @pyqtSlot()
    def stopProcedure(self) -> None:
        if self._process is None:
            # May be pressed during the release phase, before the child
            # exists - flag it so _spawn_procedure aborts instead of launching.
            if self._status == STATUS_RUNNING:
                self._stop_requested = True
                self._log("! stop requested - aborting before launch")
            return
        self._stop_requested = True
        self._log("! stop requested - terminating procedure")
        self._process.kill()  # hard kill; safety stop_trigger runs on reacquire

    @pyqtSlot(str)
    def answerPrompt(self, text: str) -> None:
        if self._process is None:
            return
        # A password answer never reaches the terminal or the audit log.
        self._log("[operator] ********" if self._prompt == "password"
                  else f"[operator] {text}")
        self._process.write((text + "\n").encode("utf-8"))
        self._set_prompt("")

    # ------------------------------------------------------------- internals
    def _on_stdout(self) -> None:
        if self._process is None:
            return
        data = bytes(self._process.readAllStandardOutput()).decode(
            "utf-8", errors="replace")
        self._linebuf += data
        while "\n" in self._linebuf:
            line, self._linebuf = self._linebuf.split("\n", 1)
            self._emit_line(line.rstrip("\r"))
        # input() prompts arrive without a trailing newline. A tail ending
        # with ": " is certainly a prompt - flush it at once. Anything else
        # unterminated is flushed after a quiet interval, so unusual prompt
        # shapes still surface instead of leaving the pane looking hung.
        self._prompt_timer.stop()
        if not self._linebuf:
            return
        if self._linebuf.endswith(": "):
            self._flush_prompt_tail()
        else:
            self._prompt_timer.start()

    def _flush_prompt_tail(self) -> None:
        if not self._linebuf or self._process is None:
            return
        prompt = self._linebuf
        self._emit_line(prompt, force_show=True)
        self._linebuf = ""
        self._set_prompt("password" if _is_password_prompt(prompt) else "text",
                         options=_prompt_options(prompt))

    def _emit_line(self, line: str, force_show: bool = False) -> None:
        self._lines.append(line)
        if len(self._lines) > MAX_LOG_LINES:
            del self._lines[: len(self._lines) - MAX_LOG_LINES]
        # Mirror every terminal line into the application log (audit trail:
        # child output, operator answers, status, final verdict). The
        # Verbose checkbox gates only the on-screen stream, never the log.
        logger.info("%s", line)
        shown = line if force_show else _display_line(line, self._verbose)
        if shown is not None:
            self.logLine.emit(shown)

    def _log(self, line: str) -> None:
        self._emit_line(line)

    def _detail(self, line: str) -> None:
        """Pane chrome only verbose watchers need; audit-logged regardless."""
        self._emit_line(_DETAIL_PREFIX + line)

    def _on_error(self, err) -> None:
        self._log(f"! process error: {err}")

    def _on_finished(self, exit_code: int, exit_status) -> None:
        self._prompt_timer.stop()
        if self._linebuf:
            self._emit_line(self._linebuf)
            self._linebuf = ""
        self._process = None
        self._set_prompt("")
        if self._stop_requested:
            self._log("procedure stopped by operator")
            self._set_status(STATUS_IDLE)
        elif exit_code == 0:
            if 0 <= self._current_index < len(self._procedures):
                self._passed.add(self._procedures[self._current_index]["name"])
                self.gateChanged.emit()
            self._log("Final result: PASS")
            self._set_status(STATUS_PASS)
        elif exit_code == _EXIT_OVERRIDE:
            self._detail(f"procedure exit code {exit_code}")
            self._log("Final result: OVERRIDE")
            self._set_status(STATUS_OVERRIDE)
        else:
            self._detail(f"procedure exit code {exit_code}")
            self._log("Final result: FAIL")
            self._set_status(STATUS_FAIL)
        # Override is a per-run decision: it never carries over to the next
        # Start, whatever this run's verdict was.
        if self._override_armed:
            self._detail("override disarmed - arm it again for another run")
        self._set_override_armed(False)
        self._reacquire_devices()

    def _reacquire_devices(self) -> None:
        """Take the devices back and make the laser safe.

        The child normally stops the trigger itself (finally blocks), but a
        killed process cannot - so once the console reconnects, issue a
        stop_trigger unconditionally.
        """
        self._detail("reacquiring device handles ...")
        try:
            motion_interface.start(wait=False)
        except Exception as e:
            self._log(f"! device reacquire problem: {e}")
            return

        attempts = {"n": 0}

        def _try_safe():
            attempts["n"] += 1
            try:
                if motion_interface.console.is_connected():
                    try:
                        motion_interface.console.stop_trigger()
                        self._detail("console reconnected; "
                                     "trigger stop confirmed")
                    except Exception as e:
                        self._log(f"! stop_trigger after reacquire failed: {e}")
                    return
            except Exception:
                pass
            if attempts["n"] < 30:
                QTimer.singleShot(1000, _try_safe)
            else:
                self._log("! console did not reconnect within 30 s - "
                          "check connections")

        QTimer.singleShot(1000, _try_safe)

    def _set_status(self, status: str) -> None:
        if status != self._status:
            self._status = status
            self.statusChanged.emit()

    def _set_prompt(self, prompt: str, options: list[str] | None = None) -> None:
        options = options or []
        if prompt != self._prompt or options != self._prompt_options:
            self._prompt = prompt
            self._prompt_options = options
            self.promptChanged.emit()
