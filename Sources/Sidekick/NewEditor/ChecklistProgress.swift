import AppKit
import NoteDocument
import SwiftUI

struct TaskCount: Equatable {
    private(set) var done = 0
    private(set) var total = 0
    var fraction: CGFloat { total > 0 ? CGFloat(done) / CGFloat(total) : 0 }
    var complete: Bool { total > 0 && done == total }
    var label: String { "\(done) of \(total)" }

    mutating func add(checked: Bool) {
        total += 1
        if checked { done += 1 }
    }

    static let completionColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.29, green: 0.87, blue: 0.68, alpha: 1)
            : NSColor(srgbRed: 0.03, green: 0.47, blue: 0.32, alpha: 1)
    }

    static let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    // Keep wrapping stable even when the completed count gains a digit.
    var width: CGFloat {
        20 + ceil(("\(total) of \(total)" as NSString).size(withAttributes: [.font: Self.font]).width)
    }
}

/// A heading starts a section. Unheaded tasks belong to the note header.
/// Count actual Markdown tasks, excluding the empty continuation created by Return.
struct ChecklistProgress: Equatable {
    var header = TaskCount()
    var sections: [Int: TaskCount] = [:]

    /// Only the heading whose count changed should animate alongside a checkbox.
    func changedSection(since previous: ChecklistProgress) -> Int? {
        sections.first { previous.sections[$0.key] != $0.value }?.key
    }

    init(blocks: [Block] = []) {
        var heading: Int?
        for (index, block) in blocks.enumerated() {
            switch block.kind {
            case .heading: heading = index
            case .checklist(let checked):
                guard block.runs.contains(where: { $0.text.contains { !$0.isWhitespace } }) else { continue }
                if let heading { sections[heading, default: TaskCount()].add(checked: checked) }
                else { header.add(checked: checked) }
            default: break
            }
        }
    }
}

/// Tasks before the first heading use the existing metadata line.
struct ChecklistBadge: View {
    let count: TaskCount
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if count.total > 0 {
            let pulse = count.complete && !Glide.reduced(reduceMotion)
            HStack(spacing: 6) {
                ZStack {
                    Circle().stroke(.primary.opacity(0.12), lineWidth: 2)
                    Circle().trim(from: 0, to: count.fraction)
                        .stroke(count.complete ? Color(nsColor: TaskCount.completionColor) : Color.accentColor, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(Glide.animation(reduceMotion: reduceMotion), value: count.fraction)
                }.frame(width: 13, height: 13)
                Text(count.label).font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(count.complete ? Color(nsColor: TaskCount.completionColor) : .secondary)
            }
            .fixedSize()
            .keyframeAnimator(initialValue: 1.0, trigger: count.complete) { badge, scale in
                badge.scaleEffect(pulse ? scale : 1)
            } keyframes: { _ in
                CubicKeyframe(1.06, duration: Glide.duration / 2)
                CubicKeyframe(1, duration: Glide.duration / 2)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(count.label) tasks completed")
        }
    }
}

struct NoteChecklistBadge: View {
    @ObservedObject var content: NoteContent
    var body: some View { ChecklistBadge(count: content.progress.header).id(ObjectIdentifier(content)) }
}

extension NoteLayoutManager {
    static func drawProgress(_ count: TaskCount, in rect: NSRect, fraction: CGFloat, pulse: CGFloat) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        if pulse > 0 {
            let transform = NSAffineTransform()
            transform.translateX(by: rect.midX, yBy: rect.midY)
            transform.scale(by: 1 + 0.06 * pulse)
            transform.translateX(by: -rect.midX, yBy: -rect.midY)
            transform.concat()
        }
        let center = NSPoint(x: rect.minX + 7, y: rect.midY)
        let track = NSBezierPath(ovalIn: NSRect(x: center.x - 6, y: center.y - 6, width: 12, height: 12))
        track.lineWidth = 2
        NSColor.labelColor.withAlphaComponent(0.13).setStroke()
        track.stroke()
        if fraction > 0 {
            let arc = NSBezierPath()
            arc.appendArc(withCenter: center, radius: 6, startAngle: -90, endAngle: -90 + 360 * fraction)
            arc.lineCapStyle = .round
            arc.lineWidth = 2
            (count.complete ? TaskCount.completionColor : .controlAccentColor).setStroke()
            arc.stroke()
        }
        let font = TaskCount.font
        let point = NSPoint(x: rect.minX + 20, y: center.y - (font.ascender - font.descender) / 2)
        (count.label as NSString).draw(at: point, withAttributes: [.font: font, .foregroundColor: count.complete ? TaskCount.completionColor : NSColor.secondaryLabelColor])
    }

    static func drawTask(in rect: NSRect, fill: CGFloat) {
        let dark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let green = dark ? NSColor(srgbRed: 0.22, green: 0.82, blue: 0.59, alpha: 1)
                         : NSColor(srgbRed: 0.04, green: 0.62, blue: 0.41, alpha: 1)
        if fill < 1 {
            let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 0.7, dy: 0.7))
            ring.lineWidth = 1.4
            NSColor.labelColor.withAlphaComponent(0.45 * (1 - fill)).setStroke()
            ring.stroke()
        }
        guard fill > 0 else { return }
        let inset = (1 - fill) * rect.width / 2
        green.setFill()
        NSBezierPath(ovalIn: rect.insetBy(dx: inset, dy: inset)).fill()
        let amount = max(0, (fill - 0.45) / 0.55)
        guard amount > 0 else { return }
        let check = NSBezierPath()
        let x = rect.midX, y = rect.midY
        check.move(to: NSPoint(x: x - 4, y: y))
        check.line(to: NSPoint(x: x - 1, y: y + 3))
        check.line(to: NSPoint(x: x + 4, y: y - 3.5))
        check.lineWidth = 1.9
        check.lineCapStyle = .round
        check.lineJoinStyle = .round
        (dark ? NSColor.black : .white).withAlphaComponent(amount).setStroke()
        check.stroke()
    }
}
