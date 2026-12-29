# WOWCube Mac Installer

[![Tests](https://github.com/jeffcaldwellca/wowcube-mac-installer/actions/workflows/test.yml/badge.svg)](https://github.com/jeffcaldwellca/wowcube-mac-installer/actions/workflows/test.yml)
[![Release](https://img.shields.io/github/v/release/jeffcaldwellca/wowcube-mac-installer)](https://github.com/jeffcaldwellca/wowcube-mac-installer/releases)
[![Licence: MIT](https://img.shields.io/badge/licence-MIT-blue)](#licence)

**Put your own games on a WOWCube straight from your Mac, over Bluetooth.** No phone, no QR code, no upload to a server.

```console
$ ./cube-install my_game.oct
app: My Game, 18134916 bytes
connecting to My WOWCube
connected: channel 6, 889 B packets
sending: keep the cube awake and close
Upload complete: 18134916 bytes in 388.54s (45.6 KB/s)
INSTALLED: the cube confirmed the whole file. If it is not in the menu, restart the cube.
```

It is made for people who write games for the WOWCube on a Mac: change something, build, and try it on the cube a few minutes later.
It works for any `.oct` file, whatever made it.

**It needs a cube with OctaviOS**, such as the Rubik's Founders Edition. Older cubes with CubiOS can't run `.oct` apps.

> **Unofficial and experimental.** Not made or endorsed by the makers of WOWCube. So far it has been used on one Mac (Apple silicon,
> macOS 26.5) with one cube (OctaviOS, simulator kit 1.2), for apps from 6 to 18 MB. Intel Macs and other cubes are untested. Use it at
> your own risk, and please [say how it went](https://github.com/jeffcaldwellca/wowcube-mac-installer/issues/new/choose) on yours.

[Setup](#setup) | [Install an app](#install-an-app) | [If it does not work](#if-it-does-not-work) | [Building the game itself](#building-the-game-itself) | [How it works](#how-it-works) | [Contributing](CONTRIBUTING.md)

## What you need

- a Mac with Bluetooth and the Xcode command line tools (`xcode-select --install`)
- [Docker Desktop](https://www.docker.com/products/docker-desktop), running
- WowCube's own kit, [wowcube-create](https://github.com/wowcube/wowcube-create). It contains the program that talks to the cube;
  this project does not include it.

## Setup

**1. Download** this project, and WowCube's kit into it:

```bash
git clone https://github.com/jeffcaldwellca/wowcube-mac-installer
cd wowcube-mac-installer
git clone https://github.com/wowcube/wowcube-create
```

If you already have the kit, skip the last line and use `--kit <folder>` or `export WOWCUBE_KIT=<folder>`.

**2. Pair the cube** once: wake it, open System Settings > Bluetooth and connect it. If it is not listed by name:

```bash
./cube-install --scan
./cube-install --pair AA:BB:CC:DD:EE:FF
```

## Install an app

```bash
./cube-install my_game.oct
```

Keep the cube awake and close to the Mac, and close the WOWCube app on your phone. The first run takes longer, because it builds a small
Docker image. The transfer runs at about 35-45 KB/s: 1 MB takes about half a minute, 18 MB 6 to 9 minutes.

`INSTALLED` means that the cube confirmed the whole file. If the app is not in the menu, restart the cube.
An app replaces the one on the cube that has the same `APP_GUID1` (in the game's `app_metadata.h`), so give every new game its own.
With several paired cubes, choose one: `--cube AA:BB:CC:DD:EE:FF` (`--list` shows them).

For scripts, the exit code is 0 if the app was installed, 1 for a setup problem or a bad file, 2 if the transfer failed, and 3 if there was
no connection to the cube.

## If it does not work

| Message | Try |
|---|---|
| no connection to the cube | Wake the cube, move it closer, close the phone app, run it again. It may also be busy optimizing its storage: let it finish. |
| serial channel refused | Restart the cube. |
| no paired cube | Pair it (see Setup). macOS may ask whether your terminal may use Bluetooth: allow it in System Settings > Privacy & Security > Bluetooth. |
| not a complete WOWCube app | The file is damaged, or not an `.oct` file. Build it again. |
| the cube refused | The cube said no before anything was sent (`-2045` or `-2046` in the log). It is tried three times by itself. If the cube says that it is optimizing its storage, wait until that is done, then run it again. Otherwise go to the cube's main menu or restart it. |
| not installed | The transfer broke off. Run it again; the logs are in `build/`. |
| has the kit changed? | WowCube changed its kit and this project needs an update. |

Still stuck? [Open an issue](https://github.com/jeffcaldwellca/wowcube-mac-installer/issues/new/choose). The form asks for what is needed.

Removing apps is not possible from here; use the WOWCube app on your phone.

## Building the game itself

That is the job of WowCube's kit: its README shows how to make a game, and its `scripts/build_device.sh` ends with the `.oct` file.
Two things about the kit (as of simulator 1.2) that are different on a Mac:

- `build_device.sh` can fail with "was not rewritten by this build" although all went well. The bash that comes with macOS compares file times
  only to the second, and a quick build finishes within the same one. Change line 107 of your copy to
  `! [ "$stamp" -nt "$OUT" ] || fail ...`.
- `tools/sim/stop.sh` does not work with the `sed` of macOS. End a hidden simulator by its process id, which is in `run_info.json`.

## How it works

WowCube's kit contains an uploader for Linux, `spptest`. It needs Linux's Bluetooth, which Docker on a Mac does not have.

```
cube-install
  ├─ Docker: spptest + btshim.c     its Bluetooth sockets become TCP connections
  │            │ TCP
  └─ Mac:    bridge.swift ── Bluetooth serial (RFCOMM) ── cube
```

`bridge.swift` only passes bytes on. The uploader does everything the cube sees, unchanged.

**Safety.** Only the uploader's option for apps (`--software`) is used, never those for firmware. An app file is checked (type, size,
checksum) before anything is sent, and the uploader is checked against the kit's own manifest. It runs in a container without extra rights.
The bridge listens only on this Mac (127.0.0.1), and only for a client that knows a secret made for this one transfer.

## Tests

`test/run.sh` checks options, damaged files, and refused and broken transfers, with stand-ins for Docker and the cube. It takes half a
minute and also runs on GitHub. With a project from the kit it also sends an app to WowCube's simulator:
`test/run.sh <project folder> <app_name> <app.oct>`. Build that project for the simulator first (the kit's `tools/sim/build_game.sh`), and have Docker
running. Take an app under 3 MB: the simulated cube is only on for 75 seconds. Neither needs a cube.

## Licence

Copyright (c) 2026 Jeff Caldwell. [MIT](LICENSE): use it in anything you like, if you keep the copyright notice.

One file is different: `src/btshim.c` is under [GPL-2.0-or-later](LICENSES/GPL-2.0-or-later.txt), like the Linux Bluetooth library (BlueZ) whose
headers it is built with. None of this covers WowCube's kit, or changes anything for the games you install.
