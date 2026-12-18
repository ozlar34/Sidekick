import AppKit
import SwiftUI

/// SwiftUI host of the new editor view. It shows an open note: the note's storage and undo history
/// are attached to the single text view, and edits flow to the open note, never through view state.
struct NoteEditorView: NSViewRepresentable {
    @ObservedObject var openNote: OpenNote
    @ObservedObject var controller: EditorController

    /// The scroll view that shows `tv`. It starts with no size; the pane gives it one.
    static func makeScrollView(for tv: NoteTextView) -> NSScrollView {
        let scrollView = NSScrollView(frame: .zero)
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = NSColor.textBackgroundColor
        scrollView.documentView = tv
        // The text view starts exactly as wide as the visible area. Its width autoresizing adds every later change of
        // the visible area to this width, so a different starting width stays as a constant error (in the app the
        // view kept the 100 pt it is made with, and text ran 100 pt under the panel's right edge).
        tv.setFrameSize(NSSize(width: scrollView.contentSize.width, height: tv.frame.height))
        return scrollView
    }

    func makeNSView(context: Context) -> NSScrollView {
        let tv = NoteTextView.make()
        let scrollView = Self.makeScrollView(for: tv)

        tv.attach(openNote.content)
        tv.onShiftTabAtStart = { [weak controller] in controller?.onShiftTabAtBodyStart?() }
        controller.textView = tv
        controller.selectionBubble.bind(to: tv, clip: scrollView.contentView)
        // attach queues the initial format state after this SwiftUI update has finished.
        tv.bindFormatState(to: controller, publishImmediately: false)
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let tv = nsView.documentView as? NoteTextView else { return }
        tv.isCovered = !context.environment.isEnabled
        tv.setAccessibilityLabel("Note body, \(openNote.title)")
        tv.attach(openNote.content)
        // An unreadable file keeps the view read-only; a reload that succeeded makes it editable again.
        tv.isEditable = openNote.content.isEditable
    }
}

/// Strip above the editor that explains why an open note is read-only. Empty for a readable note.
struct OpenNoteStatusView: View {
    @ObservedObject var openNote: OpenNote

    var body: some View {
        if case .unreadable(let message) = openNote.state {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                    Text(message)
                        .font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.yellow.opacity(0.12))
                Divider()
            }
        }
    }
}
