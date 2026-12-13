<p align="center">
  <img src="assets/spruce-banner.png" alt="Spruce — Care for your Mac. Keep control." width="100%">
</p>

<p align="center">
  <strong>A transparent, privacy-first Mac care toolkit built natively with SwiftUI.</strong>
</p>

<p align="center">
  <a href="https://github.com/FMDigitech/Spruce/actions/workflows/ci.yml"><img src="https://github.com/FMDigitech/Spruce/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-111827?logo=apple&logoColor=white" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Swift-5-F05138?logo=swift&logoColor=white" alt="Swift 5">
  <img src="https://img.shields.io/badge/UI-SwiftUI-0A84FF" alt="SwiftUI">
  <a href="https://github.com/FMDigitech/Spruce/releases/latest"><img src="https://img.shields.io/github/v/release/FMDigitech/Spruce?display_name=tag&sort=semver" alt="Latest release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-AGPL--3.0-7C3AED" alt="AGPL-3.0 license"></a>
</p>

<p align="center">
  <a href="#download">Download</a> ·
  <a href="#features">Features</a> ·
  <a href="#safety-by-design">Safety</a> ·
  <a href="#architecture">Architecture</a> ·
  <a href="#building-from-source">Build</a> ·
  <a href="#releases-and-sparkle">Releases</a>
</p>

---

Spruce is a free, open-source system maintenance app for macOS. It combines cleanup,
storage analysis, performance tools, application management, and local system monitoring
in one native interface—without accounts, subscriptions, cloud processing, analytics, or
malware-scanner theatre.

The project began with one principle: uninstalling an app should never mean deleting files
blindly. Spruce shows what it found, explains how confident each match is, blocks critical
paths, and sends recoverable items to the Trash. The same safety model now underpins the
rest of the toolkit.

## Download

<p align="center">
  <a href="https://github.com/FMDigitech/Spruce/releases/latest">
    <img src="https://img.shields.io/badge/Download-Spruce%20for%20macOS-8B5CF6?style=for-the-badge&logo=apple&logoColor=white" alt="Download Spruce for macOS">
  </a>
</p>

1. Download the latest signed build from [GitHub Releases](https://github.com/FMDigitech/Spruce/releases/latest).
2. Open `Spruce-<version>.dmg` and drag `Spruce.app` to the Applications folder.
3. Open Spruce and approve only the permissions required by the tools you choose to use.

Spruce requires **macOS 14 Sonoma or later**. Some cleanup and maintenance operations use
a narrowly scoped privileged helper and therefore ask for administrator approval.

## What you can do with Spruce

- **Free up disk space** — clear caches, logs, old installers, developer build folders, Mail
  attachments and leftovers from apps you already deleted.
- **Find what is taking space** — see your biggest folders at a glance and remove duplicate
  files, always keeping at least one copy.
- **Uninstall apps properly** — remove an app together with its support files, preferences and
  caches, from Spruce or straight from Finder.
- **Slim down apps** — drop unused languages and the processor code your Mac cannot run.
- **Keep your Mac fast** — review startup items, see which processes use CPU and memory, quit them
  in one click and free RAM by closing idle apps.
- **Stay up to date** — see which Homebrew apps have updates and upgrade them when you decide.
- **Maintain the system** — rebuild Spotlight, flush DNS, restart Finder or the Dock, thin Time
  Machine snapshots.
- **Protect your privacy** — clear browser caches without touching history or passwords, and
  securely shred files.
- **Live in the menu bar** — system health, top processes, Quick Scan and Free Up RAM one click
  away, with optional launch at login.
- **Stay in control** — nothing is removed without your review, everything recoverable goes to
  the Trash, and nothing leaves your Mac.

## Screenshots

<table>
  <tr>
    <td width="50%"><img src="assets/screenshots/smart-care.png" alt="Smart Care summary after a scan"><br><sub><b>Smart Care</b> — one scan, one clear summary.</sub></td>
    <td width="50%"><img src="assets/screenshots/system-junk.png" alt="System Junk review list"><br><sub><b>System Junk</b> — review every item before it moves to the Trash.</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="assets/screenshots/uninstaller.png" alt="Uninstaller showing an app and its related files"><br><sub><b>Uninstaller</b> — an app and all its leftovers, with a reason for each match.</sub></td>
    <td width="50%"><img src="assets/screenshots/space-lens.png" alt="Space Lens storage overview"><br><sub><b>Space Lens</b> — see where your storage goes.</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="assets/screenshots/activity.png" alt="Activity monitor with top processes"><br><sub><b>Activity</b> — CPU, memory, disk and the heaviest processes.</sub></td>
    <td width="50%"><img src="assets/screenshots/app-slimming.png" alt="App Slimming with unused languages and architectures"><br><sub><b>App Slimming</b> — drop unused languages and unneeded code.</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="assets/screenshots/settings.png" alt="Settings with launch at login, permissions and updates"><br><sub><b>Settings</b> — launch at login, permissions, signed updates.</sub></td>
    <td width="50%" align="center"><img src="assets/screenshots/menu-bar.png" alt="Menu bar popover" width="320"><br><sub><b>Menu bar</b> — health, top processes, Quick Scan and Free Up RAM.</sub></td>
  </tr>
</table>

<sub>Screenshots use invented demo data, not a real Mac.</sub>

## Features

| Area | What it does |
| --- | --- |
| **Smart Care** | Brings cleanup, protection, and performance signals into a single health overview. |
| **System Junk** | Reviews app caches, logs, temporary data, stale login items, and old installers before moving selected items to the Trash. |
| **Developer cleanup** | System Junk also lists Xcode DerivedData, device-support files, package-manager caches and rebuildable `node_modules` / `target` / `.build` / `Pods` / virtualenv folders in your projects. Archives, Maven repositories and recently used projects are never pre-selected. |
| **Orphaned leftovers** | Finds Library data of apps that are no longer installed, using bundle identifiers, nested helpers and Spotlight to avoid false positives. Anything from a vendor you still use, or in a shared container, is review-only. |
| **App Slimming** | Removes language packs you don't use and the Intel or Apple-silicon code your Mac can't run. Apple and App Store apps are skipped; every removed item goes to the Trash. |
| **App Updates** | Lists Homebrew casks that have a newer version (`brew outdated --cask --greedy`) and upgrades one only when you click Update on that app, or after you confirm a list for Update All. Running apps are skipped, brew's own error text is shown if an upgrade fails, and nothing runs in the background. |
| **Mail & device backups** | Lists Mail's copies of opened attachments and local iPhone/iPad backups (never pre-selected, with the device name and date). A Maintenance action also thins Time Machine's local snapshots. |
| **Reclaim reminder** | Optional weekly check while Spruce is in the menu bar; one notification when over 2 GB is ready to review. Nothing is removed automatically. |
| **Duplicates** | Groups duplicate files by content hash and calculates the space that can be reclaimed. You choose which copy of each set to keep, and at least one copy always stays: the interface refuses to select the last one and the engine re-checks it on disk before moving anything. Dependency and build folders (`node_modules`, `target`, `Pods`…) are skipped. |
| **Space Lens** | Scans the home folder and surfaces the largest storage consumers with a visual size breakdown. |
| **Activity** | Shows live CPU, memory, and disk information per process, with guarded process actions and memory-reclaim suggestions. |
| **Startup Apps** | Inspects user and system login items, LaunchAgents, and LaunchDaemons so unwanted startup entries can be reviewed. |
| **Maintenance** | Rebuilds the Spotlight index, flushes DNS caches, and restarts Finder or the Dock through the least-privileged available path. |
| **Uninstaller** | Finds app support data, preferences, caches, logs, saved state, and login items; every match includes a confidence level. |
| **Homebrew** | Lists installed formulae and casks with version, size, and dependency context. |
| **Shredder** | Performs explicit overwrite-and-delete operations for selected regular files while rejecting symbolic links and unsafe paths. |
| **Privacy** | Clears supported browser cache data without touching history, cookies, saved passwords, or live browser databases. |
| **History & restore** | Records uninstalls and cleanups (System Junk, Duplicates, Privacy, Startup items) locally, with a summary of what was moved or skipped. Restores whatever is still in the Trash, even when only part of an entry is recoverable. |
| **Don't suggest again** | Excludes a folder, project or app from every scan from the `⋯` menu next to a result, or from Settings. The list is kept by the engine, so scheduled scans and the command line honour it too. |
| **Menu bar** | System health, CPU, memory and disk, and the top processes at a glance. Quit a process with one click (right-click for Force Quit; protected system processes are locked), run a Quick Scan, or press **Free Up RAM** to close idle apps. Opens ready to use on the first click. |
| **Launch at login** | Optionally starts Spruce when you sign in, either normally or silently in the menu bar with no window and no Dock icon. Managed from Settings. |
| **Permissions** | Settings shows whether Full Disk Access is on. macOS remembers the access you grant (including Desktop, Documents and Downloads) as long as the app keeps the same signature. |
| **About & Support** | Settings shows the app version and links to GitHub issues and [fmdigitech.com](https://fmdigitech.com). |
| **Finder integration** | Adds an **Uninstall with Spruce** action to Finder through a dedicated Finder Sync extension. |

> On SSDs and APFS volumes, overwriting a logical file cannot guarantee erasure of every
> physical block. FileVault remains the recommended protection for data at rest.

### Command line

The engine also ships a small CLI. `clean` is a dry run unless you add `--yes`, which only moves the
pre-selected items to the Trash.

```sh
cd SpruceCore
cargo run --release --bin spruce-cli -- scan            # list everything, grouped by category
cargo run --release --bin spruce-cli -- clean           # dry run
cargo run --release --bin spruce-cli -- clean --yes     # move pre-selected items to the Trash
# flags: --deep  --no-developer  --no-orphans  --no-storage  --json
```

## Safety by design

Spruce treats cleanup as a safety-sensitive operation rather than a cosmetic one.

- **Review before removal.** Candidates remain visible and selectable before anything is
  moved.
- **Confidence-scored matches.** Uninstaller results distinguish safe matches from items
  that deserve review.
- **Recoverable defaults.** Normal cleanup and uninstall operations use the Trash or a
  restorable staging area; only the explicitly selected Shredder is destructive.
- **Central path validation.** `Shared/SafetyValidator.swift` blocks critical system and
  user-data locations before an operation reaches the filesystem.
- **Defense in depth.** The privileged helper validates raw and symlink-resolved paths
  again, even if the main application has already approved them.
- **Minimal root surface.** Elevated access is limited to a small allow-list of operations
  and filesystem roots. The rest of the app runs as the signed-in user.
- **Local by default.** Spruce has no account system, telemetry pipeline, or cloud backend.

## Architecture

| Component | Responsibility |
| --- | --- |
| `Spruce/` | SwiftUI application only: navigation and shared state, views, menu bar extra, Sparkle integration, and thin wrappers over the engine. |
| `SpruceCore/` | Rust engine: scanners, duplicate detection, cleanup and removal, system and process sampling, and the path-safety rules. |
| `SpruceHelper/` | Privileged helper registered through `SMAppService`: a thin XPC shell over the engine's helper operations. |
| `SpruceFinderExtension/` | Finder Sync extension that forwards selected applications to Spruce. |
| `Shared/` | XPC protocol, privileged data models, and the Swift bridge to the engine (`SpruceEngine`). |
| `LaunchDaemon/` | Launch daemon metadata embedded for the privileged helper. |
| `SpruceTests/` | Unit and fixture tests for matching, safety validation, history, process policy, Trash monitoring, and space accounting. |
| `appcast.xml` | Sparkle update feed consumed by installed copies of Spruce. |
| `.github/workflows/` | Continuous integration plus signed, notarized release automation. |

Swift owns the interface and Apple-framework glue; every scan and file operation runs in the
Rust engine, so memory and CPU stay low on any Mac. The app uses a centralized observable
`AppStore` for navigation and feature state. XPC is
used only at the privilege boundary; the helper does not trust paths supplied by the app
and re-runs the same safety checks before acting as root.

## Building from source

### Requirements

- macOS 14.0 or later
- Xcode 26 or later with a current macOS SDK
- A full Xcode installation, not only Command Line Tools

### Open in Xcode

```sh
git clone https://github.com/FMDigitech/Spruce.git
cd Spruce
open Spruce.xcodeproj
```

Select the **Spruce** scheme and run the macOS target. Swift Package Manager resolves
[Sparkle](https://github.com/sparkle-project/Sparkle) automatically.

The main UI and unprivileged features can be developed without installing the privileged
helper. Installing and exercising the helper requires a correctly signed build and explicit
approval in macOS System Settings.

### Build and test from the command line

```sh
xcodebuild build \
  -project Spruce.xcodeproj \
  -scheme Spruce \
  -destination "platform=macOS" \
  CODE_SIGNING_ALLOWED=NO

xcodebuild test \
  -project Spruce.xcodeproj \
  -scheme Spruce \
  -destination "platform=macOS" \
  CODE_SIGNING_ALLOWED=NO
```

CI runs the same unsigned build-and-test path on every push and pull request to `main`.

The Rust engine has its own tests: `cd SpruceCore && cargo test`. Features that need real
hardware (Apple Silicon, Homebrew, Full Disk Access) should be checked by hand on a Mac.

## Releases and Sparkle

Spruce uses [Sparkle 2](https://sparkle-project.org) for automatic updates. The shipping
application embeds:

- an appcast URL pointing to `appcast.xml` on `main`;
- the EdDSA public key used to verify update archives;
- automatic update checks, plus a manual **Check for Updates…** command.

Releases are automatic. Raise `MARKETING_VERSION` in Xcode, push to `main`, and the
**Release** workflow does the rest when that version has no tag yet: it archives the app, signs
it with Developer ID, submits it to Apple for notarization, staples the ticket, builds a signed and notarized DMG, signs it
with Sparkle EdDSA, publishes a GitHub Release tagged `v<version>` with your release notes, and
adds the update (with the same notes) to `appcast.xml`. The DMG is the only download: people
install from it and Sparkle updates from it. Pushing without changing the version only runs CI.

The workflow expects these encrypted GitHub repository secrets:

- `APPLE_ID`
- `APPLE_ID_PASSWORD`
- `DEVELOPER_ID_CERTIFICATE_P12`
- `DEVELOPER_ID_CERTIFICATE_PASSWORD`
- `DEVELOPMENT_TEAM`
- `KEYCHAIN_PASSWORD`
- `SPARKLE_PRIVATE_KEY`

Secret values must never be committed.

Release checklist:

1. Set `MARKETING_VERSION` and raise `CURRENT_PROJECT_VERSION` in Xcode. Every target must carry
   the same values, or the workflow stops at its first job.
2. Write `release-notes/<version>.md` in plain words: what is new or fixed. It becomes the GitHub
   Release text, and the workflow refuses to release without it.
3. Push to `main` and watch the **Release** workflow. Do not create the GitHub Release by hand.
4. Check that the DMG is attached to the release and that `appcast.xml` on `main` has the
   new item.
5. A manual run from the Actions tab with **dry run** on builds, signs and notarizes without
   publishing anything and attaches the DMG as an artifact.

The Sparkle private key matches the `SUPublicEDKey` embedded in the app. Keep a backup: if it is
lost, installed copies can never accept another update.

## Privacy

All scans and history stay on the Mac. Spruce does not require an account, upload scan
results, collect analytics, or sell usage data. Network access is limited to normal package
resolution during development and Sparkle's configured GitHub appcast when checking for an
update.

## Contributing

Contributions are welcome. Open an issue or a pull request, and run the tests first
(`xcodebuild test` and `cargo test`). Changes to `Shared/SafetyValidator.swift`,
`Shared/HelperProtocol.swift` or `SpruceHelper/HelperService.swift` define a root-capable
security boundary and need focused tests and review.

## Support

- Bugs, questions and feature requests: [open an issue](https://github.com/FMDigitech/Spruce/issues).
- Everything else: [fmdigitech.com](https://fmdigitech.com).

The installed app shows its version and both links under **Settings → About & Support**.

## License

Copyright © 2026 Francesco Tontaro.

Spruce is free software licensed under the
[GNU Affero General Public License v3.0](LICENSE).

---

<p align="center">
  <img src="assets/spruce_logo.png" width="72" alt="Spruce logo"><br>
  <sub>Built for people who want a clean Mac without giving up visibility or control.</sub>
</p>
