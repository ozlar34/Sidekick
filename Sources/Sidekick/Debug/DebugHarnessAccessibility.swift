#if DEBUG
import AppKit

extension DebugHarness {
    /// Read AppKit's own elements without enabling VoiceOver, changing focus, or
    /// requesting system accessibility permission. This cannot tell us what is spoken.
    func accessibilitySnapshot() throws -> [String: Any] {
        guard let panel, panel.isVisible else { throw fail("panel is hidden") }
        var elements: [[String: Any]] = []
        var visited = Set<ObjectIdentifier>()
        func visit(_ object: Any, depth: Int) {
            guard depth < 32, elements.count < 512,
                  let element = object as? NSObject,
                  visited.insert(ObjectIdentifier(element)).inserted else { return }
            // SwiftUI nodes implement individual accessibility selectors without
            // conforming to the entire NSAccessibilityProtocol.
            let ax: AnyObject = element
            let role = ax.accessibilityRole?()?.rawValue ?? ""
            var row: [String: Any] = ["role": role, "depth": depth]
            row["hidden"] = ax.isAccessibilityHidden?()
            row["isElement"] = ax.isAccessibilityElement?()
            row["label"] = ax.accessibilityLabel?()
            row["title"] = ax.accessibilityTitle?()
            row["help"] = ax.accessibilityHelp?()
            row["selected"] = ax.isAccessibilitySelected?()
            row["focused"] = ax.isAccessibilityFocused?()
            row["enabled"] = ax.isAccessibilityEnabled?()
            let children = ax.accessibilityChildren?() ?? []
            if role != "AXTextArea" {
                row["valueDescription"] = ax.accessibilityValueDescription?()
                let readValue: (() -> Any?)? = ax.accessibilityValue
                let value = readValue?()
                if let string = value as? String { row["value"] = String(string.prefix(256)) }
                if let number = value as? NSNumber { row["value"] = number }
            }
            elements.append(row)
            for child in children {
                visit(child, depth: depth + 1)
            }
        }
        visit(panel, depth: 0)
        return ["elements": elements]
    }
}
#endif
