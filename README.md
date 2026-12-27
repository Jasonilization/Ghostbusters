# 👻 Ghostbusters

![macOS 12+](https://img.shields.io/badge/macOS-12%2B-black) ![Swift](https://img.shields.io/badge/Swift-5-orange) ![License](https://img.shields.io/badge/License-MIT-green) ![Type](https://img.shields.io/badge/type-menu%20bar%20app-blueviolet)

**A tiny macOS menu bar app that finds, prevents and undoes the "ghost files"
(`._filename` AppleDouble sidecars and `.DS_Store`) that macOS scatters onto
exFAT / FAT32 / NTFS / SMB drives.**

Live watcher · preview scanner · 48-hour undo · zero dependencies.
One Swift file, builds with `swiftc` — no Xcode project needed.

*(Not affiliated with anyone's favorite movie franchise. 🚫👻)*

## Why this exists

Copy a photo to a USB stick or NAS from your Mac, and macOS silently writes
hidden junk next to it: `._photo.jpg`, `._IMG_1234.heic`, one `.DS_Store` per
folder you opened. Your TV, console, Windows PC, car stereo and photo frame
all show them. `dot_clean` cleans up after the fact; BlueHarvest charges for
the privilege; **Ghostbusters does both for free — plus it can show you what
lurks on a drive before touching it, and undo anything for 48 hours.**

## What it does (all automatic by default)

- **Live watch** — FSEvents watcher on every mounted volume whose filesystem
  is "ghost-prone" (exFAT, msdos/FAT, NTFS, smbfs, nfs, …). Ghost files are
  binned the moment they appear (~under a second).
- **Preview scans** — every disk is scanned when it mounts (and on demand):
  the menu shows *how many ghost files are on it and how much space they
  waste* — without deleting anything.
- **Safety net** — deletions are kept for **48 h** with a manifest, so
  *"Restore last batch"* can undo anything.
- **.DS_Store prevention** — flips on Apple's hidden defaults
  (`DSDontWriteUSBStores` / `DSDontWriteNetworkStores`) that stop Finder from
  creating `.DS_Store` on USB and network disks at all. (Apple offers no
  setting to stop `._` sidecars — hence the watcher.)
- **Auto-enable** — registers itself as a login item on first launch.

It intentionally leaves `.fseventsd`, `.Trashes` and `.Spotlight-V100`
alone — those are normal per-volume system folders (and `.fseventsd` is
what makes change-watching work at all).

## Install

**Homebrew (recommended — no Gatekeeper prompts):**

```bash
brew install --cask jasonilization/tap/ghostbusters
```

**Or grab a release:** download `Ghostbusters-1.0.0.zip` from
[Releases](https://github.com/Jasonilization/Ghostbusters/releases), unzip,
drag `Ghostbusters.app` to Applications.

The app is ad-hoc signed, so macOS will block the first launch of a
*downloaded* copy. Either approve it once via
**System Settings → Privacy & Security → "Open Anyway"**, or skip that
entirely with:

```bash
xattr -dr com.apple.quarantine ~/Applications/Ghostbusters.app
```

(Applies only to browser downloads — Homebrew installs don't get
quarantined.)

**Or build from source:**

```bash
./build.sh
```

Builds with `swiftc`, ad-hoc signs, installs to `~/Applications/Ghostbusters.app`
and launches it. A ghost appears in your menu bar.

## Menu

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

- Each disk line shows its latest scan result (`12 ghosts, 3.4 MB` or
  `clean ✓`); its submenu has scan / sweep / ignore.
- Rarely-used controls live under **Options…**.

## Command line

The binary doubles as a CLI (the menu bar UI doesn't start for these):

```bash
GB=~/Applications/Ghostbusters.app/Contents/MacOS/Ghostbusters
$GB --scan ~/SomeFolder      # preview: "12 ghost files (3.4 MB) lurking in …"
$GB --sweep ~/SomeFolder     # remove them (respects the safety net)
$GB --restore-last           # undo the most recent batch
```

`--restore-last` pauses the running watcher for 10 s so restored files
aren't immediately re-caught.

## Caveats

- Deleting a `._` file throws away that file's stored metadata. On
  non-Apple disks this is almost always stuff you don't care about
  (tags/icons) — and the 48 h safety net covers accidents.
- SMB/NAS: some servers don't support FSEvents change notifications;
  the mount-time sweep/scan and manual "Sweep" buttons still work there.

## Uninstall

1. Click the ghost icon → **Options…** → untick **Start at Login**, then **Quit**.
2. Remove the app: `rm -rf ~/Applications/Ghostbusters.app`
3. Optionally restore Finder defaults:
   ```bash
   defaults delete com.apple.desktopservices DSDontWriteUSBStores
   defaults delete com.apple.desktopservices DSDontWriteNetworkStores
   ```

## Keywords

`macos` · `menu bar app` · `appledouble` · `._ files` · `ds_store` ·
`exfat` · `fat32` · `ntfs` · `usb drive cleaner` · `smb` · `nas` ·
`dot_clean` · `blueharvest alternative` · `ghost files` · `finder metadata` ·
`swift` · `fsevents` · `disk cleanup` · `ghost files on tv usb`
