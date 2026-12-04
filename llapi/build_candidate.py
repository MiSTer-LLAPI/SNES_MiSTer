#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Compile an Enhanced LLAPI 1.2 controller integration and preserve experimental evidence."""
from datetime import datetime, timezone
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import re
import shutil
import subprocess
import time

ROOT = Path(__file__).resolve().parents[1]
DRIVER_PATH = "llapi/rtl/llapi_protocol.sv"
DRIVER_SHA256 = "e25b23648bab350b452ddf95bc0c02bc0d53407a7751d3ca95de125f6c5de88a"
REQUIRED_TIMING = {"setup", "hold", "recovery", "removal", "minimum pulse width"}
REVISIONS = {
    "ColecoVision": "SAC spinner and physical analog calibration remain pending.",
    "Atari7800": "Runtime clock modes and physical paddle/controller calibration remain pending.",
    "SNES": "Native NTT serial emulation requires compatible software and physical testing.",
    "NES": "SNES NTT numeric keys have no native keypad destination in this NES core.",
}


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def fresh_file(path, started_ns):
    return path.is_file() and path.stat().st_size > 0 and path.stat().st_mtime_ns >= started_ns


def timing_gate(report: Path, output: Path, started_ns=None) -> bool:
    result = {"accepted": False, "report": str(report), "required_categories": sorted(REQUIRED_TIMING)}
    try:
        if started_ns is not None and not fresh_file(report, started_ns):
            raise ValueError("Missing, empty or stale timing report from an earlier build")
        raw = report.read_text(errors="replace")
        rows = [(kind.strip(), float(number)) for kind, number in re.findall(
            r"Worst-case ([A-Za-z ]+?) slack is\s+(\S+)", raw)]
        if not rows or any(not math.isfinite(value) for _, value in rows):
            raise ValueError("Missing or non-finite timing values")
        missing = REQUIRED_TIMING - {kind for kind, _ in rows}
        if missing:
            raise ValueError(f"Missing timing categories: {sorted(missing)}")
        result.update({"report_sha256": sha256(report), "all_reported_rows": rows,
                       "worst_slack_ns": {kind: min(v for k, v in rows if k == kind)
                                          for kind in sorted(REQUIRED_TIMING)},
                       "accepted": all(value >= 0 for _, value in rows)})
    except (OSError, ValueError) as exc:
        result["error"] = str(exc)
    output.write_text(json.dumps(result, indent=2, allow_nan=False) + "\n")
    print(json.dumps(result, allow_nan=False), flush=True)
    return result["accepted"]


def run_command(command, output, timeout):
    with output.open("w") as log:
        return subprocess.run(command, cwd=ROOT, stdout=log, stderr=subprocess.STDOUT,
                              timeout=timeout).returncode


def collect_original_reports(revision, output, started_ns, inventory):
    # Keep both original directory names. A root-level stale report must never
    # overwrite the output_files report, or a later STA run overwrite flow STA.
    for folder in (ROOT / "output_files", ROOT):
        for path in folder.glob(revision + ".*"):
            if path.suffix not in {".rpt", ".summary", ".smsg", ".pin"} or not path.is_file():
                continue
            relative = str(path.relative_to(ROOT))
            if relative in inventory:
                continue
            target = output / "original-reports" / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(path, target)
            inventory[relative] = {"archived_as": str(target.relative_to(output)),
                                   "sha256": sha256(target), "fresh": fresh_file(path, started_ns)}


def build_candidate(revision, output):
    out = output.resolve()
    if out.exists() and any(out.iterdir()):
        raise RuntimeError("Use a new empty output directory; previous evidence will not be overwritten")
    for suffix in (".qsf", ".qpf"):
        if not (ROOT / (revision + suffix)).is_file():
            raise RuntimeError(f"Project revision is not present in this checkout: {revision}")
    dirty = subprocess.check_output(["git", "status", "--porcelain", "--untracked-files=no"], cwd=ROOT, text=True)
    if dirty.strip():
        raise RuntimeError("Compile from a clean committed source tree")
    paths = [name for name in subprocess.check_output(["git", "ls-files", "-z"], cwd=ROOT).decode().split("\0") if name]
    source_hashes = {name: sha256(ROOT / name) for name in paths if (ROOT / name).is_file()}
    if source_hashes.get(DRIVER_PATH) != DRIVER_SHA256:
        raise RuntimeError("Enhanced LLAPI 1.2 transport is missing or differs from the canonical driver")
    out.mkdir(parents=True, exist_ok=True)
    info = {
        "schema_version": 1, "revision": revision,
        "source_commit": subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip(),
        "source_tree": subprocess.check_output(["git", "rev-parse", "HEAD^{tree}"], cwd=ROOT, text=True).strip(),
        "run_id": os.environ.get("GITHUB_RUN_ID"), "run_attempt": os.environ.get("GITHUB_RUN_ATTEMPT"),
        "trigger_sha": os.environ.get("GITHUB_SHA"), "build_image": os.environ.get("BUILD_IMAGE"),
        "started_at": datetime.now(timezone.utc).isoformat(),
        "driver_version": "1.2",
        "driver_sha256": source_hashes[DRIVER_PATH],
        "driver_path": DRIVER_PATH, "controller_type_ids": [1, 4, 6, 11, 14, 34, 43, 47],
        "compile_success": False, "rbf_generated": False,
        "five_category_timing_passed": False, "physical_cdc_passed": False,
        "compile_and_timing_passed": False, "candidate_accepted": False, "stable_accepted": False,
        "physical_cdc_status": "pending_full_path_all_corner_analysis",
        "hardware_validation": "pending", "publication": "not_performed",
        "runtime_clock_modes_sta": "pending",
        "full_core_sta_scope": "Native project operating-condition configuration; every reported slack must pass.",
        "limitations": ["Full-core timing uses the original project clock and operating-condition settings.",
                        REVISIONS[revision],
                        "Scoped 8 ns net constraints are not full-path, all-corner physical CDC acceptance.",
                        "Synthetic controller/axis fixtures are not physical adapter captures."],
        # All tracked files, including headers, ROMs, workflow and build scripts.
        "source_files_sha256": source_hashes, "original_reports": {},
    }
    started_ns = time.time_ns()
    rbf = ROOT / "output_files" / (revision + ".rbf")
    try:
        info["version_returncode"] = run_command(["quartus_sh", "--version"], out / "quartus-version.log", 30)
        info["compile_returncode"] = run_command(["quartus_sh", "--flow", "compile", revision, "-c", revision], out / "compile.log", 7200)
        info["compile_success"] = info["compile_returncode"] == 0 and fresh_file(rbf, started_ns)
        collect_original_reports(revision, out, started_ns, info["original_reports"])
        sta = out / "original-reports" / "output_files" / (revision + ".sta.rpt")
        info["five_category_timing_passed"] = timing_gate(sta, out / "TIMING.json", started_ns)
        info["compile_and_timing_passed"] = (info["compile_success"]
                                                and info["five_category_timing_passed"])
        # These cores have scoped net constraints, but no complete routed
        # all-corner CDC acceptance report yet. Never infer that proof from fit
        # success, a functional simulation, or a passing ordinary timing report.
    except (OSError, ValueError, RuntimeError, subprocess.TimeoutExpired) as exc:
        info["error"] = str(exc)
    finally:
        # Even a failed or timed-out compile can have produced a fresh RBF.
        # Preserve that binary with the rejected receipt; never promote it.
        collect_original_reports(revision, out, started_ns, info["original_reports"])
        if fresh_file(rbf, started_ns):
            info["rbf_generated"] = True
            info["generated_rbf"] = {"name": rbf.name, "bytes": rbf.stat().st_size, "sha256": sha256(rbf)}
            experimental = out / "experimental"
            experimental.mkdir()
            shutil.copy2(rbf, experimental / rbf.name)
        settings = out / "compiled-settings"
        for name in paths:
            source = ROOT / name
            if source.is_file() and source.suffix in {".qsf", ".qpf", ".qip", ".sdc", ".tcl"}:
                target = settings / name
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(source, target)
        generated_id = ROOT / "build_id.v"
        if fresh_file(generated_id, started_ns):
            target = out / "generated-inputs" / "build_id.v"
            target.parent.mkdir()
            shutil.copy2(generated_id, target)
            info["generated_inputs_sha256"] = {"build_id.v": sha256(target)}
        info["finished_at"] = datetime.now(timezone.utc).isoformat()
        info["report_files_sha256"] = {
            str(p.relative_to(out)): sha256(p) for p in sorted(out.rglob("*"))
            if p.is_file() and p.suffix != ".rbf" and p.name != "BUILD.json"
        }
        receipt = json.dumps(info, indent=2, allow_nan=False) + "\n"
        (out / "BUILD.json").write_text(receipt)
        if (out / "experimental").is_dir():
            (out / "experimental/BUILD.json").write_text(receipt)
    return info


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--revision", required=True, choices=list(REVISIONS))
    ap.add_argument("--output", type=Path, default=ROOT / "llapi-reports/build")
    args = ap.parse_args()
    try:
        info = build_candidate(args.revision, args.output)
    except (OSError, RuntimeError) as exc:
        print(str(exc))
        return 1
    print(json.dumps({key: value for key, value in info.items() if not isinstance(value, dict)}))
    return 0 if info["compile_and_timing_passed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
