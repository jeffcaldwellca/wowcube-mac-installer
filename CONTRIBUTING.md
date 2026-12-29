# Contributing

Thank you for helping. This is a small project, and the most useful thing is simply to **try it on your Mac and cube and say how it went**,
also when it worked: so far it has only been used with one of each. There is a
[form for that](https://github.com/jeffcaldwellca/wowcube-mac-installer/issues/new/choose).

## Changing something

1. For anything bigger than a small fix, open an issue first, so that nobody works for nothing.
2. Run `test/run.sh`. It takes half a minute and needs no cube, no Docker and no kit. The same tests run on every pull request.
3. If you change how bytes travel (`src/bridge.swift`, `src/btshim.c`), also send an app to the simulated cube (see [Tests](README.md#tests)).
   Say in the pull request whether you tried it on a real cube.
4. A bug fix should come with a test that fails without it, if it can be tested without a cube.

It has to work with what macOS has: bash 3.2, the system's Python 3, Swift from the command line tools. Please no extra packages.

## Two firm rules

- **Nothing from WowCube's kit in this repository.** It has no licence that allows it. People download it themselves.
- **No firmware.** Only the uploader's option for apps is used, so that a mistake here stays away from the cube's own software.

Contributions are under the licence of the file they change: MIT, and GPL-2.0-or-later for `src/btshim.c`.
