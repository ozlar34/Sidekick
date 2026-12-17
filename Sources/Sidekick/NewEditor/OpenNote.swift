import Foundation

/// Decides when a scheduled save fires. The app uses `TaskSaveScheduler` (500 ms debounce); tests
/// use a scheduler that fires on command, so no test waits on a clock.
@MainActor
protocol SaveScheduling: AnyObject {
    /// Replaces any scheduled work with `work`.
    func schedule(_ work: @escaping @MainActor () -> Void)
    func cancel()
}

/// Debounce: the work runs once `interval` has passed without another `schedule`.
@MainActor
final class TaskSaveScheduler: SaveScheduling {
    private let interval: TimeInterval
    private var task: Task<Void, Never>?

    init(interval: TimeInterval = 0.5) { self.interval = interval }

    func schedule(_ work: @escaping @MainActor () -> Void) {
        task?.cancel()
        task = Task { [interval] in
            try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            guard !Task.isCancelled else { return }
            work()
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }
}

/// One note the user works on: its text and undo history (`content`), its disk baseline, its dirty
/// state, its save debounce and its failure state. It is the only writer of this note's content.
/// The view layer hosts `content` in the text view and observes the published state; the note text
/// never travels through view state.
///
/// A file that cannot be read gives the `.unreadable` state: the text view is read-only and there is
/// no save path.
@MainActor
final class OpenNote: ObservableObject {
    enum State: Equatable {
        case editable
        case unreadable(message: String)
    }

    /// Writes title and markdown to the notes folder (the store's conditional `save`). `baseline` is the
    /// file's bytes as this note last read or wrote them; the store refuses with `.conflict` when they differ.
    /// Returns the title the note has afterwards: the requested one, or with a number suffix when the
    /// name was taken.
    typealias Save = (_ title: String, _ markdown: String, _ baseline: Data) async throws -> String

    let id: UUID
    let content: NoteContent
    /// Where the file lives. The store updates it when a title change renames the file.
    var fileURL: URL

    @Published private(set) var state: State = .editable
    /// True while the text or title differs from what is on disk.
    @Published private(set) var isDirty = false
    /// True after a save failed, until a save succeeds. The note stays dirty meanwhile.
    @Published private(set) var saveFailed = false

    /// True while the file on disk was changed by another process and this note has unsaved edits: the
    /// banner offers `reload()` and `keepMine()`. Nothing is written while it is set.
    @Published private(set) var hasConflict = false

    /// Called when `isDirty` changes (the panel's unsaved dot).
    var onDirtyChange: ((Bool) -> Void)?

    /// The note's title as the title field shows it: the filename without ".md". It changes when a
    /// committed edit renames the file (the real name may carry a number suffix).
    @Published private(set) var title: String
    /// Disk baseline: what the app last read from or wrote to the file.
    private var baselineMarkdown = ""
    private var baselineData = Data()
    private var baselineTitle: String
    private let scheduler: SaveScheduling
    private let save: Save
    private var inFlight: Task<Void, Never>?

    init(id: UUID, title: String, fileURL: URL, scheduler: SaveScheduling? = nil, draft: Bool = false, save: @escaping Save) {
        self.id = id
        self.title = title
        self.baselineTitle = title
        self.fileURL = fileURL
        self.scheduler = scheduler ?? TaskSaveScheduler()
        self.save = save
        self.content = NoteContent()
        content.onEdit = { [weak self] _ in self?.contentDidChange() }
        if !draft { loadFromDisk() }
    }

    var markdown: String { content.markdown }

    // MARK: Reading

    /// Reloads the note from its file (external change, explicit reload). Drops the undo history.
    func reload() {
        scheduler.cancel()
        hasConflict = false
        loadFromDisk()
    }

    private func loadFromDisk() {
        do {
            let data = try Data(contentsOf: fileURL)
            guard let text = String(data: data, encoding: .utf8) else {
                enterUnreadable("\u{201C}\(fileURL.lastPathComponent)\u{201D} is not valid UTF-8 text, so Sidekick shows it read-only and never changes it.")
                return
            }
            baselineMarkdown = text
            baselineData = data
            title = fileURL.deletingPathExtension().lastPathComponent   // an unsaved title draft is dropped with the edits
            baselineTitle = title
            content.isEditable = true
            content.reload(markdown: text)
            state = .editable
            setDirty(false)
        } catch {
            enterUnreadable("\u{201C}\(fileURL.lastPathComponent)\u{201D} could not be read (\(error.localizedDescription)), so Sidekick shows it read-only and never changes it.")
        }
    }

    /// The watcher saw this note's file change. Unsaved edits: raise the conflict banner. None: reload
    /// silently. Bytes equal to the baseline are the echo of this note's own save and mean nothing.
    func externalChange() async {
        await inFlight?.value
        guard case .editable = state, let onDisk = try? Data(contentsOf: fileURL), onDisk != baselineData else { return }
        if isDirty { hasConflict = true } else { reload() }
    }

    /// "Keep mine": accept the file as it is now as the baseline and save this note's text over it.
    func keepMine() async {
        guard case .editable = state else { return }
        if let onDisk = try? Data(contentsOf: fileURL) { baselineData = onDisk }
        hasConflict = false
        await flush()
    }

    private func enterUnreadable(_ message: String) {
        content.isEditable = false
        content.reload(markdown: "")
        state = .unreadable(message: message)
        setDirty(false)
    }

    // MARK: Editing and saving

    /// The title field's text while the user types. It renames nothing and schedules no save: the file
    /// is renamed when the edit is committed (`commitTitle`).
    func setTitle(_ newTitle: String) {
        guard case .editable = state, newTitle != title else { return }
        title = newTitle
        setDirty(markdown != baselineMarkdown || title != baselineTitle)
    }

    private func contentDidChange() {
        guard case .editable = state else { return }
        stateChanged()
    }

    /// Dirty follows the baseline: back at the baseline means no save is scheduled.
    private func stateChanged() {
        if markdown == baselineMarkdown && title == baselineTitle {
            scheduler.cancel()
            setDirty(false)
        } else {
            setDirty(true)
            scheduler.schedule { [weak self] in
                guard let self else { return }
                Task { await self.saveNow() }
            }
        }
    }

    /// Saves now (note switch, panel dismiss, quit) and returns when the write has finished,
    /// including a save that was already running.
    func flush() async {
        scheduler.cancel()
        await saveNow()
    }

    func retrySave() async { await flush() }

    /// The store moved the file (to another folder, or with its folder). The title follows when the move had to change
    /// it (that name was taken there), except over a title the user is typing.
    func fileMoved(to url: URL, title newTitle: String) {
        fileURL = url
        if title == baselineTitle { title = newTitle }
        baselineTitle = newTitle
    }

    /// The title field was committed (Return or focus left it): rename now.
    func commitTitle() async { await flush() }

    private func saveNow() async {
        let previous = inFlight
        let run = Task { @MainActor in
            await previous?.value
            await self.writeIfNeeded()
        }
        inFlight = run
        await run.value
    }

    private func writeIfNeeded() async {
        guard case .editable = state, !hasConflict else { return }
        let text = markdown, currentTitle = title
        guard text != baselineMarkdown || currentTitle != baselineTitle else { return }
        do {
            let resolved = try await save(currentTitle, text, baselineData)
            baselineData = Data(text.utf8)
            baselineMarkdown = text
            baselineTitle = resolved
            // The real name wins (a taken name got a suffix), unless the user has typed another title since.
            if title == currentTitle { title = resolved }
            saveFailed = false
        } catch NoteStoreError.conflict {
            NSLog("[Sidekick] \(fileURL.lastPathComponent) changed on disk since it was loaded; save refused")
            hasConflict = true
            return
        } catch {
            NSLog("[Sidekick] save failed for \(fileURL.lastPathComponent): \(error.localizedDescription)")
            saveFailed = true
            return
        }
        // Typing during the write: still dirty, and its own save is already scheduled.
        setDirty(markdown != baselineMarkdown || title != baselineTitle)
    }

    private func setDirty(_ dirty: Bool) {
        guard isDirty != dirty else { return }
        isDirty = dirty
        onDirtyChange?(dirty)
    }
}
