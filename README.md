# mac-utils

A collection of small, dependency-free macOS utilities. Each lives in its own
folder with its own build instructions and README.

## Contents

### [mac-ping](mac-ping/)

A menu-bar app that shows internet ping latency **and** scans your local
network for active devices — IP, MAC, vendor (from the MAC OUI), reverse-DNS
hostname, Bonjour/mDNS name, advertised services (AirPlay, HomeKit, Cast,
printers, …), and per-device ping. Single-file Swift, built with `swiftc`.

```sh
cd mac-ping
swiftc main.swift -o MacPing.app/Contents/MacOS/MacPing -framework CoreWLAN
open MacPing.app
```

See [mac-ping/README.md](mac-ping/README.md).

### [slow-quit-apps](slow-quit-apps/)

A menu-bar app that prevents accidental app quits by requiring a long-press on
⌘Q. Swift Package Manager project.

```sh
cd slow-quit-apps
./build.sh        # or: swift build
```

See [slow-quit-apps/README.md](slow-quit-apps/README.md). MIT licensed — see
[slow-quit-apps/LICENSE](slow-quit-apps/LICENSE).

## Layout

```
mac-utils/
├── mac-ping/           # menu-bar ping + LAN device scanner
└── slow-quit-apps/     # long-press ⌘Q to quit (MIT)
```
