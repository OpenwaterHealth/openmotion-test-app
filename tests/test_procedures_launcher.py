"""Unit tests for the Procedures pane's launch resolution.

Run from the repo root with:  python -m pytest tests/test_procedures_launcher.py
(`python -m pytest` puts the repo root on sys.path so the controller imports.)

Covers only the pure resolution pieces - where the child procedure comes
from. The app runs only the procedures in the omotion it was built with: a
release re-executes its own bundle, a source run spawns its own interpreter,
and nothing on the bench can substitute a different copy. No Qt objects are
constructed.
"""

import logging
import os
import sys
from types import SimpleNamespace

import procedures_controller as pc
from utils import procedure_runner


MODULE = "omotion.scripts.wi15_safety_calibration"


def _sdk_checkout(tmp_path):
    """A checkout carrying the procedure - the thing that must NOT be used."""
    root = tmp_path / "sdk"
    (root / "omotion" / "scripts").mkdir(parents=True)
    (root / "omotion" / "scripts" / "wi15_safety_calibration.py").write_text(
        "", encoding="ascii")
    return root


def test_source_run_uses_the_apps_own_interpreter(monkeypatch):
    monkeypatch.delattr(pc.sys, "frozen", raising=False)
    monkeypatch.setattr(pc, "_has_module", lambda module: True)

    entry = pc._sdk_module_procedure("name", MODULE)

    assert entry["program"] == sys.executable
    assert entry["args"][:3] == ["-u", "-m", MODULE]
    assert entry["missing"] is None
    assert entry["cwd"] == pc._PROCEDURE_OUTPUT_ROOT


def test_unavailable_procedure_names_the_module_and_a_remedy(monkeypatch):
    monkeypatch.delattr(pc.sys, "frozen", raising=False)
    monkeypatch.setattr(pc, "_has_module", lambda module: False)

    entry = pc._sdk_module_procedure("name", MODULE)

    assert MODULE in entry["missing"]
    assert "install" in entry["missing"]


def _frozen_build(tmp_path, monkeypatch, *, console_twin=False):
    """A released layout: the windowed exe, optionally with its console twin."""
    exe = tmp_path / "TestApp.exe"
    exe.write_text("", encoding="ascii")
    if console_twin:
        (tmp_path / "TestApp_console.exe").write_text("", encoding="ascii")
    monkeypatch.setattr(pc.sys, "frozen", True, raising=False)
    monkeypatch.setattr(pc.sys, "executable", str(exe))
    return exe


def test_release_runs_the_procedure_out_of_its_own_bundle(tmp_path, monkeypatch):
    """No Python and no SDK on the bench: the app is its own runner."""
    exe = _frozen_build(tmp_path, monkeypatch)
    monkeypatch.setattr(pc, "_has_module", lambda module: True)

    entry = pc._sdk_module_procedure("name", MODULE, ["--output-dir", "out"])

    assert entry["program"] == str(exe)
    assert entry["args"] == [
        pc.RUN_PROCEDURE_FLAG, MODULE, "--output-dir", "out"]
    assert entry["missing"] is None


def test_release_prefers_the_console_twin_for_working_child_stdio(
        tmp_path, monkeypatch):
    """The windowed exe starts with its streams detached; the twin does not."""
    _frozen_build(tmp_path, monkeypatch, console_twin=True)
    monkeypatch.setattr(pc, "_has_module", lambda module: True)

    entry = pc._sdk_module_procedure("name", MODULE)

    assert entry["program"] == str(tmp_path / "TestApp_console.exe")


def test_release_without_the_procedure_bundled_says_so(tmp_path, monkeypatch):
    """Built against an SDK predating the procedure - not a bench misconfig.

    The remedy is a new app build, so the message must not send an operator
    hunting for something to install or set on the bench.
    """
    _frozen_build(tmp_path, monkeypatch)
    monkeypatch.setattr(pc, "_has_module", lambda module: False)

    entry = pc._sdk_module_procedure("name", MODULE)

    assert "install a release" in entry["missing"]


def test_a_checkout_on_the_bench_cannot_displace_the_bundled_procedure(
        tmp_path, monkeypatch):
    """The core invariant: a release runs the procedures it was built with.

    A checkout carrying the same module - and the env var that used to select
    it - must make no difference at all, so the evidence a run produces always
    traces to the app version that produced it.
    """
    root = _sdk_checkout(tmp_path)
    exe = _frozen_build(tmp_path, monkeypatch, console_twin=True)
    monkeypatch.setenv("OPENMOTION_SDK_ROOT", str(root))
    monkeypatch.setattr(pc, "_has_module", lambda module: True)

    entry = pc._sdk_module_procedure("name", MODULE)

    assert entry["program"] == str(exe.with_name("TestApp_console.exe"))
    assert entry["args"][:2] == [pc.RUN_PROCEDURE_FLAG, MODULE]
    assert str(root) not in repr(entry)


def test_source_run_never_uses_a_bundled_runner(monkeypatch):
    monkeypatch.delattr(pc.sys, "frozen", raising=False)

    assert pc._bundled_procedure_runner() is None


# ------------------------------------------------------- the runner itself

def _demo_procedure(tmp_path, monkeypatch, package, body):
    """A throwaway procedure package. Each test needs its own name: an
    imported package stays in sys.modules and would shadow the next one."""
    root = tmp_path / package
    root.mkdir()
    (root / "__init__.py").write_text("", encoding="ascii")
    (root / "proc.py").write_text(body, encoding="ascii")
    monkeypatch.syspath_prepend(str(tmp_path))
    monkeypatch.setattr(sys, "argv", ["TestApp.exe"])
    return f"{package}.proc"


def test_runner_runs_the_module_as_main_and_returns_its_exit_code(
        tmp_path, monkeypatch, capsys):
    module = _demo_procedure(tmp_path, monkeypatch, "demo_exit_code", (
        "import sys\n"
        "assert __name__ == '__main__', __name__\n"
        "print('argv:', sys.argv[1:])\n"
        "sys.exit(3)\n"
    ))

    code = procedure_runner.run_procedure([module, "--operator", "op"])

    assert code == 3
    # argv[0] is the module, so the procedure's own argparse sees its flags.
    assert "argv: ['--operator', 'op']" in capsys.readouterr().out


def test_runner_reports_success_as_zero(tmp_path, monkeypatch):
    module = _demo_procedure(tmp_path, monkeypatch, "demo_pass",
                             "print('done')\n")

    assert procedure_runner.run_procedure([module]) == 0


def test_runner_reports_a_missing_procedure_instead_of_crashing(
        monkeypatch, capsys):
    monkeypatch.setattr(sys, "argv", ["TestApp.exe"])

    code = procedure_runner.run_procedure(["omotion.scripts.not_a_procedure"])

    assert code == 2
    assert "not available in this build" in capsys.readouterr().err


def test_runner_prints_a_failing_procedures_traceback_rather_than_raising(
        tmp_path, monkeypatch, capsys):
    """An escaping exception in a windowed build can raise a modal dialog no
    operator is there to dismiss; the pane wants the traceback instead."""
    module = _demo_procedure(tmp_path, monkeypatch, "demo_boom",
                             "raise RuntimeError('laser did not settle')\n")

    code = procedure_runner.run_procedure([module])

    assert code == 1
    assert "laser did not settle" in capsys.readouterr().err


def test_runner_leaves_a_normal_launch_alone(monkeypatch):
    """Without the sentinel, maybe_run_procedure must not exit the app."""
    monkeypatch.setattr(sys, "argv", ["TestApp.exe", "--debug"])

    assert procedure_runner.maybe_run_procedure() is None


def test_pane_terminal_lines_are_mirrored_to_the_app_log(monkeypatch, caplog):
    """Audit trail: everything the pane terminal records reaches the app log
    (child output, operator answers, final verdict), plus pane-open and
    procedure-selection events."""
    from PyQt6.QtCore import QCoreApplication

    QCoreApplication.instance() or QCoreApplication([])
    monkeypatch.setattr(
        pc, "_build_procedures", lambda: [{"name": "Demo Procedure"}]
    )
    controller = pc.ProceduresController()

    with caplog.at_level(logging.INFO, logger="procedures_controller"):
        controller.paneOpened()
        controller.selectProcedure(0)
        controller._emit_line("=== Demo Procedure ===")
        controller._emit_line("[operator] left")
        controller._emit_line(
            "2026-08-14 12:00:00,000 - openmotion - INFO - hidden on screen"
        )
        controller._emit_line("# measure_energy() -> 26 pulses, hidden too")
        controller._emit_line("Final result: PASS")

    assert "Procedures pane opened" in caplog.text
    assert "procedure selected: Demo Procedure" in caplog.text
    assert "=== Demo Procedure ===" in caplog.text
    assert "[operator] left" in caplog.text
    # The Verbose display filter must not gate the audit log.
    assert "hidden on screen" in caplog.text
    assert "# measure_energy() -> 26 pulses, hidden too" in caplog.text
    assert "Final result: PASS" in caplog.text


def test_verbose_starts_unchecked_every_launch_and_does_not_persist():
    """The plain operator view is the default on every launch (#121): a
    fresh controller starts with Verbose off, even right after another
    controller turned it on - the toggle is session-only."""
    from PyQt6.QtCore import QCoreApplication

    QCoreApplication.instance() or QCoreApplication([])

    first = pc.ProceduresController()
    assert first.verbose is False

    first.verbose = True
    assert first.verbose is True

    assert pc.ProceduresController().verbose is False


def test_display_filter_hides_detail_lines_only_when_not_verbose():
    """'# ' narration and log-shaped noise hide in factory mode; operator
    lines never do. Verbose shows everything."""
    detail = "# write_register(TA_CURRENT_DRV, 4950) -> requested 4950, read back 4948"
    log_shaped = "WARNING openmotion.sdk.UART: retrying"
    operator = "Measured 361 uJ. Target is 350 uJ."

    assert pc._display_line(detail, verbose=True) == detail
    assert pc._display_line(detail, verbose=False) is None
    assert pc._display_line(log_shaped, verbose=False) is None
    assert pc._display_line(operator, verbose=False) == operator
    assert pc._display_line("", verbose=False) is None


def test_finish_verdict_uses_final_result_wording(monkeypatch, caplog):
    """The pane's verdict matches the scripts' own final line, with the exit
    code demoted to a detail line."""
    from PyQt6.QtCore import QCoreApplication

    QCoreApplication.instance() or QCoreApplication([])
    monkeypatch.setattr(
        pc, "_build_procedures", lambda: [{"name": "Demo Procedure"}]
    )
    controller = pc.ProceduresController()
    monkeypatch.setattr(controller, "_reacquire_devices", lambda: None)

    with caplog.at_level(logging.INFO, logger="procedures_controller"):
        controller._on_finished(0, None)
        controller._on_finished(2, None)

    assert "Final result: PASS" in caplog.text
    assert "Final result: FAIL" in caplog.text
    assert "# procedure exit code 2" in caplog.text


def test_registry_uses_package_modules_and_shared_output_dir(monkeypatch):
    monkeypatch.delattr(pc.sys, "frozen", raising=False)
    monkeypatch.setattr(pc, "_has_module", lambda module: True)

    entries = pc._build_procedures()

    assert [e["args"][2] for e in entries] == [
        "omotion.scripts.wi15_single_sensor_laser_calibration",
        "omotion.scripts.wi15_dual_sensor_laser_calibration",
        "omotion.scripts.wi15_safety_calibration",
        "omotion.scripts.wi15_measurement_calibration",
        "procedures.wi15_commit_safety_record",
        "omotion.scripts.seedless_cmin",
        "omotion.scripts.service_mode",
    ]
    # WI-00015 evidence shares one folder; the engineering C_min measurement
    # and the Service Mode reports each keep theirs apart from it.
    own_folder = {pc.SEEDLESS_CMIN: "cmin_out", pc.SERVICE_MODE: "service_out"}
    for entry in entries:
        i = entry["args"].index("--output-dir")
        folder = own_folder.get(entry["name"], "wi15_out")
        assert entry["args"][i + 1] == os.path.join(
            pc._PROCEDURE_OUTPUT_ROOT, folder)


def test_service_mode_is_one_button(monkeypatch):
    """Service Mode asks nothing: the launch carries the operator and the
    report folder, and no flag that would make the script prompt or that
    another procedure owns (override, fixture)."""
    monkeypatch.delattr(pc.sys, "frozen", raising=False)
    monkeypatch.setattr(pc, "_has_module", lambda module: True)
    monkeypatch.setattr(pc.getpass, "getuser", lambda: "opuser")

    (entry,) = [e for e in pc._build_procedures()
                if e["name"] == pc.SERVICE_MODE]

    assert entry["args"] == [
        "-u", "-m", "omotion.scripts.service_mode",
        "--operator", "opuser",
        "--output-dir", os.path.join(pc._PROCEDURE_OUTPUT_ROOT, "service_out"),
    ]
    assert entry["override"] is False
    assert entry.get("requires_pass") is None
    assert pc._override_args(entry, armed=True) == []


def test_registry_prefills_the_operator_but_never_the_fixture_id(monkeypatch):
    """The operator prefill (logged-in username) stays; the fixture ID is
    never prefilled (#119) - collecting the test fixture is mandatory on
    every run, and a Wi-Fi MAC is machine identity, not attestation."""
    monkeypatch.delattr(pc.sys, "frozen", raising=False)
    monkeypatch.setattr(pc, "_has_module", lambda module: True)
    monkeypatch.setattr(pc.getpass, "getuser", lambda: "opuser")

    for entry in pc._build_procedures():
        i = entry["args"].index("--operator")
        assert entry["args"][i + 1] == "opuser"
        assert "--fixture-id" not in entry["args"]


def test_an_undeterminable_username_is_omitted_so_the_script_prompts(
        monkeypatch):
    monkeypatch.delattr(pc.sys, "frozen", raising=False)
    monkeypatch.setattr(pc, "_has_module", lambda module: True)

    def boom():
        raise OSError("no user database")

    monkeypatch.setattr(pc.getpass, "getuser", boom)

    for entry in pc._build_procedures():
        assert "--operator" not in entry["args"]


def test_evidence_root_is_the_release_folder_when_frozen(monkeypatch,
                                                         tmp_path):
    monkeypatch.setattr(pc.sys, "frozen", True, raising=False)
    monkeypatch.setattr(pc.sys, "executable", str(tmp_path / "TestApp.exe"))

    assert pc._app_dir() == str(tmp_path)


def test_evidence_root_is_the_checkout_when_run_from_source(monkeypatch):
    monkeypatch.delattr(pc.sys, "frozen", raising=False)

    assert pc._app_dir() == os.path.dirname(os.path.abspath(pc.__file__))


# ------------------------------------------------------------ override mode
#
# Password-protected, per-run override of the calibration acceptance criteria
# (epic bloodflow-app#482). The pane only arms it and renders the verdict; the
# SDK script does the password check and the consent question itself.

def _controller(monkeypatch, procedures):
    from PyQt6.QtCore import QCoreApplication

    QCoreApplication.instance() or QCoreApplication([])
    monkeypatch.setattr(pc, "_build_procedures", lambda: procedures)
    controller = pc.ProceduresController()
    monkeypatch.setattr(controller, "_reacquire_devices", lambda: None)
    return controller


def test_registry_declares_which_procedures_honour_override(monkeypatch):
    monkeypatch.setattr(pc, "_operator_prefill_args", lambda: [])
    monkeypatch.delattr(pc.sys, "frozen", raising=False)
    monkeypatch.setattr(pc, "_has_module", lambda module: True)

    kinds = {e["name"]: e["override"] for e in pc._build_procedures()}

    assert kinds == {
        "Single-Sensor Laser Calibration": True,
        "Dual-Sensor Laser Calibration": True,
        "Safety Calibration": False,
        "Measurement Calibration (one sensor)": True,
        "Commit Safety Calibration to Unit": False,
        "Seedless C_min (engineering)": False,
        "Service Mode (full self-test)": False,
    }


def test_override_flag_only_when_armed_and_supported():
    """Only --allow-override is ever passed: the acceptance values are typed
    in the terminal when the script asks, never built into the command."""
    assert pc._override_args({"override": True}, armed=False) == []
    assert pc._override_args({"override": False}, armed=True) == []
    assert pc._override_args({}, armed=True) == []
    assert pc._override_args({"override": True}, armed=True) == ["--allow-override"]


def test_override_exit_code_is_an_amber_verdict_and_disarms(monkeypatch, caplog):
    controller = _controller(monkeypatch, [{"name": "Demo", "override": True}])
    controller.overrideArmed = True

    with caplog.at_level(logging.INFO, logger="procedures_controller"):
        controller._on_finished(pc._EXIT_OVERRIDE, None)

    assert controller.status == pc.STATUS_OVERRIDE
    assert "Final result: OVERRIDE" in caplog.text
    assert f"# procedure exit code {pc._EXIT_OVERRIDE}" in caplog.text
    assert controller.overrideArmed is False


def test_override_never_carries_over_to_the_next_run(monkeypatch):
    controller = _controller(monkeypatch, [{"name": "Demo", "override": True}])
    for code in (0, 1):
        controller.overrideArmed = True
        controller._on_finished(code, None)
        assert controller.overrideArmed is False


def test_armed_start_announces_the_password_and_value_prompts(monkeypatch, caplog):
    """The pane only arms override; the script asks for the password and
    the acceptance values itself, so the operator is told to expect both."""
    controller = _controller(
        monkeypatch, [{"name": "Demo", "override": True, "missing": None}])
    controller.overrideArmed = True
    started = []

    class FakeThread:
        def __init__(self, **kwargs):
            started.append(kwargs)

        def start(self):
            pass

    monkeypatch.setattr(pc, "threading", SimpleNamespace(Thread=FakeThread))

    with caplog.at_level(logging.INFO, logger="procedures_controller"):
        controller.startProcedure(0)

    assert len(started) == 1
    assert controller.status == pc.STATUS_RUNNING
    assert "Override mode is ARMED for this run" in caplog.text
    assert "acceptance values" in caplog.text


def test_password_prompt_is_masked_and_never_logged(monkeypatch, caplog):
    controller = _controller(monkeypatch, [{"name": "Demo"}])
    written = []
    controller._process = SimpleNamespace(write=written.append)
    controller._linebuf = "Override password: "

    with caplog.at_level(logging.INFO, logger="procedures_controller"):
        controller._flush_prompt_tail()
        assert controller.promptType == "password"
        assert controller.promptOptions == []
        controller.answerPrompt("s3cret")

    assert written == [b"s3cret\n"]
    assert "s3cret" not in caplog.text
    assert "[operator] ********" in caplog.text
    assert controller.promptType == ""


def test_ordinary_prompts_still_arm_text_input(monkeypatch):
    controller = _controller(monkeypatch, [{"name": "Demo"}])
    controller._process = SimpleNamespace(write=lambda data: None)
    controller._linebuf = "Is left correct? (yes/no): "

    controller._flush_prompt_tail()

    assert controller.promptType == "text"
    assert controller.promptOptions == ["yes", "no"]


def test_launch_appends_override_flags_only_for_the_armed_run(monkeypatch):
    """The command line is byte-identical to a normal run unless override is
    armed, so an SDK predating override mode never sees flags it rejects."""
    proc = {"name": "Demo", "program": "python", "args": ["-m", "demo"],
            "override": True, "missing": None}
    controller = _controller(monkeypatch, [proc])
    starts = []

    class FakeProcess:
        ProcessChannelMode = SimpleNamespace(MergedChannels=0)
        readyReadStandardOutput = SimpleNamespace(connect=lambda fn: None)
        finished = SimpleNamespace(connect=lambda fn: None)
        errorOccurred = SimpleNamespace(connect=lambda fn: None)

        def __init__(self, parent=None):
            pass

        def setProcessChannelMode(self, mode):
            pass

        def setProcessEnvironment(self, env):
            pass

        def setWorkingDirectory(self, cwd):
            pass

        def start(self, program, args):
            starts.append((program, list(args)))

    monkeypatch.setattr(pc, "QProcess", FakeProcess)

    controller._spawn_procedure(0)
    controller._process = None
    controller.overrideArmed = True
    controller._spawn_procedure(0)

    assert starts[0] == ("python", ["-m", "demo"])
    assert starts[1] == ("python", ["-m", "demo", "--allow-override"])


def test_current_procedure_override_support_follows_the_selection(monkeypatch):
    controller = _controller(monkeypatch, [
        {"name": "Laser", "override": True},
        {"name": "Safety", "override": False},
    ])

    assert controller.currentProcedureSupportsOverride is True
    controller.selectProcedure(1)
    assert controller.currentProcedureSupportsOverride is False


# ------------------------------------------------- gated procedures (commit)
def test_the_safety_record_commit_follows_safety_calibration(monkeypatch):
    monkeypatch.delattr(pc.sys, "frozen", raising=False)
    monkeypatch.setattr(pc, "_has_module", lambda module: True)

    entries = {e["name"]: e for e in pc._build_procedures()}
    commit = entries[pc.COMMIT_SAFETY_RECORD]

    assert commit["requires_pass"] == pc.SAFETY_CALIBRATION
    assert pc.SAFETY_CALIBRATION in entries
    # App-local procedure: from source it runs out of the app checkout.
    assert commit["source"] == pc._app_dir()
    assert all(e.get("requires_pass") is None
               for name, e in entries.items() if name != pc.COMMIT_SAFETY_RECORD)


def test_the_app_procedure_is_importable_from_the_checkout():
    assert pc._has_module("procedures.wi15_commit_safety_record")


def _gated_controller(monkeypatch):
    return _controller(monkeypatch, [
        {"name": pc.SAFETY_CALIBRATION, "missing": None},
        {"name": pc.COMMIT_SAFETY_RECORD, "missing": None,
         "requires_pass": pc.SAFETY_CALIBRATION},
    ])


def test_commit_cannot_start_until_safety_calibration_passed(monkeypatch, caplog):
    controller = _gated_controller(monkeypatch)
    released = []
    monkeypatch.setattr(pc.threading, "Thread",
                        lambda **kw: SimpleNamespace(start=lambda: released.append(kw)))

    controller.selectProcedure(1)
    assert controller.currentProcedureReady is False
    assert "Safety Calibration" in controller.currentProcedureNote
    with caplog.at_level(logging.INFO, logger="procedures_controller"):
        controller.startProcedure(1)

    assert released == []                       # devices never released
    assert "cannot start: Run Safety Calibration to PASS first" in caplog.text
    assert controller.status == pc.STATUS_IDLE


def test_a_failed_safety_calibration_keeps_the_commit_blocked(monkeypatch):
    controller = _gated_controller(monkeypatch)
    controller._current_index = 0
    controller._on_finished(1, None)
    controller.selectProcedure(1)
    assert controller.currentProcedureReady is False


def test_a_passed_safety_calibration_unblocks_the_commit(monkeypatch):
    controller = _gated_controller(monkeypatch)
    changes = []
    controller.gateChanged.connect(lambda: changes.append(1))

    controller._current_index = 0
    controller._on_finished(0, None)
    controller.selectProcedure(1)

    assert controller.currentProcedureReady is True
    assert controller.currentProcedureNote == ""
    assert changes                               # QML re-reads the gate
