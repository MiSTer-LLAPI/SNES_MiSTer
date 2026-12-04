#!/usr/bin/env python3
"""Reproduce SNES controller/native NTT tests; no Quartus/hardware claims."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

BASE = "a922e326af44459ce9e766fcdecda12f3f0a1939"
MIGRATION_BASE = "b6c987d8ddee81c3188d8ec08baf7f9cd0b07f9f"
RTL = ["llapi/rtl/llapi_protocol.sv", "llapi/rtl/llapi_controller_port.sv", "rtl/llapi_snapshot_cdc.sv", "rtl/snes_llapi_profile.sv",
       "rtl/snes_llapi_bridge.sv", "rtl/ioport.sv"]


def native_instance(source, name):
    start = source.index("ioport " + name)
    return source[start:source.index("\n);", start) + len("\n);")]


def bridge_section(source):
    start = source.index("//////////////////   LLAPI   ///////////////////")
    return source[start:source.index("/////////////////////////  STATE SAVE/LOAD", start)]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--output", type=Path)
    parser.add_argument("--iverilog", default=os.environ.get("IVERILOG", "iverilog"))
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[2]
    output = (args.output or Path(tempfile.mkdtemp(prefix="snes-llapi-"))).resolve()
    output.mkdir(parents=True, exist_ok=True)
    compiler = shutil.which(args.iverilog)
    if not compiler:
        raise SystemExit("iverilog not found; supply --iverilog or IVERILOG")
    vvp = Path(compiler).with_name("vvp")
    results = []

    def run(name, command):
        result = subprocess.run(command, cwd=root, text=True, capture_output=True)
        (output / (name + ".log")).write_text(result.stdout + result.stderr)
        if result.returncode:
            raise SystemExit(f"{name} failed: {result.stdout}{result.stderr}")
        return result.stdout.strip()

    def baseline(path):
        return subprocess.check_output(["git", "show", BASE + ":" + path], cwd=root, text=True)

    top = (root / "SNES.sv").read_text()
    # These are the actual production top-level statements, not test-local
    # reconstructions of the ownership, peripheral selection or swap wiring.
    harness = output / "snes_top_inputs.sv"
    harness.write_text("""module snes_top_inputs (
 input wire CLK_50M,clk_sys,RESET,OSD_STATUS,vblank,piano,
 input wire [6:0] USER_IN, output wire [6:0] USER_OUT,
 input wire [12:0] joy_usb_0,joy_usb_1,joy_usb_2,joy_usb_3,joy_usb_4,
 output wire [12:0] joy0,joy1,joy2,joy3,joy4,
 input wire [63:0] status, input wire [1:0] mouse_mode,
 input wire [24:0] ps2_mouse,
 input wire JOY_STRB,JOY1_CLK,JOY2_CLK,JOY1_P6,JOY2_P6,
 output wire [1:0] JOY1_DO_t,JOY2_DO,
 output wire [15:0] joystick1_rumble, output wire llapi_osd
);
""" + re.search(r"wire\s+joy_swap = .*?;", top).group(0) + "\n"
        + bridge_section(top).replace("wire llapi_osd;\n", "") + "\n"
        + native_instance(top, "port1") + "\n" + native_instance(top, "port2") + "\nendmodule\n")

    # Icarus does not parse the baseline unpacked-array assignment pattern.
    # Change only that declaration into four equivalent continuous assignments;
    # all baseline serializer, mouse, multitap and rumble logic remains original.
    old_io = baseline("rtl/ioport.sv")
    declaration = "wire [11:0] JOYSTICK[4] = '{JOYSTICK1,JOYSTICK2,JOYSTICK3,JOYSTICK4};"
    assert old_io.count(declaration) == 1
    reference = old_io.replace("module ioport", "module ioport_baseline", 1).replace(
        declaration, "wire [11:0] JOYSTICK[0:3];\n" + "\n".join(
            f"assign JOYSTICK[{n}] = JOYSTICK{n+1};" for n in range(4)), 1)
    reference_file = output / "ioport_baseline.sv"
    reference_file.write_text(reference)

    cases = [("profiles", "tb_profiles", [], []),
             ("native_ioport", "tb_ioport_ntt", [], [str(reference_file)])]
    cases += [(f"mailbox_{width}_{half}", "tb_snapshot_cdc",
               [f"-Ptb_snapshot_cdc.WIDTH={width}", f"-Ptb_snapshot_cdc.DEST_HALF={half}"], [])
              for width, half in ((1, 7), (41, 7), (41, 31))]
    cases.append(("serial_wrapper", "tb_serial_wrapper", [],
                  [str(harness), "llapi/tests/llapi_test_peer.sv"]))
    cases += [(f"llapi12_port_ack{ack}", "tb_llapi12_port",
               [f"-Ptb_llapi12_port.EXTENDED_ACK={ack}"], ["llapi/tests/llapi_test_peer.sv"])
              for ack in (0, 1)]
    for name, test_top, parameters, extra in cases:
        executable = output / (name + ".vvp")
        run(name + "_compile", [compiler, "-g2012", "-s", test_top, *parameters,
                               "-o", str(executable), *RTL,
                               f"llapi/tests/{test_top}.sv", *extra])
        log = run(name, [str(vvp), str(executable)])
        if "PASS " not in log:
            raise SystemExit(f"{name} did not reach its non-vacuous PASS checkpoint")
        results.append({"case": name, "passed": True, "result": log.splitlines()[0]})
        print(log.splitlines()[0], flush=True)

    log = run("cdc_inventory", ["tclsh", "llapi/tests/test_cdc_constraints.tcl", "rtl/llapi_cdc.sdc"])
    results.append({"case": "cdc_inventory", "passed": True, "result": log})

    old_top = baseline("SNES.sv")
    menu = '\t"P2O[54],LLAPI Peripheral,SNES pad,NTT keypad;",\n'
    assert top.count(menu) == 1 and "status[54]" not in old_top
    # Check that all changes outside the authorized input integration are absent.
    def unaffected(source):
        for port in ("port1", "port2"):
            source = source.replace(native_instance(source, port), "CONTROLLER_PORT")
        source = source.replace(bridge_section(source), "LLAPI_BRIDGE\n")
        source = source.replace(menu, "")
        source = re.sub(r"^//LLAPI:.*$", "//LLAPI source selection", source, count=1, flags=re.M)
        return source.replace("wire [11:0] joy_usb_", "wire [12:0] joy_usb_")
    assert unaffected(top) == unaffected(old_top), "Unrelated core/menu/clock/top behavior changed"
    for n in range(5):
        assert f".joystick_{n}(joy_usb_{n})" in top
    assert ".usb0(joy_usb_0), .usb1(joy_usb_1)" in top
    assert ".joystick0(joy0), .joystick1(joy1)" in top
    assert ".keypad0(llapi_keypad0), .keypad1(llapi_keypad1)" in top
    io = (root / "rtl/ioport.sv").read_text()
    assert io[io.index("// Rumble Support"):] == old_io[old_io.index("// Rumble Support"):]
    driver = root / RTL[0]
    assert hashlib.sha256(driver.read_bytes()).hexdigest() == "e25b23648bab350b452ddf95bc0c02bc0d53407a7751d3ca95de125f6c5de88a", "Noncanonical Enhanced1.2 engine"
    assert hashlib.sha256((root / RTL[1]).read_bytes()).hexdigest() == "c049811ae75104598d4872e109aef84447cbd41024aec600795968194fb48e75", "Unexpected controller adapter change"
    assert not (root / "rtl/llapi.sv").exists(), "Legacy driver must not shadow Enhanced1.2"
    bridge = (root / "rtl/snes_llapi_bridge.sv").read_text()
    assert "llapi_controller_port #(.EXTENDED_POLL_ACK(p == 0)) driver" in bridge
    # Only the obsolete direct source assignment is removed from the QSF.
    old_qsf = subprocess.check_output(["git", "show", MIGRATION_BASE + ":SNES.qsf"], cwd=root, text=True)
    expected_qsf = old_qsf.replace("set_global_assignment -name SYSTEMVERILOG_FILE rtl/llapi.sv\n", "")
    assert (root / "SNES.qsf").read_text() == expected_qsf, "Unrelated QSF setting changed"
    for config in list(root.rglob("*.qsf")) + list(root.rglob("*.qip")):
        assert not re.search(r"SYSTEMVERILOG_FILE\s+rtl/llapi\.sv", config.read_text()), str(config)
    for path in ("SNES.sdc", "sys/sys_top.sdc", "rtl/pll.v"):
        assert (root / path).read_text() == baseline(path), f"Original clock/timing file changed: {path}"
    qip = (root / "files.qip").read_text()
    assert all(path in qip for path in RTL)
    assert "SDC_FILE rtl/llapi_cdc.sdc" in qip
    results.append({"case": "top_contracts_and_preserved_logic", "passed": True,
                    "baseline_mouse_rumble_sha256": hashlib.sha256(old_io[old_io.index("// Rumble Support"):].encode()).hexdigest()})
    paths = [*RTL, "SNES.sv", "SNES.qsf", "files.qip", "rtl/llapi_cdc.sdc",
             "llapi/tests/tb_llapi12_port.sv", "llapi/tests/llapi_test_peer.sv"]
    summary = {"driver_version": "1.2", "driver_path": RTL[0],
               "migration_base": MIGRATION_BASE, "accepted_for_functional_review": True, "base": BASE, "tests": results,
               "quartus_compiled": False, "full_top_elaborated": False,
               "actual_top_controller_statements_simulated": True,
               "physical_cdc_verified": False, "hardware_tested": False,
               "sources_sha256": {path: hashlib.sha256((root / path).read_bytes()).hexdigest()
                                  for path in paths}}
    (output / "VALIDATION.json").write_text(json.dumps(summary, indent=2) + "\n")
    print(f"PASS {len(results)} checks/suites; reports: {output}")


if __name__ == "__main__":
    main()
