# Enhanced LLAPI 1.2 controller profiles and optional SNES NTT keypad

This change extends the SNES LLAPI fork at base
`a922e326af44459ce9e766fcdecda12f3f0a1939`. It provides explicit mappings for
the eight documented physical controller types below, same-player USB
complements, coherent report delivery between clocks, and an optional native
32-bit NTT controller response.

This Enhanced1.2 revision builds on the previously published profile source
`b6c987d8ddee81c3188d8ec08baf7f9cd0b07f9f`. Profile maps, native NTT behavior,
USB ownership and CDC constraints are retained. The transport migration is
explained below. Each workflow run records its actual compiler, RBF and timing
results in `BUILD.json`; functional simulations do not establish physical CDC
acceptance or real controller/game behavior. Existing platform clocks and
timing exceptions remain unchanged.

## Choosing the emulated peripheral

In **Input Options → LLAPI Peripheral**, choose:

- **SNES pad**, the default (`status[54] = 0`): ordinary 16-bit controller
  response. The numeric keypad does not become gamepad, menu or system buttons.
- **NTT keypad**: a valid LLAPI controller with one of the seven keypad profiles
  supplies the SNES NTT 32-bit response. The Atari 7800 profile, ordinary SNES
  ID27 and other generic controllers remain normal SNES pads.

This option chooses what the emulated SNES sees. Physical LLAPI controller
identification and the corresponding input map remain automatic. Connecting an
NTT controller alone does not switch the selected peripheral setting. A game
must understand the NTT peripheral to use its keypad. Standard pad mode is
retained for software that expects the ordinary SNES identification.

Mouse input takes priority. A port with multitap enabled retains its existing
multitap protocol, without the NTT extension; USB players 3–5 remain ordinary
pads. The existing lightgun and Miracle Piano paths are retained. The NTT option
does **not** implement a modem, communication service or network functionality.

## Physical controller maps

Controller identities come from the manufacturer's [DeviceBuddy API][ids].
Raw button numbers below are **zero-based**: `raw0` corresponds to HID1 in the
manufacturer's [version 3 & 4 mapping table][table]. The direction HAT is the
driver's `LLAPI_BUTTONS[27:24]`, in Up, Down, Left, Right order from high to low.

The target pad layout in this core is `R,L,D,U,A,B,X,Y,L,R,Select,Start`, from
bit 0 through bit 11. USB bit 12 remains the core's existing SaveState control.

| Physical controller | ID | SNES A | SNES B | SNES X | SNES Y | L / R | Select / Start | Directions |
|---|---:|---|---|---|---|---|---|---|
| Coleco | 1 | right / raw1 | left / raw0 | USB | USB | USB | USB | HAT |
| Coleco Super Action | 34 | red / raw1 | yellow / raw0 | blue / raw3 | purple / raw2 | USB | USB | HAT |
| Jaguar | 11 | A / raw7 | B / raw1 | USB | C / raw0 | USB | Option / raw4; Pause / raw5 | HAT |
| SNES NTT Data | 47 | A / raw1 | B / raw0 | X / raw3 | Y / raw2 | raw6 / raw7 | raw4 / raw5 | HAT |
| Atari 5200 | 6 | bottom / raw1 | top / raw0 | USB | USB | USB | USB / Start raw4 | X/Y |
| Intellivision | 14 | top / raw1 | bottom-left / raw0 | USB | bottom-right / raw2 | USB | USB | X/Y |
| Atari keypad | 43 | USB | USB | USB | USB | USB | USB | USB |
| Atari 7800 | 4 | second / raw1 | first / raw0 | USB | USB | USB | USB | HAT |

For 5200 and Intellivision, unsigned X and Y are `analog[7:0]` and
`analog[15:8]`. Values below 50 assert Left/Up and values above 200 assert
Right/Down. Values 50–200 are neutral. These explicit conversions use the
pre-existing driver's thresholds; they do not depend on its optional analog
mode ever becoming active. These two types have no POV in the manufacturer's
table, so their directions come exclusively from X/Y. A residual or conflicting
HAT byte is ignored, including HAT0 with centered axes.
This is a digital SNES target, so it does not preserve analog resolution or the
Intellivision disc's sixteen positions. Physical axis orientation and firmware
behavior still require controller testing.

The 5200's raw2 Reset and raw5 Pause do not reset or pause the emulated system.
Its documented raw4 Start supplies SNES Start. SAC rotary/spinner input is not
implemented. No number key is an alias for Start, Select, SaveState, reset,
autofire or OSD in these eight explicit profiles.

Ordinary SNES ID27 and all other previously accepted generic identities retain
the old raw0–7 pad mapping. IDs 3 and 8 retain the previous Saturn-style mapping:
Select raw6, L raw8, R raw9 or raw7, and the original face-button/Start/HAT
positions. Thus raw8/raw9 remain action buttons for those legacy types; they
are not being reclassified as numeric keys. ID0 and searching ID255 retain the
SNES fork's absent-controller policy. Famicom NTT ID71 is not SNES NTT ID47 and
is not claimed as an explicit NTT profile here.

## USB complements and player allocation

Physical LLAPI port1 combines with USB player1, and physical port2 with USB
player2. Each physical profile owns only the functions it actually supplies.
USB supplies the remaining functions for the **same** player. A released
LLAPI-owned button stays released, even if its USB counterpart is held. When
the LLAPI report is invalid or absent, the full USB pad is used.

This fixes the former all-zero USB fallback and removes player compaction:
connecting only physical port2 no longer makes it player1, and connecting an
LLAPI pad no longer shifts USB players 3–5 into different slots. The existing
Swap Joysticks setting is applied afterwards to the composed pad, keypad and
keypad capability together. The original USB analog, mouse and gun signals
are not rerouted by this change.

The wrapper's USB input words are now thirteen bits, matching the existing
thirteen-bit `joy0`…`joy4` words. This restores the existing USB SaveState bit
that the fork's twelve-bit input declarations had discarded. No LLAPI input
produces that extra bit.

The LLAPI OSD shortcut is **Down + Start + B**, evaluated from the physical
profile's own controls and a valid complete report. USB complements do not
participate. For Jaguar this means Down+Pause+B; for 5200 it means
Down+Start+top button. Profiles without a physical Start have no LLAPI chord.
Ordinary SNES, NTT and the retained generic/Saturn maps keep the historical
Down+raw5+raw0 combination. In particular, Jaguar's old raw0/C shortcut is
replaced by the explicit B action. USB/keyboard OSD handling is unchanged.

## Keypad contract and native NTT response

The seven keypad controllers share the following numeric contract in rows 75–81
of the manufacturer's table. Atari 7800 has no keypad.

| Physical key | LLAPI raw bit | Keypad word bit | NTT serial position, zero-based |
|---|---:|---:|---:|
| 0 / Atari key11 | 18 | 0 | 16 |
| 1–9 | 8–16 | 1–9 | 17–25 |
| `*` / Intellivision Clear / Atari key10 | 17 | 10 | 26 |
| `#` / Intellivision Enter / Atari key12 | 19 | 11 | 27 |
| NTT `.` | 20 | 12 | 28 |
| NTT C | 21 | 13 | 29 |
| NTT End communication | 23 | 14 | 31 |

The last three keys are accepted only from ID47. Other keypad profiles supply
their twelve common keys and leave these extra NTT positions released. Raw22
is unused and is not confused with the native reserved position. USB pad
buttons do not fill missing keypad keys.

The 32-bit serial layout follows the original [nocash hardware reference][nocash],
cross-checked with the original [DaemonBite NTT reader][daemonbite] and the
[MesenCE NTT implementation][mesen]. DaemonBite independently reads 32 bits and
tests the NTT signature. The older nocash text leaves the reserved bit and
post-frame padding uncertain; MesenCE explicitly fixes those values. No source
code from those projects is copied into the serializer.

| Serial positions | Active-high interpretation before wire inversion |
|---|---|
| 0–11 | B, Y, Select, Start, Up, Down, Left, Right, A, X, L, R |
| 12–15 | NTT identification `0,1,0,0`; ordinary pad uses `0,0,0,0` |
| 16–29 | 0–9, `*`, `#`, `.`, C |
| 30 | Reserved0, independent of all raw buttons |
| 31 | End communication |
| 32 and later | Padding1 |

Buttons are active-low on the emulated physical data line, as in the original
core. In normal pad mode the first 16 bits and subsequent zero wire padding
remain unchanged. The optional NTT mode changes the identification and extends
the latched response to 32 bits. Pad, keypad and peripheral mode are sampled at
the same native latch; changing them during a frame does not splice data into
that response. A released or disconnected controller is reflected in the next
native latch after its coherent release reaches the core clock domain.

The native `ioport` register for the first serial line is widened from 16 to 32
bits. The existing second multitap line, mouse and rumble logic are unchanged.
The original unpacked-array initializer is expressed as four equivalent
continuous assignments so the actual module can be tested by Icarus. Port1's
unused multitap/pad inputs are explicitly tied to zero.

## Report lifetime and clock crossing

This revision compiles the unchanged **Enhanced LLAPI 1.2** transport in
`llapi/rtl/llapi_protocol.sv`, SHA-256
`e25b23648bab350b452ddf95bc0c02bc0d53407a7751d3ca95de125f6c5de88a`.
The shared `llapi/rtl/llapi_controller_port.sv` adapter connects each physical
port to the existing profile and mailbox integration. The former `rtl/llapi.sv`
is removed from this branch and every compiled source list, so this is a real
transport upgrade. The earlier `feature/llapi-controller-profiles` branch and
its previously published RBF remain available separately.

The adapter disables automatic mode queries, mode writes and auxiliary/raw
commands. Immediate repoll is enabled; extended poll acknowledgement is enabled
only for physical port1, matching the native Enhanced1.2 reference. This
migration does not add controller rumble or other command UI.

Identity, all 24 raw buttons and all 72 analog/HAT bits commit together after a
complete requested thirteen-byte status report. `LLAPI_VALID` describes that
last complete snapshot, and `LLAPI_UPDATE` marks a publication or link fault.
While the next report is incomplete, the last complete report remains coherent.
No partial report is published; an aborted receive is eventually released by
the receive watchdog. Timeouts, rejected identities, disable and reset also
release ownership. IDs0, 0xf1, 0xfe and 0xff are rejected by Enhanced1.2.
Unsolicited traffic cannot publish a replacement report; a collision with an
active immediate repoll may instead invalidate the link and restore USB.

The adapter preserves the cores' strict HAT convention: only full-byte values
0–7 produce normalized directions, and values8–255 are neutral. Raw buttons and
all analog bytes remain unchanged. This check is outside the canonical engine.

Each 50 MHz decoder produces a 41-bit sample containing the pad, ownership mask,
keypad, keypad capability and OSD request. A four-phase request/acknowledge
mailbox transfers that sample to `clk_sys`. A queued validity loss is delivered
before a subsequent reconnect, including when a transfer is busy or the
destination clock is temporarily stopped. The newest pending sample may
replace an intermediate one. USB composition then happens within `clk_sys`.
Reset assertion is asynchronous and release is synchronized independently for
each clock; the driver's ENABLE uses the synchronized source reset. USER I/O
pins 3 and 6 are explicitly released.

`rtl/llapi_cdc.sdc` adds exact, fail-closed register inventory checks and 88
physical net-delay bounds of 8 ns across the two mailboxes. It does not add broad
false paths, asynchronous clock groups or multicycle exceptions. The existing
platform exclusive clock groups and PLL configuration are preserved. QIP
assignments preserve the mailbox state and prevent its retiming/duplication;
all 41 payload bits are consumed by this integration.

These net bounds are not proof of total fitted path delay, setup/hold margin,
metastability performance or board operation. A full Quartus build and
all-corner physical CDC review are still required before acceptance for a
regular release.

## Reproducible validation

Requirements: Python 3, Icarus Verilog with SystemVerilog 2012 support, its `vvp`
runtime and Tcl. Run from this repository:

```sh
python3 llapi/tests/run_tests.py --iverilog /path/to/iverilog --output /tmp/snes-llapi-validation
```

The runner writes compiler/simulation logs and `VALIDATION.json` with source
hashes. It exercises:

- All eight explicit maps, SNES27, both retained Saturn mappings and another
  generic type: every raw bit, all values of both relevant axes, all keys,
  ownership and OSD. The current suite performs 6560 checks, including residual
  and conflicting HAT data on the two X/Y-only profiles.
- The actual `ioport`: every NTT key, signature, reserved bit, 40 serial positions,
  mid-frame input/mode changes, default 16-bit mode and mouse/multitap priority.
  It also compares 62548 clock cycles against the base module for pad, mouse,
  multitap and rumble behavior. Only the baseline's unsupported array
  initializer syntax is normalized in the temporary comparison copy.
- The actual controller integration statements from `SNES.sv`, extracted
  verbatim into a harness, with two pin-level synthetic Bliss-Box peers. These
  exercise complete reports, all eight profiles, P1/P2, USB ownership and
  multitap-player retention, swap of pad+keypad, native serial output,
  ID0/255, generic pads, atomic reports, partial-frame retention and watchdog
  release, timeout and OSD reconnect. Logs record the actual report and atomic
  sample counts, including 1,200 native serial-bit checks, X/Y versus residual
  HAT and live USB/SaveState changes while LLAPI reports remain stable.
- The production mailbox at two clock ratios and widths 1/41, including a
  stopped destination clock, update coalescing and release-before-reconnect.
- Exact CDC constraint selection, including negative missing/duplicate/ambiguous
  inventory cases. This uses a Tcl inventory fixture, not a fitted netlist.
- Preservation of all unrelated top-level/menu/clock logic, platform SDCs, PLL
  source and mouse/rumble source; canonical Enhanced1.2 SHA-256 and exact
  selection of the engine and adapter in the compiled project.

The complete VHDL/vendor-IP core is not elaborated by these simulations. Full
Quartus compilation, report interpretation, physical controller capture and
hardware game testing remain pending. No new RBF is produced by this runner.

The shared Enhanced1.2 port bench runs for both physical ACK policies. It
exchanges actual wire packets and checks strict HAT0–7/16/255 handling,
nonconsecutive receive-start highs followed by valid reception, immediate
repoll, invalid/error IDs, truncation without publication, watchdog release,
recovery, extended/bounded poll ACK and disable/re-enable behavior. The peer
never forces production registers. Results are included in `VALIDATION.json`.

## Primary-source provenance

- [DeviceBuddy controller identifiers][ids], revision
  `ebebde02951e61784d5d69d52e54f45d07fdb6ca`.
- [Bliss-Box global mapping table][table], CSV export inspected 2026-12-03.
  Row 50 identifies version 3 & 4, row 51 names HID1–24, rows 75–81 contain the seven
  keypad controllers. NTT dot/C/End appear in columns AC/AD/AF, corresponding
  to raw20/21/23. Inspected CSV SHA-256:
  `c1e6dc6fca384ba41778ec0550f4cdb50709c3a15bf334048b74dc4532295a20`.
  The spreadsheet is mutable; the digest records the inspected snapshot.
- [nocash fullsnes.txt][nocash], repository revision
  `67090afb265f12c42207721d219e848c86ec74b0`, NTT Data Controller Pad section.
- [DaemonBite original NTT reader][daemonbite], revision
  `362c9d136da174a80986112d689689c5c73bc6c8`.
- [MesenCE original NTT emulation][mesen], revision
  `775651628f7c7339f22200746d80114ca6ba0deb`.

[ids]: https://github.com/ulao/DeviceBuddy/blob/ebebde02951e61784d5d69d52e54f45d07fdb6ca/bliss_box_api.js
[table]: https://docs.google.com/spreadsheets/d/1Bk3j5kaKfV1tOfzCq3GLKFsff027RdmwOuSfBLM3Ims/export?format=csv
[nocash]: https://github.com/problemkaputt/problemkaputt.github.io/blob/67090afb265f12c42207721d219e848c86ec74b0/fullsnes.txt
[daemonbite]: https://github.com/MickGyver/DaemonBite-Retro-Controllers-USB/blob/362c9d136da174a80986112d689689c5c73bc6c8/SNESNTTControllersUSB/SNESNTTControllersUSB.ino
[mesen]: https://github.com/nesdev-org/MesenCE/blob/775651628f7c7339f22200746d80114ca6ba0deb/Core/SNES/Input/SnesNttDataKeypad.cpp

## Experimental compilation workflow

The `feature/llapi12-controller-profiles` branch has a workflow that runs the
functional regression first, then compiles the explicit `SNES` revision
in a digest-pinned Quartus container. To reproduce the compile locally:

```sh
python3 llapi/build_candidate.py --revision SNES --output /tmp/SNES-llapi-build
```

Use a new empty output directory and a clean committed source tree. The helper
rejects a missing or modified canonical Enhanced1.2 transport before compiling.
It records driver version `1.2`, the exact driver hash and path, source
commit/tree, hashes of all tracked inputs, original compiler
reports, generated build ID, and any newly generated RBF. A fresh RBF is retained
even if compilation or timing later fails; stale or empty files are never accepted.
The workflow uploads this evidence on failure as well as success.

`compile_and_timing_passed` requires a successful compiler result, a fresh RBF
and finite, nonnegative setup, hold, recovery, removal and minimum-pulse-width
slack in every reported row. It does **not** establish full-path CDC acceptance:
`physical_cdc_passed`, `candidate_accepted` and `stable_accepted` remain false
until the separate physical and hardware work is complete. These original
project clock/corner settings do not automatically cover every runtime mode.
The workflow does not publish to Update All or replace a stable core.

The build-evidence regression can be run with:

```sh
python3 -m unittest discover -s llapi/tests -p test_build_gates.py -v
```
