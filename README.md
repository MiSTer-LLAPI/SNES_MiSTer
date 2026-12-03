# [Super Nintendo Entertainment System](https://en.wikipedia.org/wiki/Super_Nintendo_Entertainment_System) for [MiSTer Platform](https://github.com/MiSTer-devel/Main_MiSTer/wiki)

Written by [srg320](https://github.com/srg320)

## Installing
copy \*.rbf to root of SD card. Put some ROMs (\*.SFC, \*.SMC, \*.BIN) into SNES folder

## Features
* Cycle accurate SNES replica.
* Supports LoROM, HiROM, ExHiROM.
* Supports additional chips: DSP-1/2/3/4, ST010, CX4, SDD1, SuperFX(GSU-1/2), SA1, OBC1, SPC7110, S-RTC, Sufami Turbo.
* MSU-1 Support
* Cheat engine.
* Save/Load Backup RAM.
* Supports mouse.
* Light gun support via Wiimote, mouse or analog stick.
* [SuperFX Turbo and CPU Turbo.](https://github.com/MiSTer-devel/SNES_MiSTer/blob/master/SNES_Turbo.md)
* LLAPI support, for use with BlisSTer

### LLAPI controller profiles

The source implementation adds explicit Jaguar, Coleco, Super Action,
Intellivision, Atari 5200, Atari keypad, SNES NTT and Atari 7800 profiles, with
USB complements from the same player. **Input Options → LLAPI Peripheral**
selects the ordinary SNES pad (default) or the optional native NTT keypad.
Mouse and multitap retain priority. See
[controller mappings, validation and remaining hardware acceptance](llapi/CONTROLLER_PROFILES.md).
The new path has functional simulation coverage; a Quartus build, fitted timing
review and physical controller tests remain pending.

### BSX BIOS
Place bsx_bios.rom in game's folder.
