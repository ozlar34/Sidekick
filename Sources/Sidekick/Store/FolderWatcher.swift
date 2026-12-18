import Foundation
import Dispatch
import CoreServices

/// Directory-level file-system watcher built on `DispatchSource.makeFileSystemObjectSource`. A source reports only
/// its own directory, so the notes folder and each folder in it have one.
/// Debounces bursts (150ms) and bridges vnode events to an `AsyncStream<FolderEvent>`.
///
/// Pattern sources:
///   - SwiftRocks: dispatchsource-detecting-changes-in-files-and-folders-in-swift
///   - GianniCarlo/DirectoryWatcher (O_EVTONLY + cancelHandler protocol)
///
/// Directory events catch replacements and renames. A file-level FSEvents stream
/// also wakes the same snapshot comparison for writes inside existing files.
/// What the watcher compares between two looks at the folder: per `.md` file (by its path, see `NotePath`), its change
/// time and size. A folder is listed as "Work/", so an added, removed or renamed folder is a change too.
enum FolderSnapshot {
    struct Stamp: Equatable {
        let mtime: Date
        let size: Int
    }

    static func take(_ folder: URL) -> [String: Stamp] {
        var result = files(in: folder, subfolder: nil)
        for name in (try? FileOps.subfolders(of: folder)) ?? [] {
            result[name + "/"] = Stamp(mtime: .distantPast, size: 0)
            result.merge(files(in: folder.appendingPathComponent(name), subfolder: name)) { first, _ in first }
        }
        return result
    }

    private static func files(in folder: URL, subfolder: String?) -> [String: Stamp] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                 options: [.skipsHiddenFiles])) ?? []
        var result: [String: Stamp] = [:]
        for url in urls where url.pathExtension == "md" {
            let v = try? url.resourceValues(forKeys: Set(keys))
            guard v?.isRegularFile == true else { continue }
            result[NotePath.join(subfolder, url.lastPathComponent)] = Stamp(mtime: v?.contentModificationDate ?? .distantPast, size: v?.fileSize ?? 0)
        }
        return result
    }

    /// Files added, removed or changed between two snapshots.
    static func changedFiles(from old: [String: Stamp], to new: [String: Stamp]) -> Set<String> {
        Set(old.keys).union(new.keys).filter { old[$0] != new[$0] }
    }
}

final class FolderWatcher {

    // MARK: - Public API

    let events: AsyncStream<FolderEvent>

    // MARK: - Lifecycle

    private let url: URL
    private let queue = DispatchQueue(label: "sidekick.folderwatcher", qos: .utility)
    private var source: DispatchSourceFileSystemObject?
    private var fileEvents: FSEventStreamRef?
    /// One source per folder in the notes folder, by name. Touched on `queue` and by `stop()`, so behind a lock.
    private var subfolderSources: [String: DispatchSourceFileSystemObject] = [:]
    private var stopped = false
    private let lock = NSLock()
    private var debounceWorkItem: DispatchWorkItem?
    private var snapshot: [String: FolderSnapshot.Stamp] = [:]
    private let continuation: AsyncStream<FolderEvent>.Continuation
    private let debounce: DispatchTimeInterval = .milliseconds(150)  // 150ms coalesces the burst of an atomic write

    init(url: URL) {
        self.url = url
        (events, continuation) = AsyncStream.makeStream(of: FolderEvent.self)
        continuation.onTermination = { [weak self] _ in self?.stop() }
    }

    func start() throws {
        guard let src = makeSource(url) else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        snapshot = FolderSnapshot.take(url)
        watchFileWrites()
        src.setEventHandler { [weak self] in self?.scheduleEmit() }
        src.resume()
        self.source = src
        queue.async { [weak self] in self?.watchSubfolders() }
    }

    /// One stream for the whole library, so a large library needs no open descriptor
    /// per note. The stream retains only a weak link to this watcher while callbacks drain.
    private final class Observer {
        weak var owner: FolderWatcher?
        init(_ watcher: FolderWatcher) { owner = watcher }
    }

    private func watchFileWrites() {
        let observer = Observer(self)
        var context = FSEventStreamContext(version: 0,
            info: Unmanaged.passUnretained(observer).toOpaque(),
            retain: { _ = Unmanaged<Observer>.fromOpaque($0!).retain(); return $0 },
            release: { Unmanaged<Observer>.fromOpaque($0!).release() }, copyDescription: nil)
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        let callback: FSEventStreamCallback = { _, info, count, _, flags, _ in
            guard let info else { return }
            let mask = FSEventStreamEventFlags(kFSEventStreamEventFlagItemModified | kFSEventStreamEventFlagMustScanSubDirs)
            for i in 0..<count where flags[i] & mask != 0 {
                Unmanaged<Observer>.fromOpaque(info).takeUnretainedValue().owner?.scheduleEmit()
                break
            }
        }
        let paths = [url.resolvingSymlinksInPath().path] as CFArray
        let stream = withExtendedLifetime(observer) {
            FSEventStreamCreate(nil, callback, &context, paths, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.1, flags)
        }
        guard let stream else {
            NSLog("[Sidekick] Could not create file change stream. Watching directories only.")
            return
        }
        FSEventStreamSetDispatchQueue(stream, queue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            NSLog("[Sidekick] File change stream unavailable. Watching directories only.")
            return
        }
        fileEvents = stream
    }

    /// nil (with `errno` set) when the directory cannot be opened. The caller sets the event handler and resumes it.
    private func makeSource(_ directory: URL) -> DispatchSourceFileSystemObject? {
        let fd = open(directory.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .delete, .rename, .extend], queue: queue)
        src.setCancelHandler { close(fd) }
        return src
    }

    /// Runs on `queue`. Gives each folder that has no source one, and drops the sources of folders that are gone. A new
    /// source may have missed a write just before it, so the folder is compared once more.
    private func watchSubfolders() {
        guard let names = try? FileOps.subfolders(of: url) else { return }
        lock.lock(); defer { lock.unlock() }
        guard !stopped else { return }
        for (name, src) in subfolderSources where !names.contains(name) {
            src.cancel()
            subfolderSources[name] = nil
        }
        for name in names where subfolderSources[name] == nil {
            guard let src = makeSource(url.appendingPathComponent(name)) else { continue }
            src.setEventHandler { [weak self, weak src] in
                guard let self else { return }
                // The directory moved or went away: this source follows the old one, so the next look opens the path again.
                if let src, !src.data.isDisjoint(with: [.delete, .rename]) {
                    src.cancel()
                    self.lock.lock()
                    if self.subfolderSources[name] === src { self.subfolderSources[name] = nil }
                    self.lock.unlock()
                }
                self.scheduleEmit()
            }
            src.resume()
            subfolderSources[name] = src
            scheduleEmit()
        }
    }

    func stop() {
        lock.lock()
        guard !stopped else { lock.unlock(); return }
        stopped = true
        source?.cancel()
        source = nil
        subfolderSources.values.forEach { $0.cancel() }
        subfolderSources = [:]
        lock.unlock()
        if let fileEvents {
            FSEventStreamStop(fileEvents)
            FSEventStreamInvalidate(fileEvents)
            FSEventStreamRelease(fileEvents)
            self.fileEvents = nil
        }
        continuation.finish()
    }

    // MARK: - Event pump

    private func scheduleEmit() {
        debounceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            // Runs on `queue`, like every other touch of `snapshot`.
            guard let self, !self.lock.withLock({ self.stopped }) else { return }
            self.watchSubfolders()   // before the look, so a write after it raises an event
            let now = FolderSnapshot.take(self.url)
            let changed = FolderSnapshot.changedFiles(from: self.snapshot, to: now)
            self.snapshot = now
            // A folder that vanished or was renamed shows as every file gone: still a change.
            if !changed.isEmpty { self.continuation.yield(.filesChanged(changed)) }
        }
        debounceWorkItem = work
        queue.asyncAfter(deadline: .now() + debounce, execute: work)
    }

    deinit { stop() }
}
