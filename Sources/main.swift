//
//  Ghostbusters — menu bar cleaner & scanner for AppleDouble ("._") ghost files
//
//  When macOS copies/moves files onto a disk whose filesystem can't store
//  extended attributes natively (exFAT, FAT32/MS-DOS, NTFS, SMB/NAS, …), it
//  dumps the metadata (Finder tags, icon positions, resource forks) into
//  hidden sidecar files:  ._photo.jpg, ._Documents, .DS_Store, …
//
//  What Ghostbusters does:
//    1. Live watch — FSEvents watcher on every mounted "ghost-prone" volume;
//       ghost files are binned the instant they appear.
//    2. Safety net — instead of deleting, ghost files are moved to
//       ~/Library/Application Support/Ghostbusters/Trash/<batch>/ with a
//       manifest, so "Restore last batch" can undo anything for 48 h.
//    3. Preview scans — count ghost files & wasted space on any disk or
//       folder without touching them; auto-scans every disk at mount.
//    4. Sweep on mount + manual sweeps (per volume or any folder).
//    5. .DS_Store prevention via the system defaults that stop Finder from
//       creating them on USB / network disks at all.
//
//  It intentionally does NOT touch .fseventsd, .Trashes or .Spotlight-V100 —
//  those are normal per-volume system folders, not metadata junk.
//

import AppKit
import CoreServices
import ServiceManagement

// MARK: - Migration from the pre-rename "GhostClean" install

enum Migration {
    static func runIfNeeded() {
        let oldDomain = "local.ghostclean.app" as CFString
        let newDomain = "local.ghostbusters.app" as CFString
        let fm = FileManager.default

        // Carry the safety-net bin & activity log across.
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let oldSupport = base.appendingPathComponent("GhostClean", isDirectory: true)
        let newSupport = base.appendingPathComponent("Ghostbusters", isDirectory: true)
        if fm.fileExists(atPath: oldSupport.path), !fm.fileExists(atPath: newSupport.path) {
            try? fm.moveItem(at: oldSupport, to: newSupport)
        }

        // Carry preferences across (once).
        guard CFPreferencesCopyAppValue("migratedV2" as CFString, newDomain) == nil else { return }
        for key in ["autoClean", "safetyNet", "ignoredVolumes", "lifetimeRemoved",
                    "weSetDSDefaults", "loginAutoTried", "suppressUntil"] {
            if let v = CFPreferencesCopyAppValue(key as CFString, oldDomain) {
                CFPreferencesSetValue(key as CFString, v, newDomain,
                                      kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            }
        }
        CFPreferencesSetValue("migratedV2" as CFString, kCFBooleanTrue, newDomain,
                              kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(newDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }
}

Migration.runIfNeeded()

// MARK: - CLI
//
//  GhostClean --sweep <folder>     sweep ghost files out of any folder
//  GhostClean --restore-last       undo the most recent batch
//
//  (runs without starting the menu bar UI; shares the app's preferences)

let cliArgs = CommandLine.arguments
let cliDomain = "local.ghostbusters.app" as CFString

/// Silence the running watcher for a few seconds (used after a restore).
func cliSuppressWatcher(for seconds: TimeInterval) {
    CFPreferencesSetValue("suppressUntil" as CFString,
                          (Date().timeIntervalSince1970 + seconds) as CFNumber,
                          cliDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    CFPreferencesSynchronize(cliDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
}

if let idx = cliArgs.firstIndex(of: "--sweep"), cliArgs.count > idx + 1 {
    let target = cliArgs[idx + 1]
    Config.ensureDirs()
    let netOn = (CFPreferencesCopyAppValue("safetyNet" as CFString, cliDomain) as? Bool) ?? true
    let batch = Batch(hardDelete: !netOn,
                      label: (target as NSString).lastPathComponent)
    let n = Sweeper.sweep(target, batch: batch, allowMacOSXDirs: true)
    batch.finalize()
    print("swept \(n) ghost file\(n == 1 ? "" : "s") from \(target)")
    exit(0)
}

if let idx = cliArgs.firstIndex(of: "--scan"), cliArgs.count > idx + 1 {
    let r = Scanner.scan(cliArgs[idx + 1])
    if r.count == 0 {
        print("no ghost files — \(cliArgs[idx + 1]) is clean ✓")
    } else {
        print("\(r.count) ghost file\(r.count == 1 ? "" : "s") (\(Format.bytes(r.bytes))) lurking in \(cliArgs[idx + 1])")
    }
    exit(0)
}

if cliArgs.contains("--restore-last") {
    Config.ensureDirs()
    // Give the running watcher 10 s of quiet so restored files stay.
    cliSuppressWatcher(for: 10)
    if let batch = Bin.latestBatch() {
        let n = Bin.restore(batch)
        print("restored \(n) ghost file\(n == 1 ? "" : "s")")
    } else {
        print("nothing to restore")
    }
    exit(0)
}

// MARK: - Config

enum Config {
    static let binRetention: TimeInterval = 48 * 60 * 60   // keep undoable for 48 h
    static let logMaxBytes = 1_000_000

    static let supportDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Ghostbusters", isDirectory: true)
    }()
    static let binRoot = supportDir.appendingPathComponent("Trash", isDirectory: true)
    static let logURL = supportDir.appendingPathComponent("activity.log")

    static func ensureDirs() {
        try? FileManager.default.createDirectory(at: binRoot, withIntermediateDirectories: true)
    }
}

// MARK: - Ghost definitions

enum Ghost {
    /// System folders we never touch or descend into.
    static let skipDirs: Set<String> = [
        ".Spotlight-V100", ".Trashes", ".fseventsd", ".TemporaryItems",
        ".DocumentRevisions-V100", ".MobileBackups", ".GhostClean",
        "$RECYCLE.BIN", "System Volume Information",
    ]

    static func isGhost(_ name: String) -> Bool {
        name == ".DS_Store" || name == ".AppleDouble" || name.hasPrefix("._")
    }

    static func fstype(of path: String) -> String {
        var fs = statfs()
        guard statfs(path, &fs) == 0 else { return "unknown" }
        return withUnsafeBytes(of: &fs.f_fstypename) {
            String(cString: $0.baseAddress!.assumingMemoryBound(to: CChar.self))
        }
    }

    /// Filesystems that keep extended attributes natively (no AppleDouble
    /// sidecars) plus pseudo-filesystems — these don't need watching.
    private static let selfSufficient: Set<String> = [
        "apfs", "hfs", "autofs", "devfs", "tmpfs", "ramfs",
        "procfs", "linprocfs", "fdesc", "nullfs", "overlay", "unionfs",
    ]

    static func isGhostProne(_ path: String) -> Bool {
        !selfSufficient.contains(fstype(of: path).lowercased())
    }
}

// MARK: - Formatting

enum Format {
    static let time: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df
    }()

    static func bytes(_ b: Int64) -> String {
        let kb = 1024.0, mb = kb * 1024, gb = mb * 1024
        let d = Double(b)
        switch d {
        case ..<kb: return "\(b) B"
        case ..<mb: return String(format: "%.1f KB", d / kb)
        case ..<gb: return String(format: "%.1f MB", d / mb)
        default:    return String(format: "%.2f GB", d / gb)
        }
    }
}

// MARK: - Ghost walk (shared traversal for sweeps & scans)
//
//  macOS 26's FSKit exFAT driver hides AppleDouble ("._") files from
//  directory enumeration, so besides matching names directly we probe for
//  a "._<name>" sidecar next to every entry we visit.

enum GhostWalk {
    /// Visit every ghost item under `rootPath`.
    /// `visit` returns true if it handled (removed) the item.
    static func walk(_ rootPath: String,
                     handleMacOSX: Bool = false,
                     visit: (URL) -> Bool) -> (count: Int, bytes: Int64) {
        let fm = FileManager.default

        // Never walk our own safety net as a target.
        let binPath = Config.binRoot.path
        let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard binPath != rootPath, binPath.hasPrefix(rootPrefix) == false else { return (0, 0) }

        let root = URL(fileURLWithPath: rootPath, isDirectory: true)
        guard let en = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
            options: [],
            errorHandler: { _, _ in true }
        ) else { return (0, 0) }

        var count = 0
        var bytes: Int64 = 0
        var alreadyHandled = Set<String>()

        func handle(_ url: URL) {
            guard !alreadyHandled.contains(url.path) else { return }
            alreadyHandled.insert(url.path)
            if visit(url) {
                count += 1
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                bytes += Int64(size)
            }
        }

        for case let child as URL in en {
            let name = child.lastPathComponent
            if child.path == binPath { en.skipDescendants(); continue }
            if Ghost.skipDirs.contains(name) { en.skipDescendants(); continue }

            // Probe for the AppleDouble sidecar of this entry.
            let sidecar = child.deletingLastPathComponent()
                .appendingPathComponent("._" + name)
            if fm.fileExists(atPath: sidecar.path) { handle(sidecar) }

            if Ghost.isGhost(name) { handle(child); continue }
            if name == "__MACOSX",
               handleMacOSX,
               (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                handle(child)   // removes the whole zip-junk folder
                continue
            }
        }
        return (count, bytes)
    }
}

// MARK: - Sweeper

enum Sweeper {
    /// Recursively remove ghost files under `rootPath` into `batch`. Returns count.
    @discardableResult
    static func sweep(_ rootPath: String, batch: Batch, allowMacOSXDirs: Bool = false) -> Int {
        GhostWalk.walk(rootPath, handleMacOSX: allowMacOSXDirs) { url in
            batch.take(url)
        }.count
    }
}

// MARK: - Preview scanner (counts only — never deletes)

enum Scanner {
    static func scan(_ rootPath: String) -> (count: Int, bytes: Int64) {
        GhostWalk.walk(rootPath, handleMacOSX: true) { _ in true }
    }
}

// MARK: - Safety net (batch bin)

/// Collects ghost files removed during one sweep / event burst.
/// With the safety net on they are *moved* into a batch folder with a
/// manifest; with it off they are deleted outright.
final class Batch {
    private(set) var taken: [(original: String, savedAs: String)] = []
    let dir: URL
    private let hardDelete: Bool

    init(hardDelete: Bool, label: String) {
        self.hardDelete = hardDelete
        let name = String(Int(Date().timeIntervalSince1970 * 1000))
            + "-" + String(Int.random(in: 1000...9999))
        dir = Config.binRoot.appendingPathComponent(name, isDirectory: true)
        if !hardDelete {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        self.label = label
    }
    let label: String

    /// Remove one ghost item (bin it or delete it). Returns true if gone.
    @discardableResult
    func take(_ url: URL) -> Bool {
        let fm = FileManager.default
        if hardDelete {
            do { try fm.removeItem(at: url); return true } catch { return false }
        }
        var dest = dir.appendingPathComponent(url.lastPathComponent)
        var n = 1
        while fm.fileExists(atPath: dest.path) {
            n += 1
            dest = dir.appendingPathComponent("\(url.lastPathComponent)-\(n)")
        }
        do {
            try fm.moveItem(at: url, to: dest)
            taken.append((url.path, dest.lastPathComponent))
            ActivityLog.shared.record("\(url.lastPathComponent) · \(label)")
            return true
        } catch {
            return false
        }
    }

    /// Write the manifest (or clean up an empty batch folder).
    func finalize() {
        guard !hardDelete else { return }
        if taken.isEmpty {
            try? FileManager.default.removeItem(at: dir)
            return
        }
        let list: [[String: String]] = taken.map {
            ["original": $0.original, "savedAs": $0.savedAs]
        }
        if let data = try? PropertyListSerialization.data(fromPropertyList: list,
                                                          format: .xml, options: 0) {
            try? data.write(to: dir.appendingPathComponent("manifest.plist"), options: .atomic)
        }
    }
}

enum Bin {
    static func batchDirs() -> [URL] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: Config.binRoot.path) else { return [] }
        return names.sorted().compactMap {
            let url = Config.binRoot.appendingPathComponent($0, isDirectory: true)
            return (try? url.checkResourceIsReachable()) == true ? url : nil
        }
    }

    static func latestBatch() -> URL? { batchDirs().last }

    /// Number of files recorded in a batch's manifest.
    static func entryCount(of batch: URL) -> Int {
        guard let data = try? Data(contentsOf: batch.appendingPathComponent("manifest.plist")),
              let list = try? PropertyListSerialization.propertyList(
                  from: data, options: [], format: nil) as? [[String: String]]
        else { return 0 }
        return list.count
    }

    /// Move a batch's files back to their original locations.
    static func restore(_ batch: URL) -> Int {
        let fm = FileManager.default
        let manifestURL = batch.appendingPathComponent("manifest.plist")
        guard let data = try? Data(contentsOf: manifestURL),
              let list = try? PropertyListSerialization.propertyList(
                  from: data, options: [], format: nil) as? [[String: String]]
        else { return 0 }

        var restored = 0
        var remaining: [[String: String]] = []
        for entry in list {
            guard let original = entry["original"], let savedAs = entry["savedAs"] else { continue }
            let src = batch.appendingPathComponent(savedAs)
            let dst = URL(fileURLWithPath: original)
            if fm.fileExists(atPath: dst.deletingLastPathComponent().path),
               !fm.fileExists(atPath: dst.path) {
                do { try fm.moveItem(at: src, to: dst); restored += 1 }
                catch { remaining.append(entry) }
            } else {
                remaining.append(entry)
            }
        }
        if remaining.isEmpty {
            try? fm.removeItem(at: batch)
        } else if let data = try? PropertyListSerialization.data(
            fromPropertyList: remaining, format: .xml, options: 0) {
            try? data.write(to: manifestURL)
        }
        return restored
    }

    static func purgeExpired(now: Date = Date()) {
        let fm = FileManager.default
        for dir in batchDirs() {
            if let attrs = try? fm.attributesOfItem(atPath: dir.path),
               let created = attrs[.creationDate] as? Date,
               now.timeIntervalSince(created) > Config.binRetention {
                try? fm.removeItem(at: dir)
            }
        }
    }
}

// MARK: - Activity log

final class ActivityLog {
    static let shared = ActivityLog()
    private static let formatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    private(set) var lines: [String] = []   // oldest first, capped

    func record(_ text: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let line = "\(Self.formatter.string(from: Date()))  \(text)"
            self.lines.append(line)
            if self.lines.count > 50 { self.lines.removeFirst(self.lines.count - 50) }
            self.appendToDisk(line)
        }
    }

    private func appendToDisk(_ line: String) {
        let fm = FileManager.default
        guard let data = (line + "\n").data(using: .utf8) else { return }
        if fm.fileExists(atPath: Config.logURL.path) {
            if let attrs = try? fm.attributesOfItem(atPath: Config.logURL.path),
               let size = attrs[.size] as? Int64, size > Config.logMaxBytes {
                try? fm.removeItem(at: Config.logURL)
            }
            if let handle = try? FileHandle(forWritingTo: Config.logURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            }
        } else {
            try? data.write(to: Config.logURL)
        }
    }
}

// MARK: - Volume manager

final class VolumeManager {
    struct VolumeInfo {
        let name: String
        let path: String
        let type: String
    }

    static let shared = VolumeManager()
    private let fm = FileManager.default

    private var streams: [String: (stream: FSEventStreamRef, queue: DispatchQueue)] = [:]
    private(set) var sessionRemoved = 0

    /// Preview scan results per volume name (most recent only).
    struct ScanResult {
        let count: Int
        let bytes: Int64
        let date: Date
    }
    private(set) var scanResults: [String: ScanResult] = [:]

    /// While true the live watcher ignores events (used while undoing).
    var isRestoring = false

    // MARK: Settings

    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "autoClean") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "autoClean")
            if newValue {
                applyDSStorePrevention(true)
                rescan()
            } else {
                stopAll()
                applyDSStorePrevention(false)
            }
        }
    }

    var safetyNet: Bool {
        get { UserDefaults.standard.object(forKey: "safetyNet") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "safetyNet") }
    }

    var ignoredVolumes: [String] {
        get { UserDefaults.standard.stringArray(forKey: "ignoredVolumes") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "ignoredVolumes") }
    }

    func isWatchable(_ v: VolumeInfo) -> Bool {
        Ghost.isGhostProne(v.path) && !ignoredVolumes.contains(v.name)
    }

    // MARK: Lifecycle

    func startup() {
        Config.ensureDirs()
        Bin.purgeExpired()
        if enabled {
            applyDSStorePrevention(true)
            rescan()
        }
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) {
            [weak self] note in
            guard let url = note.userInfo?["NSWorkspaceVolumeURLKey"] as? URL else { return }
            self?.volumeMounted(url.path)
        }
        nc.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) {
            [weak self] note in
            guard let url = note.userInfo?["NSWorkspaceVolumeURLKey"] as? URL else { return }
            self?.volumeUnmounted(url.path)
        }
    }

    // MARK: Volumes

    func mountedVolumes() -> [VolumeInfo] {
        let urls = fm.mountedVolumeURLs(includingResourceValuesForKeys: nil,
                                        options: [.skipHiddenVolumes]) ?? []
        return urls.compactMap { url in
            let path = url.path
            guard path != "/" else { return nil }
            return VolumeInfo(name: url.lastPathComponent, path: path,
                              type: Ghost.fstype(of: path))
        }
    }

    func ghostProneVolumes() -> [VolumeInfo] {
        mountedVolumes().filter { Ghost.isGhostProne($0.path) }
    }

    func watchableVolumes() -> [VolumeInfo] {
        ghostProneVolumes().filter { isWatchable($0) }
    }

    func rescan() {
        for v in ghostProneVolumes() {
            if enabled, isWatchable(v) {
                startWatching(v.path)
                sweepAndScan(v.path)
            } else {
                scanVolumePath(v.path)   // preview ignored disks too
            }
        }
    }

    func volumeMounted(_ path: String) {
        guard Ghost.isGhostProne(path) else { return }
        let info = VolumeInfo(name: (path as NSString).lastPathComponent,
                              path: path, type: Ghost.fstype(of: path))
        if enabled, isWatchable(info) {
            startWatching(path)
            sweepAndScan(path)
        } else {
            scanVolumePath(path)   // ignored disk → preview what's lurking
        }
    }

    func volumeUnmounted(_ path: String) {
        stopWatching(path)
        // Don't keep stale scan results for a detached disk.
        scanResults.removeValue(forKey: (path as NSString).lastPathComponent)
    }

    /// Ghosts found by scans that are still sitting on mounted disks.
    func lurkingCount() -> Int {
        let mounted = Set(ghostProneVolumes().map(\.name))
        return scanResults
            .filter { mounted.contains($0.key) }
            .values
            .reduce(0) { $0 + $1.count }
    }

    // MARK: Sweeps & scans

    /// Sweep, then preview-scan what's left. Used at mount / startup.
    func sweepAndScan(_ path: String) {
        let label = (path as NSString).lastPathComponent
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self, self.enabled else { return }
            let batch = Batch(hardDelete: !self.safetyNet, label: label)
            let swept = Sweeper.sweep(path, batch: batch)
            self.commit(batch, count: swept)
            let r = Scanner.scan(path)
            DispatchQueue.main.async {
                self.scanResults[label] = ScanResult(count: r.count, bytes: r.bytes, date: Date())
            }
        }
    }

    /// Preview only — counts ghost files without touching anything.
    func scanVolumePath(_ path: String) {
        let label = (path as NSString).lastPathComponent
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let r = Scanner.scan(path)
            DispatchQueue.main.async {
                self?.scanResults[label] = ScanResult(count: r.count, bytes: r.bytes, date: Date())
                if r.count > 0 {
                    ActivityLog.shared.record("scan \(label): \(r.count) ghost\(r.count == 1 ? "" : "s"), \(Format.bytes(r.bytes))")
                } else {
                    ActivityLog.shared.record("scan \(label): clean ✓")
                }
            }
        }
    }

    func sweepVolumePath(_ path: String) {
        let label = (path as NSString).lastPathComponent
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self, self.enabled else { return }
            let batch = Batch(hardDelete: !self.safetyNet, label: label)
            let n = Sweeper.sweep(path, batch: batch)
            self.commit(batch, count: n)
        }
    }

    func sweepArbitraryFolder(_ path: String) {
        let label = (path as NSString).lastPathComponent
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let batch = Batch(hardDelete: !self.safetyNet, label: label)
            let n = Sweeper.sweep(path, batch: batch, allowMacOSXDirs: true)
            self.commit(batch, count: n)
        }
    }

    private func commit(_ batch: Batch, count: Int) {
        batch.finalize()
        guard count > 0 else { return }
        DispatchQueue.main.async { [weak self] in
            self?.sessionRemoved += count
            let lifetime = UserDefaults.standard.integer(forKey: "lifetimeRemoved") + count
            UserDefaults.standard.set(lifetime, forKey: "lifetimeRemoved")
            if !batch.taken.isEmpty {
                ActivityLog.shared.record("→ batch of \(count) in safety net")
            } else {
                ActivityLog.shared.record("→ deleted \(count) (safety net off)")
            }
        }
    }

    // MARK: FSEvents

    private func startWatching(_ path: String) {
        guard streams[path] == nil else { return }

        var context = FSEventStreamContext(
            version: 0,
            info: UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque()),
            retain: nil, release: nil, copyDescription: nil)

        let callback: FSEventStreamCallback = { _, info, _, eventPaths, _, _ in
            guard let info = info else { return }
            let manager = Unmanaged<VolumeManager>.fromOpaque(info).takeUnretainedValue()
            let paths = (unsafeBitCast(eventPaths, to: CFArray.self) as NSArray)
                .compactMap { $0 as? String }
            manager.handleFSEvents(paths)
        }

        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            [path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.3,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes |
                                     kFSEventStreamCreateFlagFileEvents |
                                     kFSEventStreamCreateFlagNoDefer)
        ) else { return }

        let queue = DispatchQueue(label: "ghostclean.events \(path)", qos: .utility)
        FSEventStreamSetDispatchQueue(stream, queue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamRelease(stream)
            return
        }
        streams[path] = (stream, queue)
    }

    private func stopWatching(_ path: String) {
        guard let (stream, _) = streams.removeValue(forKey: path) else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }

    private func stopAll() {
        for path in Array(streams.keys) { stopWatching(path) }
    }

    func handleFSEvents(_ paths: [String]) {
        guard enabled, !isRestoring, !paths.isEmpty else { return }
        // Quiet period after a restore (also set by the --restore-last CLI).
        if Date().timeIntervalSince1970 < UserDefaults.standard.double(forKey: "suppressUntil") {
            return
        }
        let comps = (paths[0] as NSString).pathComponents
        let label = comps.count > 2 ? comps[2] : "disk"

        let batch = Batch(hardDelete: !safetyNet, label: label)
        var n = 0
        for path in paths {
            let name = (path as NSString).lastPathComponent
            guard Ghost.isGhost(name) else { continue }
            if batch.take(URL(fileURLWithPath: path)) { n += 1 }
        }
        guard n > 0 else { batch.finalize(); return }
        commit(batch, count: n)
    }

    // MARK: .DS_Store prevention (system defaults)

    private var weSetDSDefaults: Bool {
        get { UserDefaults.standard.bool(forKey: "weSetDSDefaults") }
        set { UserDefaults.standard.set(newValue, forKey: "weSetDSDefaults") }
    }

    private static let dsKeys = ["DSDontWriteUSBStores", "DSDontWriteNetworkStores"]

    func applyDSStorePrevention(_ on: Bool) {
        if on {
            var changed = false
            for key in Self.dsKeys where !readDefault(key) {
                run("/usr/bin/defaults",
                    ["write", "com.apple.desktopservices", key, "-bool", "true"])
                changed = true
            }
            if changed { weSetDSDefaults = true }
        } else if weSetDSDefaults {
            for key in Self.dsKeys {
                run("/usr/bin/defaults",
                    ["write", "com.apple.desktopservices", key, "-bool", "false"])
            }
            weSetDSDefaults = false
        }
    }

    private func readDefault(_ key: String) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        p.arguments = ["read", "com.apple.desktopservices", key]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        do { try p.run() } catch { return false }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return false }
        return String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) == "1"
    }

    @discardableResult
    private func run(_ cmd: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: cmd)
        p.arguments = args
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
}

// MARK: - App delegate / menu

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Single-instance guard (only meaningful when running as a bundle).
        if let bid = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: bid).count > 1 {
            NSApplication.shared.terminate(self)
            return
        }

        NSApplication.shared.setActivationPolicy(.accessory)

        if statusItem.button != nil {
            updateIcon()
        }

        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu

        VolumeManager.shared.startup()

        // Fully automatic: register as a login item on first launch.
        if #available(macOS 13.0, *) {
            let d = UserDefaults.standard
            if !d.bool(forKey: "loginAutoTried") {
                d.set(true, forKey: "loginAutoTried")
                try? SMAppService.mainApp.register()
            }
        }

        rebuildMenu()
    }

    // MARK: Menu

    /// Menu bar icon: the 👻 emoji rendered as a dark template glyph —
    /// black on a light menu bar, white on a dark one, centered in its
    /// slot. Dimmed while paused so the state stays clear at a glance.
    private func updateIcon() {
        guard let button = statusItem.button else { return }
        let on = VolumeManager.shared.enabled

        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size)
        img.lockFocus()
        let str = NSAttributedString(string: "👻",
                                     attributes: [.font: NSFont.systemFont(ofSize: 14)])
        let ts = str.size()
        str.draw(at: NSPoint(x: (size.width - ts.width) / 2,
                             y: (size.height - ts.height) / 2))
        img.unlockFocus()
        img.isTemplate = true
        img.size = size

        button.image = img
        button.imagePosition = .imageOnly
        button.title = ""
        button.alphaValue = on ? 1.0 : 0.35
        button.toolTip = on ? "Ghostbusters — watching for ghost files"
                            : "Ghostbusters — paused"
    }

    func menuNeedsUpdate(_ menu: NSMenu) { rebuildMenu() }

    private func rebuildMenu() {
        let vm = VolumeManager.shared
        menu.removeAllItems()

        func add(_ title: String, action: Selector? = nil, key: String = "",
                 enabled: Bool = true, state: NSControl.StateValue = .off, rep: Any? = nil,
                 firstResponder: Bool = false) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.isEnabled = enabled
            item.state = state
            item.representedObject = rep
            if action != nil && !firstResponder { item.target = self }
            menu.addItem(item)
        }

        // Status (two quiet lines)
        add("👻 Ghostbusters", enabled: false)
        let lifetime = UserDefaults.standard.integer(forKey: "lifetimeRemoved")
        let watched = vm.watchableVolumes().count
        add(vm.enabled ? "Busted \(lifetime) · watching \(watched) disk\(watched == 1 ? "" : "s")"
                       : "Busted \(lifetime) · paused",
            enabled: false)

        menu.addItem(.separator())

        // The two everyday actions
        add("Auto-clean ghost files",
            action: #selector(toggleWatch(_:)),
            state: vm.enabled ? .on : .off)
        add("Scan all disks (preview)", action: #selector(scanAll(_:)))

        menu.addItem(.separator())

        // One line per disk, actions tucked into its submenu
        let vols = vm.ghostProneVolumes()
        if vols.isEmpty {
            add("No ghost-prone disks mounted", enabled: false)
        } else {
            for v in vols {
                var title = "\(v.name)  (\(v.type))"
                if let r = vm.scanResults[v.name] {
                    title += r.count > 0
                        ? " — \(r.count) ghost\(r.count == 1 ? "" : "s"), \(Format.bytes(r.bytes))"
                        : " — clean ✓"
                }
                let volItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                let sub = NSMenu()

                let scan = NSMenuItem(title: "Scan (preview)",
                                      action: #selector(scanVolume(_:)), keyEquivalent: "")
                scan.target = self
                scan.representedObject = v
                sub.addItem(scan)

                let sweep = NSMenuItem(title: "Sweep now",
                                       action: #selector(sweepVolume(_:)), keyEquivalent: "")
                sweep.target = self
                sweep.representedObject = v
                sub.addItem(sweep)

                let watch = NSMenuItem(title: vm.isWatchable(v) ? "Ignore this disk"
                                                                : "Watch this disk",
                                       action: #selector(toggleVolumeWatch(_:)), keyEquivalent: "")
                watch.target = self
                watch.representedObject = v
                sub.addItem(watch)

                volItem.submenu = sub
                menu.addItem(volItem)
            }
        }

        // Undo — only shown when there's something to undo
        if let batch = Bin.latestBatch() {
            menu.addItem(.separator())
            add("Restore last batch (\(Bin.entryCount(of: batch)))",
                action: #selector(restoreLastBatch(_:)))
        }

        menu.addItem(.separator())

        // Everything rare lives here
        let options = NSMenuItem(title: "Options…", action: nil, keyEquivalent: "")
        let opt = NSMenu()
        func optAdd(_ title: String, action: Selector, state: NSControl.StateValue = .off) {
            let it = NSMenuItem(title: title, action: action, keyEquivalent: "")
            it.target = self
            it.state = state
            opt.addItem(it)
        }
        if #available(macOS 13.0, *) {
            optAdd("Start at Login", action: #selector(toggleLogin(_:)),
                   state: SMAppService.mainApp.status == .enabled ? .on : .off)
        }
        optAdd("Safety net (undo for 48 h)", action: #selector(toggleSafetyNet(_:)),
               state: vm.safetyNet ? .on : .off)
        optAdd("Clean all disks now", action: #selector(cleanNow(_:)))
        optAdd("Clean a folder…", action: #selector(cleanFolder(_:)))
        optAdd("Open safety net folder", action: #selector(openBin(_:)))
        opt.addItem(.separator())
        optAdd("Uninstall Ghostbusters…", action: #selector(uninstallApp(_:)))
        options.submenu = opt
        menu.addItem(options)

        add("Quit Ghostbusters", action: #selector(NSApplication.terminate(_:)),
            key: "q", firstResponder: true)
    }

    // MARK: Actions

    @objc private func toggleWatch(_ sender: NSMenuItem) {
        VolumeManager.shared.enabled.toggle()
        updateIcon()
        rebuildMenu()
    }

    @objc private func toggleSafetyNet(_ sender: NSMenuItem) {
        VolumeManager.shared.safetyNet.toggle()
        rebuildMenu()
    }

    @objc private func toggleLogin(_ sender: NSMenuItem) {
        guard #available(macOS 13.0, *) else { return }
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            NSSound.beep()
        }
        rebuildMenu()
    }

    @objc private func toggleVolumeWatch(_ sender: NSMenuItem) {
        guard let v = sender.representedObject as? VolumeManager.VolumeInfo else { return }
        var ignored = VolumeManager.shared.ignoredVolumes
        if ignored.contains(v.name) {
            ignored.removeAll { $0 == v.name }
        } else {
            ignored.append(v.name)
        }
        VolumeManager.shared.ignoredVolumes = ignored
        if ignored.contains(v.name) {
            // Stop watching immediately; leave files alone.
        } else if VolumeManager.shared.enabled {
            VolumeManager.shared.volumeMounted(v.path)
        }
        rebuildMenu()
    }

    @objc private func scanAll(_ sender: NSMenuItem) {
        for v in VolumeManager.shared.ghostProneVolumes() {
            VolumeManager.shared.scanVolumePath(v.path)
        }
    }

    @objc private func scanVolume(_ sender: NSMenuItem) {
        guard let v = sender.representedObject as? VolumeManager.VolumeInfo else { return }
        VolumeManager.shared.scanVolumePath(v.path)
    }

    @objc private func cleanNow(_ sender: NSMenuItem) {
        for v in VolumeManager.shared.watchableVolumes() {
            VolumeManager.shared.sweepVolumePath(v.path)
        }
    }

    @objc private func sweepVolume(_ sender: NSMenuItem) {
        guard let v = sender.representedObject as? VolumeManager.VolumeInfo else { return }
        VolumeManager.shared.sweepVolumePath(v.path)
    }

    @objc private func cleanFolder(_ sender: NSMenuItem) {
        NSApplication.shared.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Clean"
        panel.message = "Pick a folder to strip ghost files from"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        VolumeManager.shared.sweepArbitraryFolder(url.path)
    }

    @objc private func restoreLastBatch(_ sender: NSMenuItem) {
        guard let batch = Bin.latestBatch() else { return }
        UserDefaults.standard.set(Date().timeIntervalSince1970 + 10, forKey: "suppressUntil")
        VolumeManager.shared.isRestoring = true
        DispatchQueue.global(qos: .userInitiated).async {
            let n = Bin.restore(batch)
            DispatchQueue.main.async {
                if n > 0 {
                    ActivityLog.shared.record("restored \(n) file\(n == 1 ? "" : "s") from safety net")
                }
            }
            // Keep the watcher quiet for a moment so restored files stay.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                VolumeManager.shared.isRestoring = false
            }
        }
        rebuildMenu()
    }

    @objc private func openBin(_ sender: NSMenuItem) {
        Config.ensureDirs()
        NSWorkspace.shared.open(Config.binRoot)
    }

    /// One-click removal: undoes everything the app ever changed, then the
    /// app deletes itself after quitting. Files on disks are never touched.
    @objc private func uninstallApp(_ sender: NSMenuItem) {
        NSApplication.shared.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Remove Ghostbusters?"
        alert.informativeText = "This stops the watcher, restores the Finder defaults Ghostbusters changed, removes the login item, and deletes the app, its settings and its safety net (pending restorations are lost). Files on your disks are not touched."
        alert.addButton(withTitle: "Remove & Quit")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        // Undo system-facing changes while we're still alive.
        if #available(macOS 13.0, *) {
            try? SMAppService.mainApp.unregister()
        }
        VolumeManager.shared.applyDSStorePrevention(false)

        // A detached cleanup waits for this process to exit, then removes
        // preferences, support files and the app bundle itself.
        let pid = ProcessInfo.processInfo.processIdentifier
        let support = Config.supportDir.path
        let bundle = Bundle.main.bundleURL.path
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ghostbusters-uninstall.sh")
        let script = """
        while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
        /usr/bin/defaults delete local.ghostbusters.app 2>/dev/null || true
        rm -rf '\(support)' '\(bundle)' '\(tmp.path)'
        """
        try? script.write(to: tmp, atomically: true, encoding: .utf8)

        let cleanup = Process()
        cleanup.executableURL = URL(fileURLWithPath: "/bin/bash")
        cleanup.arguments = [tmp.path]
        do { try cleanup.run() } catch { return }

        NSApplication.shared.terminate(self)
    }
}

// MARK: - Main

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
