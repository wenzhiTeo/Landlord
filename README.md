<div align="center">

# Landlord

**Know who's living on your ports.** A lightweight, 100% local macOS menu bar utility for inspecting, restarting, launching, and stopping local development servers.

[![Release](https://img.shields.io/github/v/release/wenzhiTeo/Landlord?style=flat-square&color=2563eb)](https://github.com/wenzhiTeo/Landlord/releases/latest)
[![CI](https://img.shields.io/github/actions/workflow/status/wenzhiTeo/Landlord/ci.yml?branch=main&style=flat-square&label=CI)](https://github.com/wenzhiTeo/Landlord/actions/workflows/ci.yml)
[![Platform](https://img.shields.io/badge/macOS-13%2B%20Universal-1a1d23?style=flat-square&logo=apple&logoColor=white)](#installation)
[![Swift](https://img.shields.io/badge/Swift-5.9%2B-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![Dependencies](https://img.shields.io/badge/dependencies-0-15803d?style=flat-square)](#security--privacy-model)
[![License](https://img.shields.io/github/license/wenzhiTeo/Landlord?style=flat-square)](LICENSE)

<br/>

<img src="docs/screenshots/hero-preview.png" alt="Landlord — Running Services & Saved Services Preview" width="880" />

</div>

---

## Why Landlord?

When `EADDRINUSE` hits, running `lsof` only tells you `node` or `python` and a PID — not which project, script, or folder owns that port. Landlord lives quietly in your macOS menu bar (`0%` idle CPU, zero background polling, zero outbound network connections) and gives you complete process provenance with one-click control:

- **Menu Bar Live Count**: Native SwiftUI `MenuBarExtra` (`LSUIElement = YES`, no Dock icon) displaying the active dev service count. Refreshes on demand whenever you open the menu (shows cached results immediately while updating in the background).
- **Full Provenance**:
  - Compact row: `:port` (single-line multi-port pills), project name (or Java `-jar` / main class), process name, uptime, and a **`LAN`** badge when bound to `*` / `0.0.0.0` / `[::]`.
  - Expanded drawer: full untruncated `ps -ww` command, parent process command (`pnpm dev`, `npm run dev`, `go run`, `uvicorn --reload`), working directory (CWD), PID/PGID, and clickable listening addresses (IPv4/IPv6 deduplicated).
- **Smart Dev Filtering**:
  - **Dev only** mode (default ON) focuses on developer runtimes (`node`, `bun`, `deno`, `python*`, `uvicorn`, `gunicorn`, `java`, `ruby`, `php`, `dotnet`, `air`, `go run`, and compiled binaries inside a detected project root) while hiding system daemons (`rapportd`, `ControlCenter`) and desktop apps.
  - Docker Desktop / OrbStack listeners are cleanly grouped under **Containers**.
  - Toggle **Dev only** off to view everything with **System & Apps** collapsed by default.
- **One-Click Actions**:
  - **Browser**: Open `http://localhost:<lowest-port>` in your default browser.
  - **Finder / Terminal**: Open the service CWD directly via native `NSWorkspace` (handles spaces & Unicode paths; supports Terminal, iTerm, Warp, Ghostty; zero AppleScript or Automation permission prompts).
  - **Copy**: Copy full launch command or CWD.
  - **Safe Stop (`SIGTERM`) & Force Kill (`SIGKILL`)**:
    - Re-verifies the PID still owns the expected port before signaling (PID reuse protection).
    - Uses safe process-group signaling (`killpg`) so `npm run dev`, `nodemon`, `uvicorn --reload`, and `go run` won't respawn workers — while strictly protecting interactive shells and IDE process groups.
    - Polls every `0.5s` for up to `3s`; if still listening, highlights the row in red and reveals **Force Kill** with inline confirmation.
- **One-Click Restart & Saved Services Tab**:
  - **Restart** running dev services directly (automatically prefers parent supervisor commands like `pnpm dev`, `go run`, or `uvicorn --reload`). The relaunch reuses the original process's exact arguments, environment (`PORT=4000 npm run dev` comes back on `:4000`) and the supervisor's own working directory, read in memory via `sysctl(KERN_PROCARGS2)`; when that can't be read it falls back to the `ps` command with an auto-discovered `nvm`/`pyenv`/`go`/`homebrew`/`.venv` `PATH`.
  - **Saved Tab**: Bookmark (`★`) any running service or configure custom services (name, CWD, command, expected port, optional `KEY=VALUE` env vars) for one-click **Start / Restart / Stop**, plus bounded **in-memory** startup output (max 80 lines / 16 KB, zero disk log files). A listener on the expected port only counts as the saved service when it runs inside that service's folder; anything else is shown as **Port in use** and is never stopped from the Saved tab.
- **Bilingual UI (EN / 中文)**: Defaults to **English**, with an instant one-click **`EN` / `中`** switcher in the header and Settings.

---

## Screenshots

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/running-overview.png" alt="Running Dev Services & Expanded Provenance" width="420" /><br/>
      <sub><b>Running Tab</b> — Full command, parent runner, CWD & multi-port pills</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/saved-services.png" alt="Saved Services & One-Click Launch" width="420" /><br/>
      <sub><b>Saved Tab</b> — Bookmark services for one-click Start, Restart & Stop</sub>
    </td>
  </tr>
  <tr>
    <td align="center" colspan="2">
      <img src="docs/screenshots/containers-and-zh.png" alt="Containers Grouping & Bilingual EN/ZH Switcher" width="420" /><br/>
      <sub><b>All Ports, Containers &amp; Bilingual UI (EN / 中文)</b> — Docker multi-port grouping, LAN badge &amp; collapsed System/Apps</sub>
    </td>
  </tr>
</table>

---

## Security & Privacy Model

Landlord is designed to be auditable in minutes:

- **Zero third-party dependencies**: Pure Swift 5.9+ and Apple SDKs (`SwiftUI`, `AppKit`, `Foundation`, `Darwin`).
- **Zero network activity**: No `URLSession`, `Network.framework`, `CFNetwork`, sockets, tunnels (`cloudflared`/`ngrok`), analytics, crash reporting, or auto-updaters.
- **Strict command whitelist for scanning**: Read-only discovery exclusively invokes `/usr/sbin/lsof` and `/bin/ps` via absolute paths (no `PATH` lookup, no `sh -c`).
- **User-scoped only**: Never requests `root`, never installs a privileged helper, never prompts for Accessibility, Automation, or Full Disk Access permissions.
- **Restart reads only what it replays**: the arguments and environment of the process being restarted (your own UID only) are read via `sysctl(KERN_PROCARGS2)` at the moment you click Restart, passed to the new process, and never stored (Saved Services bookmarks don't capture environment variables).
- **No log files**: Settings and Saved Services are stored exclusively in macOS `UserDefaults`.

Run `./scripts/compliance-check.sh` (or `make audit`) to automatically verify both source code and `otool -L` binary linkage.

---

## Requirements

- macOS 13.0 (Ventura) or later
- Xcode 15+ or Swift 5.9+ toolchain (only needed if building from source)

---

## Installation

### Option 1: Download Prebuilt App (GitHub Releases)

1. Download the latest `Landlord-vX.Y.Z-macos-universal.dmg` (or `.zip`) from the [Releases](https://github.com/wenzhiTeo/Landlord/releases/latest) page (supports both Apple Silicon and Intel Macs on macOS 13+).
2. Drag `Landlord.app` into `/Applications`.
3. Since releases are ad-hoc signed without a paid Apple Developer ID, clear the macOS quarantine attribute once on first launch:
   ```bash
   xattr -dr com.apple.quarantine /Applications/Landlord.app
   ```

### Option 2: Build from Source (No Gatekeeper Prompt)

```bash
# Build Release app bundle (build/Landlord.app)
make app

# Launch directly
open ./build/Landlord.app

# Build, install to /Applications/Landlord.app, and launch
make install

# Build Universal binary + DMG/ZIP/SHA256 release artifacts locally
make release

# Run unit tests
make test

# Run compliance & binary linkage audit
make audit

# Run live OS end-to-end tests (spawns temporary local Python/Node/uvicorn/Go servers)
LANDLORD_RUN_LIVE_E2E=1 swift test
```

You can also open `Package.swift` directly in Xcode.

### Publishing a New Release

Tag and push a version to trigger the automated GitHub Actions Release workflow (unit tests → Universal build → compliance audit → DMG/ZIP + SHA256 publish):

```bash
git tag v1.0.1
git push origin v1.0.1
```

---

## Project Layout

```text
Landlord/
├── Package.swift                             # Swift 5.9+, zero external dependencies
├── Makefile                                  # test / build / app / release / install / audit
├── Resources/
│   └── Info.plist                            # LSUIElement=true, App Sandbox off
├── docs/
│   └── screenshots/                          # Retina UI previews for README
├── Sources/
│   ├── LandlordCore/                        # Pure data & process engine (unit-testable)
│   │   ├── Models.swift                      # PortService, ListeningEndpoint, ScanSnapshot
│   │   ├── Formatters.swift                  # etime parser, Java -jar/main-class extractor
│   │   ├── Preferences.swift                 # UserDefaults preferences (language, terminal, theme)
│   │   ├── SystemCommandRunner.swift         # Strict /usr/sbin/lsof & /bin/ps runner
│   │   ├── LsofParser.swift                  # -F pcnt & cwd parser, IPv4/IPv6 dedup
│   │   ├── PsParser.swift                    # ps -ww untruncated command & tree parser
│   │   ├── ProjectResolver.swift             # Project root discovery (.git, package.json, go.mod, ...)
│   │   ├── ServiceClassifier.swift           # Dev / Container / System & App classifier
│   │   ├── PortScanner.swift                 # Async batch collector + parent command lookup
│   │   ├── ProcessTerminator.swift           # PID reuse guard, safe killpg, SIGTERM->SIGKILL
│   │   ├── RestartCommandResolver.swift      # Smart restart command inference + exact launch plan
│   │   ├── ProcessLaunchContext.swift        # KERN_PROCARGS2 argv/env reader, shell quoting
│   │   ├── SavedService.swift                # Saved service profiles & live matching
│   │   └── ServiceLauncher.swift             # Detached launcher + in-memory output ring buffer
│   └── Landlord/                            # Native SwiftUI MenuBarExtra app
│       ├── LandlordApp.swift
│       ├── LandlordViewModel.swift
│       ├── MenuBarPopoverView.swift
│       ├── PortRowView.swift
│       ├── SavedServicesView.swift
│       ├── WorkspaceActions.swift
│       ├── Localization.swift
│       └── Theme.swift
├── Tests/LandlordCoreTests/
└── scripts/
    ├── generate-icon.swift                   # Programmatic AppIcon.icns generator
    ├── build-app.sh                          # Native/Universal build, DMG/ZIP packaging & ad-hoc sign
    └── compliance-check.sh                   # Source & otool -L compliance verifier
```

---

## License

[MIT](LICENSE)
