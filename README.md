# 👻 Ghostbusters

<h3 align="center">A macOS menu bar app that finds, prevents and undoes the hidden <code>._</code> ghost files macOS leaves on every exFAT, FAT32, NTFS and SMB drive.</h3>

<p align="center">
  <a href="https://github.com/Jasonilization/Ghostbusters/releases"><img src="https://img.shields.io/badge/platform-macOS%2012%2B-333333?style=flat-square&logo=apple&logoColor=white" alt="macOS 12+"></a>
  <a href="https://github.com/Jasonilization/Ghostbusters/releases/tag/v1.0.0"><img src="https://img.shields.io/badge/release-v1.0.0-79e2b3?style=flat-square" alt="v1.0.0"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-000000?style=flat-square" alt="MIT"></a>
  <img src="https://img.shields.io/badge/price-free-34C759?style=flat-square" alt="Free">
</p>

---

Copy a photo to a USB stick from your Mac and macOS silently writes hidden junk next to it: `._photo.jpg`, `._IMG_1234.heic`, one `.DS_Store` per folder you opened in Finder. Your TV, console, Windows PC, car stereo and photo frame all show them, and nothing on your Mac ever mentions it.

Ghostbusters watches every non-Apple disk you mount, bins the junk the second it lands, previews what's lurking on a drive before touching anything, and keeps every deletion undoable for 48 hours. No paid app, no background daemon you can't inspect, no dependencies — one Swift file, ~100 KB installed.

## 🚀 Install

**Homebrew (recommended — no Gatekeeper prompts):**

```bash
brew install --cask jasonilization/tap/ghostbusters
```

A ghost appears in your menu bar. That's the whole install.

<details>
<summary><strong>Or from a release zip / build from source</strong></summary>
<br>

Download `Ghostbusters-1.0.1.zip` from [Releases](https://github.com/Jasonilization/Ghostbusters/releases), unzip, drag `Ghostbusters.app` to Applications. The app is ad-hoc signed, so macOS blocks the first launch of a browser-downloaded copy — approve it once via **System Settings → Privacy & Security → "Open Anyway"**, or skip that entirely:

```bash
xattr -dr com.apple.quarantine ~/Applications/Ghostbusters.app
```

Or build from source (Swift 5 toolchain — Command Line Tools are enough, no Xcode required):

```bash
git clone https://github.com/Jasonilization/Ghostbusters.git
cd Ghostbusters
./build.sh        # compiles, ad-hoc signs, installs to ~/Applications, launches
```

</details>

## What it does

- **Live watcher on every ghost-prone disk** — volumes whose filesystem can't store extended attributes natively (exFAT, msdos/FAT, NTFS, smbfs, nfs, …) get an FSEvents stream; ghost files are binned the moment they appear (~under a second).
- **Preview scans without deleting** — every disk is scanned when it mounts (and on demand): the menu shows *how many ghost files are on it and how much space they waste*. Ignored disks get scanned too, so you can see the pile-up without touching anything.
- **48-hour safety net** — deletions are moved (not destroyed) with a manifest mapping every file back to its original path. One click restores the latest batch.
- **.DS_Store prevention** — flips Apple's hidden defaults (`DSDontWriteUSBStores` / `DSDontWriteNetworkStores`) that stop Finder from creating `.DS_Store` on USB and network disks at all. Reverts them if you turn the app off.
- **Auto-enable** — registers itself as a login item on first launch. Set and forget.
- **A real CLI** — the same binary does `--scan`, `--sweep` and `--restore-last` for scripts, without starting the UI.
- **Knows about FSKit** — macOS 26's new exFAT driver hides AppleDouble files from directory enumeration; Ghostbusters probes for `._` sidecars explicitly, so sweeps and scans don't miss them.

It intentionally leaves `.fseventsd`, `.Trashes` and `.Spotlight-V100` alone — those are normal per-volume system folders (and `.fseventsd` is what makes change-watching work at all).

## 📦 Requirements

| | |
|---|---|
| **OS** | macOS 12 (Monterey) or newer |
| **Arch** | Apple Silicon and Intel |
| **Build** | Swift 5 toolchain — CLT enough, no Xcode required |
| **Perms** | none — no Full Disk Access, no helper daemons |

<details>
<summary><strong>🧠 Why this exists</strong></summary>
<br>

The rules are boring on purpose:

- **`dot_clean` is a mop, not a lock.** It cleans after the fact, and you re-run it forever. Ghostbusters watches the disk and catches each file as it lands.
- **BlueHarvest charges €15 for what is one FSEvents callback.** Nothing here is locked behind a license; the whole app is a single readable Swift file.
- **Deleting metadata should be undoable.** Every removal goes to a safety net with a manifest, so *"Restore last batch"* brings files back.
- **Honest about what macOS allows.** Apple offers no switch to stop `._` sidecars, so the watcher *is* the prevention. `.DS_Store` can be blocked properly, and is.

</details>

<details>
<summary><strong>🖥️ The menu</strong></summary>
<br>

Kept deliberately tiny:

```
👻 Ghostbusters
Busted 7 · watching 2 disks
────────────────────────────
✓ Auto-clean ghost files
Scan all disks (preview)
────────────────────────────
BACKUP (exfat) — clean ✓      ▸ Scan / Sweep now / Ignore this disk
────────────────────────────
Restore last batch (7)        ← only when there's something to undo
────────────────────────────
Options…                      ▸ Start at Login · Safety net ·
                                Clean all disks now · Clean a folder… ·
                                Open safety net folder
Quit Ghostbusters         ⌘Q
```

Each disk line shows its latest scan result (`12 ghosts, 3.4 MB` or `clean ✓`). Rarely-used controls live under **Options…**.

</details>

<details>
<summary><strong>💻 Command line</strong></summary>
<br>

The binary doubles as a CLI (the menu bar UI doesn't start for these):

```bash
GB=~/Applications/Ghostbusters.app/Contents/MacOS/Ghostbusters
$GB --scan ~/SomeFolder      # preview: "12 ghost files (3.4 MB) lurking in …"
$GB --sweep ~/SomeFolder     # remove them (respects the safety net)
$GB --restore-last           # undo the most recent batch
```

`--restore-last` pauses the running watcher for 10 s so restored files aren't immediately re-caught.

</details>

<details>
<summary><strong>⚠️ Caveats</strong></summary>
<br>

- **Metadata is really gone.** A `._` file holds that file's Finder tags, icon and resource fork for disks that can't store them. Deleting it discards that — usually fine, never recoverable (except via the safety net).
- **SMB/NAS notifications vary.** Some servers don't support FSEvents change reporting; the mount-time sweep/scan and manual "Sweep now" still work there.
- **Trash is respected.** Ghost files inside a volume's `.Trashes` are left alone and go when you empty the trash.
- It intentionally leaves `.fseventsd` and `.Spotlight-V100` alone — normal per-volume system folders (and `.fseventsd` is what makes change-watching work at all).

</details>

<details>
<summary><strong>🗺️ Roadmap</strong></summary>
<br>

- [x] Live watcher with instant binning
- [x] Preview scans (auto on mount + on demand)
- [x] 48 h safety net with restore
- [x] .DS_Store prevention defaults
- [x] CLI mode (`--scan` / `--sweep` / `--restore-last`)
- [x] Homebrew cask (`jasonilization/tap`)
- [ ] Notarized release builds + DMG
- [ ] Per-folder ignore rules (not just per-disk)
- [ ] homebrew-core submission once the repo earns ~30 stars

No timelines. It ships when it ships.

</details>

<details>
<summary><strong>🗑️ Uninstall</strong></summary>
<br>

In the app: 👻 → **Options… → Uninstall Ghostbusters…** — one click quits the app and removes the login item, the Finder-default changes, the settings, the safety net and the app itself. Files on your disks are never touched.

Manual, if you prefer doing it by hand:

```bash
# in the app first: Options… → untick Start at Login, then Quit
rm -rf ~/Applications/Ghostbusters.app
defaults delete com.apple.desktopservices DSDontWriteUSBStores 2>/dev/null
defaults delete com.apple.desktopservices DSDontWriteNetworkStores 2>/dev/null
rm -rf ~/Library/"Application Support"/Ghostbusters
```

</details>

## 🤝 Contributing

PRs welcome — for non-trivial changes, open an issue first. Everything lives in [Sources/main.swift](Sources/main.swift); `./build.sh` must succeed and the app must survive a mount/unmount of an exFAT disk image before submitting.

## 📜 License

MIT — see [LICENSE](LICENSE). Free forever, in the plain sense: the license grants everyone the right to use, study, modify, and redistribute.

## ⚠️ Disclaimer

Ghostbusters is an independent hobby project, not affiliated with, endorsed by, or connected to the *Ghostbusters* franchise or Columbia Pictures. The name is a pun about files with no business existing.
