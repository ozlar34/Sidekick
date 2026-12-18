import AppKit
import SwiftUI

/// The panel is anchored to the right of the display. Keep the question outside its
/// left edge, moving the pointer independently when the row is near a screen edge.
struct DeletePopoverPlacement {
    static let size = CGSize(width: 266, height: 116)
    let frame: CGRect
    let pointerY: CGFloat?

    init(panel: CGRect, anchorY: CGFloat, screen: CGRect) {
        let safe = screen.insetBy(dx: 6, dy: 6)
        let size = Self.size
        let left = panel.minX - size.width - 3
        let fitsLeft = left >= safe.minX
        // On very small displays float over the panel instead of pointing at the wrong note.
        let x = fitsLeft ? left : min(safe.maxX - size.width, panel.midX - size.width / 2)
        let y = min(safe.maxY - size.height, max(safe.minY, (anchorY - size.height / 2).rounded()))
        frame = CGRect(origin: CGPoint(x: max(x, safe.minX), y: y), size: size)
        pointerY = fitsLeft ? min(size.height - 27, max(27, frame.maxY - anchorY)) : nil
    }
}

/// A non-key child keeps the editor selection and the search field intact. It never
/// takes the keyboard, including during a headless capture.
final class DeleteNotePopover: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    private let placement: DeletePopoverPlacement

    init(note: Note, parent: NSPanel, anchorY: CGFloat, cancel: @escaping () -> Void, confirm: @escaping () -> Void) {
        placement = DeletePopoverPlacement(panel: parent.frame, anchorY: anchorY,
                                           screen: parent.screen?.visibleFrame ?? parent.frame)
        super.init(contentRect: placement.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        isReleasedWhenClosed = false
        isMovable = false
        animationBehavior = .none
        hidesOnDeactivate = false
        level = parent.level
        HeadlessMode.hideIfOn(self)
        let view = DeleteCard(filename: note.filename, pointerY: placement.pointerY, cancel: cancel, confirm: confirm)
        contentView = CardHost(rootView: view)
    }

    private var offset: CGFloat { Glide.reduced(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) ? 0 : 6 }

    func present(beside panel: NSPanel) {
        alphaValue = 0
        setFrame(placement.frame.offsetBy(dx: offset, dy: 0), display: false)
        panel.addChildWindow(self, ordered: .above)
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = offset == 0 ? 0.06 : Glide.duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().setFrame(placement.frame, display: true)
            animator().alphaValue = 1
        }
    }

    func dismiss() {
        ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = offset == 0 ? 0.06 : 0.11
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            animator().setFrame(placement.frame.offsetBy(dx: offset, dy: 0), display: true)
            animator().alphaValue = 0
        } completionHandler: {
            self.parent?.removeChildWindow(self)
            self.orderOut(nil)
        }
    }
}

private final class CardHost: NSHostingView<DeleteCard> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct DeleteCard: View {
    let filename: String
    let pointerY: CGFloat?
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        let shape = CardShape(pointerY: pointerY)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "trash")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.red)
                    .frame(width: 34, height: 34)
                    .background(.red.opacity(0.11), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Delete note?").font(.system(size: 14, weight: .semibold))
                    Text(filename)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .truncationMode(.middle)
                        .help(filename)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)
            HStack(spacing: 8) {
                Button("Cancel", action: cancel)
                    .buttonStyle(CardButtonStyle(destructive: false))
                    .frame(width: 91)
                    .help("Cancel (Esc)")
                Button("Move to Trash", role: .destructive, action: confirm)
                    .buttonStyle(CardButtonStyle(destructive: true))
            }
            .padding(.top, 9)
        }
        .padding(14)
        .padding(.trailing, pointerY == nil ? 0 : 9)
        .frame(width: DeletePopoverPlacement.size.width, height: DeletePopoverPlacement.size.height)
        .background(Color(.windowBackgroundColor), in: shape)
        .overlay(shape.stroke(Color.primary.opacity(0.13), lineWidth: 1))
    }
}

private struct CardButtonStyle: ButtonStyle {
    let destructive: Bool
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(destructive ? Color.white : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 28)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(destructive ? Color(red: 0.81, green: 0.18, blue: 0.19) : Color.primary.opacity(0.08))
                    .overlay(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(
                        configuration.isPressed ? 0.17 : hovered ? 0.07 : 0)))
            }
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.1), value: hovered)
            .onHover { hovered = $0 }
    }
}

private struct CardShape: Shape {
    let pointerY: CGFloat?

    func path(in rect: CGRect) -> Path {
        let body = rect.insetBy(dx: 0.5, dy: 0.5)
        guard let y = pointerY else { return Path(roundedRect: body, cornerRadius: 15) }
        let x = body.maxX - 9
        var path = Path()
        path.move(to: CGPoint(x: x, y: y - 11))
        path.addCurve(to: CGPoint(x: x + 8, y: y - 1.5),
                      control1: CGPoint(x: x, y: y - 7), control2: CGPoint(x: x + 5, y: y - 4))
        path.addQuadCurve(to: CGPoint(x: x + 8, y: y + 1.5), control: CGPoint(x: x + 10, y: y))
        path.addCurve(to: CGPoint(x: x, y: y + 11),
                      control1: CGPoint(x: x + 5, y: y + 4), control2: CGPoint(x: x, y: y + 7))
        let corners = [CGPoint(x: x, y: body.maxY), CGPoint(x: body.minX, y: body.maxY),
                       CGPoint(x: body.minX, y: body.minY), CGPoint(x: x, y: body.minY)]
        for (corner, next) in zip(corners, corners.dropFirst() + [CGPoint(x: x, y: y - 11)]) {
            path.addArc(tangent1End: corner, tangent2End: next, radius: 15)
        }
        path.closeSubpath()
        return path
    }
}
