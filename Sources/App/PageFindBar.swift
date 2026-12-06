import AppKit

/// The find bar shown above the rendered page: a search field, "3 of 12",
/// previous/next arrows and Done. The window controller does the searching.
final class PageFindBar: NSVisualEffectView, NSSearchFieldDelegate {
    let field = NSSearchField()
    private let countLabel = NSTextField(labelWithString: "")
    private let arrows: NSSegmentedControl
    private let doneButton: NSButton

    /// The search text changed (typing, or the field's clear button).
    var onChange: ((String) -> Void)?
    /// Move to the next (+1) or previous (-1) match.
    var onStep: ((Int) -> Void)?
    var onClose: (() -> Void)?

    override init(frame frameRect: NSRect) {
        let previous = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Previous match")!
        let next = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Next match")!
        arrows = NSSegmentedControl(images: [previous, next], trackingMode: .momentary, target: nil, action: nil)
        doneButton = NSButton(title: "Done", target: nil, action: nil)
        super.init(frame: frameRect)
        material = .headerView
        blendingMode = .withinWindow

        field.placeholderString = "Find in page"
        field.delegate = self
        field.target = self
        field.action = #selector(searchFieldAction(_:))
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)

        countLabel.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        countLabel.textColor = .secondaryLabelColor
        countLabel.alignment = .right
        countLabel.setContentHuggingPriority(.required, for: .horizontal)

        arrows.target = self
        arrows.action = #selector(arrowClicked(_:))
        arrows.setToolTip("Previous match (⇧⌘G)", forSegment: 0)
        arrows.setToolTip("Next match (⌘G)", forSegment: 1)
        arrows.isEnabled = false

        doneButton.target = self
        doneButton.action = #selector(doneClicked(_:))

        let stack = NSStackView(views: [field, countLabel, arrows, doneButton])
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(separator)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            field.widthAnchor.constraint(greaterThanOrEqualToConstant: 140),
            countLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 64),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Shows "3 of 12", "Not found", or nothing for an empty search.
    func showResult(count: Int, index: Int, capped: Bool) {
        if field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            countLabel.stringValue = ""
        } else if count == 0 {
            countLabel.stringValue = "Not found"
        } else {
            countLabel.stringValue = "\(index + 1) of \(count)\(capped ? "+" : "")"
        }
        arrows.isEnabled = count > 0
    }

    func controlTextDidChange(_ obj: Notification) { onChange?(field.stringValue) }

    @objc private func searchFieldAction(_ sender: Any?) { onChange?(field.stringValue) }

    /// Return: next match; Shift-Return: previous; Esc: close.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            onStep?(NSApp.currentEvent?.modifierFlags.contains(.shift) == true ? -1 : 1)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            onClose?()
            return true
        default:
            return false
        }
    }

    @objc private func arrowClicked(_ sender: NSSegmentedControl) { onStep?(sender.selectedSegment == 0 ? -1 : 1) }
    @objc private func doneClicked(_ sender: Any?) { onClose?() }
}
