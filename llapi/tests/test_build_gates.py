"""Timing rejection and experimental evidence retention for Enhanced LLAPI 1.2 builds."""
from contextlib import redirect_stdout
import importlib.util
import io
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest import mock

SPEC = importlib.util.spec_from_file_location("build_candidate", Path(__file__).parents[1] / "build_candidate.py")
BUILD = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(BUILD)


class AcceptanceGates(unittest.TestCase):
    def test_five_timing_categories_and_every_reported_value(self):
        categories = ("setup", "hold", "recovery", "removal", "minimum pulse width")
        base = [f"Worst-case {kind} slack is 0.001\n" for kind in categories]
        cases = {
            "all_positive": ("".join(base), True),
            "exact_zero": ("".join(base).replace("0.001", "0.000"), True),
            "later_negative_corner": ("".join(base) + "Worst-case setup slack is -0.001\n", False),
            "missing_pulse_width": ("".join(base[:-1]), False),
            "not_a_number": ("".join(base).replace("0.001", "nan", 1), False),
            "infinite_slack": ("".join(base).replace("0.001", "inf", 1), False),
            "invalid_number": ("".join(base).replace("0.001", "N/A", 1), False),
            "empty_report": ("", False),
            "missing_report": (None, False),
        }
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for name, (raw, accepted) in cases.items():
                with self.subTest(name=name):
                    report, output = root / (name + ".sta.rpt"), root / (name + ".json")
                    if raw is not None:
                        report.write_text(raw)
                    with redirect_stdout(io.StringIO()):
                        actual = BUILD.timing_gate(report, output)
                    self.assertEqual(actual, accepted)
                    self.assertIs(json.loads(output.read_text())["accepted"], accepted)

    def test_build_outcomes_keep_fresh_artifacts_without_accepting_failures(self):
        # Test orchestration with a tiny real committed tree and mocked Quartus.
        # This is not a fitted-design/timing simulation or an FPGA build claim.
        scenarios = [
            ("compile_and_timing_only", 0, "fresh", "fresh", True),
            ("failed_after_rbf", 7, "fresh", "fresh", False),
            ("timeout_after_rbf", "timeout", "fresh", "fresh", False),
            ("old_rbf", 0, "stale", "fresh", False),
            ("empty_rbf", 0, "empty", "fresh", False),
            ("old_timing", 0, "fresh", "stale", False),
        ]
        cases = [(revision, *case) for revision in ("ColecoVision", "Atari7800") for case in scenarios]
        for revision, scenario, returncode, rbf_mode, sta_mode, accepted in cases:
            with self.subTest(revision=revision, scenario=scenario), tempfile.TemporaryDirectory() as temporary:
                root = Path(temporary) / "source"
                root.mkdir()
                # The actual Atari project also lists SNES. Compile must select
                # the requested revision explicitly, regardless of QPF order.
                project = f'PROJECT_REVISION = "{revision}"\n'
                if revision == "Atari7800":
                    project += 'PROJECT_REVISION = "SNES"\n'
                source_files = {
                    revision + ".qsf": "set_global_assignment -name TOP_LEVEL_ENTITY top\n",
                    revision + ".qpf": project,
                    "sys/ports.vh": "input clk;\n", "roms/boot.rom": "test fixture ROM\n",
                    ".github/workflows/build.yml": "name: fixture\n",
                    BUILD.DRIVER_PATH: (Path(SPEC.origin).parents[1] / BUILD.DRIVER_PATH).read_text(),
                }
                for name, contents in source_files.items():
                    path = root / name
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.write_text(contents)
                for command in [
                    ["git", "init", "-q"], ["git", "add", "."],
                    ["git", "-c", "user.name=Build tests", "-c", "user.email=tests@example.invalid",
                     "commit", "-qm", "Build fixture"],
                ]:
                    subprocess.run(command, cwd=root, check=True, capture_output=True)
                output = Path(temporary) / "evidence"

                def quartus(command, log, timeout):
                    log.write_text("mock command: " + repr(command) + "\n")
                    if command[:2] == ["quartus_sh", "--version"]:
                        return 0
                    if command[:3] == ["quartus_sh", "--flow", "compile"]:
                        self.assertEqual(command, ["quartus_sh", "--flow", "compile", revision, "-c", revision])
                        folder = root / "output_files"
                        folder.mkdir()
                        rbf = folder / (revision + ".rbf")
                        rbf.write_bytes(b"" if rbf_mode == "empty" else b"new experimental RBF")
                        if rbf_mode == "stale":
                            os.utime(rbf, ns=(1, 1))
                        sta = folder / (revision + ".sta.rpt")
                        sta.write_text("".join(f"Worst-case {kind} slack is 0.1\n" for kind in BUILD.REQUIRED_TIMING))
                        if sta_mode == "stale":
                            os.utime(sta, ns=(1, 1))
                        # Same filename in another directory must not overwrite
                        # the flow report that was used by the timing gate.
                        (root / (revision + ".sta.rpt")).write_text("Worst-case setup slack is -9\n")
                        (root / "build_id.v").write_text('`define BUILD_DATE "000000"\n')
                        if returncode == "timeout":
                            raise subprocess.TimeoutExpired(command, timeout)
                        return returncode
                    self.fail("Unexpected command: " + repr(command))

                with mock.patch.object(BUILD, "ROOT", root), mock.patch.object(BUILD, "run_command", side_effect=quartus), redirect_stdout(io.StringIO()):
                    info = BUILD.build_candidate(revision, output)
                self.assertEqual(info["driver_version"], "1.2")
                self.assertEqual(info["driver_sha256"], BUILD.DRIVER_SHA256)
                self.assertEqual(info["driver_path"], BUILD.DRIVER_PATH)
                self.assertIs(info["compile_and_timing_passed"], accepted)
                self.assertIs(info["candidate_accepted"], False)
                self.assertIs(info["physical_cdc_passed"], False)
                self.assertIs(info["stable_accepted"], False)
                self.assertEqual(info["runtime_clock_modes_sta"], "pending")
                self.assertEqual(info["hardware_validation"], "pending")
                self.assertEqual(set(info["source_files_sha256"]), set(source_files))
                self.assertEqual(len(info["source_tree"]), 40)
                self.assertEqual(info, json.loads((output / "BUILD.json").read_text()))
                for name, digest in info["report_files_sha256"].items():
                    self.assertEqual(digest, BUILD.sha256(output / name))
                self.assertIn("generated-inputs/build_id.v", info["report_files_sha256"])
                self.assertEqual(len(info["original_reports"]), 2)
                if rbf_mode == "fresh":
                    self.assertIs(info["rbf_generated"], True)
                    binary = output / "experimental" / (revision + ".rbf")
                    self.assertEqual(info["generated_rbf"]["sha256"], BUILD.sha256(binary))
                    self.assertEqual(info, json.loads((output / "experimental/BUILD.json").read_text()))
                else:
                    self.assertIs(info["rbf_generated"], False)
                    self.assertFalse((output / "experimental").exists())
                if returncode in (7, "timeout"):
                    self.assertIs(info["compile_success"], False)
                    self.assertNotIn("cdc_returncode", info)

    def test_noncanonical_driver_is_rejected_before_quartus(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary) / "source"
            root.mkdir()
            for suffix in (".qsf", ".qpf"):
                (root / ("SNES" + suffix)).write_text("fixture\n")
            driver = root / BUILD.DRIVER_PATH
            driver.parent.mkdir(parents=True)
            driver.write_text("// modified transport must never be labelled 1.2\n")
            with mock.patch.object(BUILD, "ROOT", root), \
                    mock.patch.object(BUILD.subprocess, "check_output", side_effect=["", (BUILD.DRIVER_PATH + "\0").encode()]), \
                    mock.patch.object(BUILD, "run_command") as compile_tool:
                with self.assertRaisesRegex(RuntimeError, "canonical driver"):
                    BUILD.build_candidate("SNES", Path(temporary) / "evidence")
                compile_tool.assert_not_called()

    def test_reused_evidence_directory_is_rejected_without_overwrite(self):
        with tempfile.TemporaryDirectory() as temporary:
            output = Path(temporary)
            receipt = output / "BUILD.json"
            receipt.write_text("previous evidence\n")
            with mock.patch.object(BUILD, "run_command") as compile_tool:
                with self.assertRaisesRegex(RuntimeError, "new empty output"):
                    BUILD.build_candidate("ColecoVision", output)
                compile_tool.assert_not_called()
            self.assertEqual(receipt.read_text(), "previous evidence\n")


if __name__ == "__main__":
    unittest.main()
