import AppKit
import Carbon.HIToolbox
import ServiceManagement

private let appName = "optm"

private func pinStateImage(isPinned: Bool, pointSize: CGFloat) -> NSImage? {
    let symbolName = isPinned ? "checkmark.square.fill" : "square"
    return NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: pointSize, weight: .medium))
}

private func fourCharacterCode(_ string: String) -> OSType {
    precondition(string.utf8.count == 4)

    var result: UInt32 = 0
    for byte in string.utf8 {
        result = (result << 8) + UInt32(byte)
    }
    return result
}

private final class OverlayPanel: NSPanel {
    static let initiallyPinned = false

    private static let topLeftResizeCursor = makeCornerResizeCursor(isLeft: true)
    private static let topRightResizeCursor = makeCornerResizeCursor(isLeft: false)
    private static let topResizeCursor = makeVerticalResizeCursor(isTop: true)
    private static let bottomResizeCursor = makeVerticalResizeCursor(isTop: false)
    private static let leftResizeCursor = makeHorizontalResizeCursor(isLeft: true)
    private static let rightResizeCursor = makeHorizontalResizeCursor(isLeft: false)
    private let resizeEdgeWidth: CGFloat = 4
    private let roundedCornerInset: CGFloat = 6
    private let resizeCornerLength: CGFloat = 16
    private let pinButton = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private var resizeTrackingAreas: [NSTrackingArea] = []
    private var appliedResizeCursor: NSCursor?
    private var titleBarMouseDown: NSPoint?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    var isPinned: Bool { !hidesOnDeactivate }
    var onPinStateChange: ((Bool) -> Void)?

    override func cancelOperation(_ sender: Any?) {
        orderOut(sender)
    }

    func configurePinButton(in header: NSView) {
        pinButton.target = self
        pinButton.action = #selector(updatePinning(_:))
        pinButton.state = isPinned ? .on : .off
        pinButton.isBordered = false
        pinButton.imagePosition = .imageOnly
        pinButton.image = pinStateImage(isPinned: false, pointSize: 18)
        pinButton.alternateImage = pinStateImage(isPinned: true, pointSize: 18)
        // NSButton matches Shift through the uppercase key equivalent.
        pinButton.keyEquivalent = "P"
        pinButton.keyEquivalentModifierMask = [.command]
        pinButton.toolTip = "Pin window (⇧⌘P)"
        pinButton.setAccessibilityRole(.checkBox)
        pinButton.setAccessibilityLabel("Pin window")
        pinButton.translatesAutoresizingMaskIntoConstraints = false
        updatePinButtonAppearance()

        header.addSubview(pinButton)
        NSLayoutConstraint.activate([
            pinButton.centerXAnchor.constraint(equalTo: header.centerXAnchor),
            pinButton.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            pinButton.widthAnchor.constraint(equalToConstant: 26),
            pinButton.heightAnchor.constraint(equalToConstant: 22)
        ])
    }

    @objc private func updatePinning(_ sender: NSButton) {
        hidesOnDeactivate = sender.state != .on
        updatePinButtonAppearance()
        onPinStateChange?(isPinned)
    }

    private func updatePinButtonAppearance() {
        pinButton.contentTintColor = isPinned ? .controlAccentColor : .labelColor
        pinButton.setAccessibilityValue(NSNumber(value: pinButton.state.rawValue))
    }

    override func sendEvent(_ event: NSEvent) {
        let location: NSPoint
        switch event.type {
        case .leftMouseDown:
            titleBarMouseDown = nil
            let location = event.locationInWindow
            guard isTitleBar(at: location),
                  !pinButton.bounds.contains(pinButton.convert(location, from: nil)) else {
                super.sendEvent(event)
                return
            }

            titleBarMouseDown = location
            if !isKeyWindow {
                makeKeyAndOrderFront(nil)
            }
            return
        case .leftMouseDragged:
            guard let mouseDown = titleBarMouseDown else {
                super.sendEvent(event)
                return
            }

            let location = event.locationInWindow
            let pointer = event.window?.convertPoint(toScreen: location) ?? location
            setFrameOrigin(NSPoint(x: pointer.x - mouseDown.x, y: pointer.y - mouseDown.y))
            return
        case .leftMouseUp where titleBarMouseDown != nil:
            titleBarMouseDown = nil
            return
        case .mouseEntered, .mouseExited:
            guard event.trackingArea?.owner === self else {
                super.sendEvent(event)
                return
            }
            location = mouseLocationOutsideOfEventStream
        case .mouseMoved, .cursorUpdate:
            location = event.locationInWindow
        default:
            super.sendEvent(event)
            return
        }

        let cursor = isKeyWindow ? resizeCursor(at: location) : nil
        if cursor == nil, let appliedResizeCursor, NSCursor.current === appliedResizeCursor {
            NSCursor.arrow.set()
        }

        super.sendEvent(event)
        cursor?.set()
        appliedResizeCursor = cursor
    }

    private func isTitleBar(at location: NSPoint) -> Bool {
        let windowBounds = NSRect(origin: .zero, size: frame.size)
        return windowBounds.contains(location)
            && location.y >= contentLayoutRect.maxY
            && resizeCursor(at: location) == nil
    }

    func updateResizeTrackingAreas() {
        // The frame view includes the title bar above the editor content.
        guard let frameView = contentView?.superview else { return }
        for area in resizeTrackingAreas {
            frameView.removeTrackingArea(area)
        }

        let size = resizeCornerLength + resizeEdgeWidth
        let cornerRects = [-resizeEdgeWidth, frame.width - resizeCornerLength].map { x in
            NSRect(x: x, y: frame.height - resizeCornerLength, width: size, height: size)
        }
        let horizontalEdgeRects = [0, frame.height].map { y in
            NSRect(
                x: resizeCornerLength,
                y: y - resizeEdgeWidth,
                width: frame.width - 2 * resizeCornerLength,
                height: 2 * resizeEdgeWidth
            )
        }
        let verticalEdgeRects = [0, frame.width].map { x in
            NSRect(
                x: x - resizeEdgeWidth,
                y: resizeCornerLength,
                width: 2 * resizeEdgeWidth,
                height: frame.height - 2 * resizeCornerLength
            )
        }
        resizeTrackingAreas = (cornerRects + horizontalEdgeRects + verticalEdgeRects).map { rect in
            let area = NSTrackingArea(
                rect: frameView.convert(rect, from: nil),
                options: [.activeInKeyWindow, .mouseEnteredAndExited, .cursorUpdate],
                owner: self,
                userInfo: nil
            )
            frameView.addTrackingArea(area)
            return area
        }
    }

    private func resizeCursor(at location: NSPoint) -> NSCursor? {
        let top = frame.height - location.y
        let left = location.x
        let right = frame.width - location.x
        let side = min(left, right)
        let edgeRange = -resizeEdgeWidth...resizeEdgeWidth

        if min(top, location.y) > resizeCornerLength, edgeRange.contains(side) {
            return left < right ? Self.leftResizeCursor : Self.rightResizeCursor
        }

        if side > resizeCornerLength {
            if edgeRange.contains(top) {
                return Self.topResizeCursor
            }
            return edgeRange.contains(location.y) ? Self.bottomResizeCursor : nil
        }

        let cornerRange = -resizeEdgeWidth...resizeCornerLength
        guard cornerRange.contains(top), cornerRange.contains(side),
              min(side, top) <= resizeEdgeWidth || max(side, top) <= roundedCornerInset else {
            return nil
        }

        return left < right ? Self.topLeftResizeCursor : Self.topRightResizeCursor
    }

    private static func makeVerticalResizeCursor(isTop: Bool) -> NSCursor {
        #if compiler(>=6.0)
        if #available(macOS 15.0, *) {
            return .frameResize(position: isTop ? .top : .bottom, directions: .all)
        }
        #endif

        return .resizeUpDown
    }

    private static func makeHorizontalResizeCursor(isLeft: Bool) -> NSCursor {
        #if compiler(>=6.0)
        if #available(macOS 15.0, *) {
            return .frameResize(position: isLeft ? .left : .right, directions: .all)
        }
        #endif

        return .resizeLeftRight
    }

    private static func makeCornerResizeCursor(isLeft: Bool) -> NSCursor {
        #if compiler(>=6.0)
        if #available(macOS 15.0, *) {
            return .frameResize(position: isLeft ? .topLeft : .topRight, directions: .all)
        }
        #endif

        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: !isLeft) { _ in
            let arrow = NSBezierPath()
            arrow.move(to: NSPoint(x: 3, y: 9))
            arrow.line(to: NSPoint(x: 3, y: 15))
            arrow.line(to: NSPoint(x: 9, y: 15))
            arrow.move(to: NSPoint(x: 3, y: 15))
            arrow.line(to: NSPoint(x: 15, y: 3))
            arrow.move(to: NSPoint(x: 9, y: 3))
            arrow.line(to: NSPoint(x: 15, y: 3))
            arrow.line(to: NSPoint(x: 15, y: 9))
            arrow.lineJoinStyle = .round
            arrow.lineCapStyle = .round
            arrow.lineWidth = 4
            NSColor.white.setStroke()
            arrow.stroke()
            arrow.lineWidth = 2
            NSColor.black.setStroke()
            arrow.stroke()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 9, y: 9))
    }
}

private final class WhitespaceLayoutManager: NSLayoutManager {
    private static let markedCharacters = CharacterSet.newlines.union(CharacterSet(charactersIn: "\u{3000}"))
    private static let markerColor = NSColor(calibratedWhite: 0.52, alpha: 1.0)
    private static let newlineMarker = NSAttributedString(
        string: "↵",
        attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: markerColor]
    )

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        guard glyphsToShow.length > 0, let textStorage,
              let container = textContainer(forGlyphAt: glyphsToShow.location, effectiveRange: nil) else { return }

        let text = textStorage.mutableString
        let visibleCharacters = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        let end = NSMaxRange(visibleCharacters)
        var remaining = visibleCharacters
        let spaceMarkers = NSBezierPath()

        while remaining.length > 0 {
            let mark = text.rangeOfCharacter(from: Self.markedCharacters, range: remaining)
            guard mark.location != NSNotFound else { break }
            remaining = NSRange(location: NSMaxRange(mark), length: end - NSMaxRange(mark))

            let glyph = glyphIndexForCharacter(at: mark.location)
            guard NSLocationInRange(glyph, glyphsToShow) else { continue }

            switch text.character(at: mark.location) {
            case 0x3000:
                let glyphRange = NSRange(location: glyph, length: 1)
                enumerateEnclosingRects(
                    forGlyphRange: glyphRange,
                    withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                    in: container
                ) { rect, _ in
                    let side = min(8, rect.width - 1)
                    guard side > 0 else { return }
                    spaceMarkers.appendRect(NSRect(
                        x: origin.x + rect.midX - side / 2,
                        y: origin.y + rect.midY - side / 2,
                        width: side,
                        height: side
                    ))
                }
            case 0x000A where mark.location > 0 && text.character(at: mark.location - 1) == 0x000D:
                // A CRLF pair gets one marker, at the carriage return.
                continue
            default:
                let line = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                let usedRect = lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
                let endX = line.minX + location(forGlyphAt: glyph).x
                let size = Self.newlineMarker.size()
                let offset = endX < usedRect.midX ? -size.width - 1 : 1
                Self.newlineMarker.draw(at: NSPoint(
                    x: origin.x + endX + offset,
                    y: origin.y + line.midY - size.height / 2
                ))
            }
        }

        NSGraphicsContext.saveGraphicsState()
        Self.markerColor.setStroke()
        spaceMarkers.lineWidth = 1
        spaceMarkers.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }
}

private final class WrappingTextView: NSTextView, NSTextStorageDelegate {
    private var observedClipView: NSClipView?
    private var isSyncingFrame = false

    deinit {
        if let observedClipView {
            NotificationCenter.default.removeObserver(
                self,
                name: NSView.boundsDidChangeNotification,
                object: observedClipView
            )
        }
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        observeClipViewIfNeeded()
        syncFrameAndWrappingWidth()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observeClipViewIfNeeded()
        syncFrameAndWrappingWidth()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        syncTextContainerWidth()
    }

    func textStorage(
        _ storage: NSTextStorage,
        willProcessEditing editedMask: NSTextStorageEditActions,
        range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters), editedRange.length > 0 else { return }

        // New text can inherit kerning from the character just before it.
        storage.removeAttribute(.kern, range: editedRange)

        // Prevent Japanese commas and full stops from changing width when more text is typed.
        let text = storage.string as NSString
        for index in editedRange.location..<NSMaxRange(editedRange)
            where (0x3001...0x3002).contains(text.character(at: index)) {
            storage.addAttribute(.kern, value: 0, range: NSRange(location: index, length: 1))
        }
    }

    override func insertNewline(_ sender: Any?) {
        let range = rangeForUserTextChange
        guard range.location != NSNotFound, !isFieldEditor, !hasMarkedText(), let storage = textStorage else {
            super.insertNewline(sender)
            return
        }

        let text = storage.string as NSString
        let lineStart = text.lineRange(for: NSRange(location: range.location, length: 0)).location
        var indentationEnd = lineStart
        while indentationEnd < range.location {
            let character = text.character(at: indentationEnd)
            guard character == 0x20 || character == 0x09 else { break }
            indentationEnd += 1
        }

        guard indentationEnd > lineStart else {
            super.insertNewline(sender)
            return
        }

        let indentation = NSRange(location: lineStart, length: indentationEnd - lineStart)
        let replacement = "\n" + text.substring(with: indentation)
        let caret = NSRange(location: range.location + replacement.utf16.count, length: 0)
        if replaceText(
            in: storage,
            ranges: [NSValue(range: range)],
            with: replacement,
            selecting: [NSValue(range: caret)]
        ) {
            scrollRangeToVisible(selectedRange())
        }
    }

    override func insertTab(_ sender: Any?) {
        guard isEditable, let storage = textStorage else {
            super.insertTab(sender)
            return
        }

        let text = storage.string as NSString
        let selections = selectedRanges.map(\.rangeValue)
        let spansLines = selections.contains { selection in
            let start = NSRange(location: selection.location, length: 0)
            let end = NSRange(location: NSMaxRange(selection), length: 0)
            return text.lineRange(for: start).location != text.lineRange(for: end).location
        }
        guard spansLines else {
            super.insertTab(sender)
            return
        }

        var lineStarts = IndexSet()
        for selection in selections {
            let lines = text.lineRange(for: selection)
            lineStarts.insert(lines.location)
            text.enumerateSubstrings(in: lines, options: [.byLines, .substringNotRequired]) { _, line, _, _ in
                lineStarts.insert(line.location)
            }
        }

        let ranges = lineStarts.map { NSValue(range: NSRange(location: $0, length: 0)) }
        let updatedSelections = selections.map { selection in
            let start = selection.location
            let end = NSMaxRange(selection)
            if selection.length == 0 {
                let caret = start + lineStarts.count(in: 0..<(start + 1))
                return NSValue(range: NSRange(location: caret, length: 0))
            }
            let startAfterEdit = start + lineStarts.count(in: 0..<start)
            let endAfterEdit = end + lineStarts.count(in: 0..<end)
            return NSValue(range: NSRange(location: startAfterEdit, length: endAfterEdit - startAfterEdit))
        }
        replaceText(in: storage, ranges: ranges, with: "\t", selecting: updatedSelections)
    }

    override func insertBacktab(_ sender: Any?) {
        guard isEditable, let storage = textStorage else {
            super.insertBacktab(sender)
            return
        }

        let text = storage.string as NSString
        let selections = selectedRanges.map(\.rangeValue)
        var indentation = IndexSet()

        for selection in selections {
            let lines = text.lineRange(for: selection)
            text.enumerateSubstrings(in: lines, options: [.byLines, .substringNotRequired]) { _, line, _, _ in
                guard line.length > 0 else { return }

                let start = line.location
                if text.character(at: start) == 0x09 {
                    indentation.insert(start)
                } else {
                    let limit = start + min(4, line.length)
                    var end = start
                    while end < limit, text.character(at: end) == 0x20 {
                        end += 1
                    }
                    indentation.insert(integersIn: start..<end)
                }
            }
        }

        guard !indentation.isEmpty else { return }

        let ranges = indentation.rangeView.map { NSValue(range: NSRange($0)) }
        let updatedSelections = selections.map { selection in
            let end = NSMaxRange(selection)
            let startAfterEdit = selection.location - indentation.count(in: 0..<selection.location)
            let endAfterEdit = end - indentation.count(in: 0..<end)
            return NSValue(range: NSRange(location: startAfterEdit, length: endAfterEdit - startAfterEdit))
        }
        replaceText(in: storage, ranges: ranges, with: "", selecting: updatedSelections)
    }

    @discardableResult
    private func replaceText(
        in storage: NSTextStorage,
        ranges: [NSValue],
        with replacement: String,
        selecting selections: [NSValue]
    ) -> Bool {
        let affinity = selectionAffinity
        breakUndoCoalescing()
        guard shouldChangeText(
            inRanges: ranges,
            replacementStrings: Array(repeating: replacement, count: ranges.count)
        ) else {
            return false
        }

        storage.beginEditing()
        for range in ranges.reversed() {
            storage.replaceCharacters(in: range.rangeValue, with: replacement)
        }
        storage.endEditing()
        didChangeText()
        breakUndoCoalescing()
        setSelectedRanges(selections, affinity: affinity, stillSelecting: false)
        return true
    }

    private func observeClipViewIfNeeded() {
        guard let clipView = enclosingScrollView?.contentView,
              clipView !== observedClipView else {
            return
        }

        if let observedClipView {
            NotificationCenter.default.removeObserver(
                self,
                name: NSView.boundsDidChangeNotification,
                object: observedClipView
            )
        }

        clipView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(clipViewBoundsDidChange(_:)),
            name: NSView.boundsDidChangeNotification,
            object: clipView
        )
        observedClipView = clipView
    }

    @objc private func clipViewBoundsDidChange(_ notification: Notification) {
        syncFrameAndWrappingWidth()
    }

    private func syncFrameAndWrappingWidth() {
        guard !isSyncingFrame else {
            syncTextContainerWidth()
            return
        }

        let visibleSize = enclosingScrollView?.contentView.bounds.size ?? bounds.size
        let targetWidth = max(1, visibleSize.width)
        let targetHeight = max(frame.height, visibleSize.height)

        if abs(frame.width - targetWidth) > 0.5 || frame.height < targetHeight {
            isSyncingFrame = true
            setFrameSize(NSSize(width: targetWidth, height: targetHeight))
            isSyncingFrame = false
        }

        syncTextContainerWidth()
    }

    private func syncTextContainerWidth() {
        guard let textContainer else {
            return
        }

        let containerWidth = max(1, bounds.width - (textContainerInset.width * 2))
        guard abs(textContainer.size.width - containerWidth) > 0.5 ||
                textContainer.size.height != CGFloat.greatestFiniteMagnitude else {
            return
        }

        textContainer.widthTracksTextView = false
        textContainer.heightTracksTextView = false
        textContainer.lineFragmentPadding = 0
        textContainer.lineBreakMode = .byCharWrapping
        textContainer.size = NSSize(
            width: containerWidth,
            height: CGFloat.greatestFiniteMagnitude
        )

        if let textStorage {
            layoutManager?.invalidateLayout(
                forCharacterRange: NSRange(location: 0, length: textStorage.length),
                actualCharacterRange: nil
            )
        }
    }
}

private final class EditorController: NSObject, NSWindowDelegate, NSTextFieldDelegate, NSSearchFieldDelegate, NSTextViewDelegate {
    private let windowWidth: CGFloat = 780
    private let windowHeight: CGFloat = 520
    private let windowPositionKey = "editorWindowTopLeft"
    private let matchHighlightColor = NSColor(calibratedRed: 1.0, green: 0.88, blue: 0.22, alpha: 0.42)
    private let activeMatchHighlightColor = NSColor(calibratedRed: 1.0, green: 0.62, blue: 0.08, alpha: 0.72)

    let panel: OverlayPanel
    let textView: WrappingTextView

    private let headerFlashView = NSView()
    private let findBar = NSView()
    private let findField = NSSearchField()
    private let replaceField = NSTextField()
    private let regexButton = NSButton(checkboxWithTitle: "Regex", target: nil, action: nil)
    private var findBarHeightConstraint: NSLayoutConstraint?
    private var incrementalSearchAnchor = 0
    private var isFlashingHeader = false

    override init() {
        let style: NSWindow.StyleMask = [.titled, .resizable, .fullSizeContentView]
        let frame = NSRect(x: 0, y: 0, width: windowWidth, height: windowHeight)
        panel = OverlayPanel(
            contentRect: OverlayPanel.contentRect(forFrameRect: frame, styleMask: style),
            styleMask: style,
            backing: .buffered,
            defer: false
        )

        textView = WrappingTextView(frame: .zero)

        super.init()

        configureWindow()
        configureEditor()
    }

    func show() {
        positionIfNeeded()

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(textView)
    }

    func hide() {
        panel.orderOut(nil)
    }

    func toggle() {
        if panel.isPinned {
            if !panel.isVisible {
                show()
            }
            flashHeader()
        } else if panel.isVisible && NSApp.isActive {
            hide()
        } else {
            show()
        }
    }

    private func flashHeader() {
        guard !isFlashingHeader else { return }
        isFlashingHeader = true
        headerFlashView.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.28).cgColor
        Task { @MainActor [weak self, headerFlashView] in
            for _ in 0..<3 {
                headerFlashView.isHidden = false
                try? await Task.sleep(for: .milliseconds(50))
                headerFlashView.isHidden = true
                try? await Task.sleep(for: .milliseconds(50))
            }
            self?.isFlashingHeader = false
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        hide()
        return false
    }

    func windowShouldZoom(_ window: NSWindow, toFrame newFrame: NSRect) -> Bool {
        false
    }

    func windowDidMove(_ notification: Notification) {
        guard panel.isVisible else {
            return
        }

        let frame = panel.frame
        let topLeft = NSPoint(x: frame.minX, y: frame.maxY)
        UserDefaults.standard.set(NSStringFromPoint(topLeft), forKey: windowPositionKey)
    }

    func windowDidResize(_ notification: Notification) {
        panel.updateResizeTrackingAreas()
    }

    private func configureWindow() {
        panel.title = appName
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.level = .floating
        panel.hidesOnDeactivate = !OverlayPanel.initiallyPinned
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hasShadow = true
        // OverlayPanel handles title bar clicks and drags so AppKit cannot also fill the window.
        panel.isMovable = false
        panel.acceptsMouseMovedEvents = true
        panel.minSize = NSSize(width: 420, height: 260)

        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(button)?.isHidden = true
        }
    }

    private func configureEditor() {
        let editorBackgroundColor = NSColor(calibratedWhite: 1.0, alpha: 1.0)
        let editorTextColor = NSColor(calibratedWhite: 0.08, alpha: 1.0)
        let editorFont = NSFont.monospacedSystemFont(ofSize: 15, weight: .regular)
        let textInset: CGFloat = 12
        let editorSize = panel.contentLayoutRect.size
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineBreakMode = .byCharWrapping

        let scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = true
        scrollView.backgroundColor = editorBackgroundColor
        scrollView.borderType = .noBorder

        textView.textContainer?.replaceLayoutManager(WhitespaceLayoutManager())
        textView.frame = NSRect(origin: .zero, size: editorSize)
        textView.translatesAutoresizingMaskIntoConstraints = true
        textView.autoresizingMask = [.width]
        textView.backgroundColor = editorBackgroundColor
        textView.drawsBackground = true
        textView.font = editorFont
        textView.textColor = editorTextColor
        textView.insertionPointColor = NSColor.controlAccentColor
        textView.typingAttributes = [
            .font: editorFont,
            .foregroundColor: editorTextColor,
            .paragraphStyle: paragraphStyle
        ]
        textView.defaultParagraphStyle = paragraphStyle
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.usesFindBar = false
        textView.isIncrementalSearchingEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.textContainerInset = NSSize(width: textInset, height: textInset)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.heightTracksTextView = false
        textView.textContainer?.lineBreakMode = .byCharWrapping
        textView.textContainer?.size = NSSize(
            width: editorSize.width - (textInset * 2),
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.minSize = NSSize(width: 0, height: editorSize.height)
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.delegate = self
        textView.textStorage?.delegate = textView

        scrollView.documentView = textView

        configureFindBar()

        let header = NSVisualEffectView()
        header.translatesAutoresizingMaskIntoConstraints = false
        header.material = .titlebar
        header.blendingMode = .behindWindow
        headerFlashView.frame = header.bounds
        headerFlashView.autoresizingMask = [.width, .height]
        headerFlashView.wantsLayer = true
        headerFlashView.isHidden = true
        header.addSubview(headerFlashView)
        panel.configurePinButton(in: header)

        let contentView = NSView()
        contentView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(header)
        contentView.addSubview(findBar)
        contentView.addSubview(scrollView)
        panel.contentView = contentView
        panel.updateResizeTrackingAreas()

        let findBarHeightConstraint = findBar.heightAnchor.constraint(equalToConstant: 0)
        self.findBarHeightConstraint = findBarHeightConstraint

        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            header.topAnchor.constraint(equalTo: contentView.topAnchor),
            header.bottomAnchor.constraint(equalTo: contentView.safeAreaLayoutGuide.topAnchor),
            findBar.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            findBar.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            findBar.topAnchor.constraint(equalTo: header.bottomAnchor),
            findBarHeightConstraint,
            scrollView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: findBar.bottomAnchor),
            scrollView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ])
    }

    private func configureFindBar() {
        findBar.translatesAutoresizingMaskIntoConstraints = false
        findBar.isHidden = true
        findBar.wantsLayer = true
        findBar.layer?.backgroundColor = NSColor(calibratedWhite: 0.96, alpha: 1.0).cgColor

        let separator = NSBox()
        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.boxType = .separator

        findField.translatesAutoresizingMaskIntoConstraints = false
        findField.placeholderString = "Find"
        findField.target = self
        findField.action = #selector(findNextFromField(_:))
        findField.delegate = self

        replaceField.translatesAutoresizingMaskIntoConstraints = false
        replaceField.placeholderString = "Replace"
        replaceField.target = self
        replaceField.action = #selector(replaceAndFind(_:))
        replaceField.delegate = self

        regexButton.translatesAutoresizingMaskIntoConstraints = false
        regexButton.target = self
        regexButton.action = #selector(regexModeChanged(_:))
        regexButton.controlSize = .small
        regexButton.font = NSFont.systemFont(ofSize: 12)

        let previousButton = compactButton("Prev", #selector(findPrevious(_:)))
        let nextButton = compactButton("Next", #selector(findNext(_:)))
        let replaceButton = compactButton("Replace", #selector(replace(_:)))
        let allButton = compactButton("All", #selector(replaceAll(_:)))
        let doneButton = compactButton("Done", #selector(hideFindReplace(_:)))

        for view in [
            findField,
            replaceField,
            regexButton,
            previousButton,
            nextButton,
            replaceButton,
            allButton,
            doneButton,
            separator
        ] {
            findBar.addSubview(view)
        }

        NSLayoutConstraint.activate([
            findField.leadingAnchor.constraint(equalTo: findBar.leadingAnchor, constant: 12),
            findField.centerYAnchor.constraint(equalTo: findBar.centerYAnchor),
            findField.widthAnchor.constraint(greaterThanOrEqualToConstant: 170),
            findField.heightAnchor.constraint(equalToConstant: 26),

            replaceField.leadingAnchor.constraint(equalTo: findField.trailingAnchor, constant: 8),
            replaceField.centerYAnchor.constraint(equalTo: findField.centerYAnchor),
            replaceField.widthAnchor.constraint(equalTo: findField.widthAnchor),
            replaceField.heightAnchor.constraint(equalTo: findField.heightAnchor),

            regexButton.leadingAnchor.constraint(equalTo: replaceField.trailingAnchor, constant: 8),
            regexButton.centerYAnchor.constraint(equalTo: findField.centerYAnchor),

            previousButton.leadingAnchor.constraint(equalTo: regexButton.trailingAnchor, constant: 8),
            previousButton.centerYAnchor.constraint(equalTo: findField.centerYAnchor),

            nextButton.leadingAnchor.constraint(equalTo: previousButton.trailingAnchor, constant: 6),
            nextButton.centerYAnchor.constraint(equalTo: findField.centerYAnchor),

            replaceButton.leadingAnchor.constraint(equalTo: nextButton.trailingAnchor, constant: 8),
            replaceButton.centerYAnchor.constraint(equalTo: findField.centerYAnchor),

            allButton.leadingAnchor.constraint(equalTo: replaceButton.trailingAnchor, constant: 6),
            allButton.centerYAnchor.constraint(equalTo: findField.centerYAnchor),

            doneButton.leadingAnchor.constraint(equalTo: allButton.trailingAnchor, constant: 8),
            doneButton.trailingAnchor.constraint(equalTo: findBar.trailingAnchor, constant: -12),
            doneButton.centerYAnchor.constraint(equalTo: findField.centerYAnchor),

            separator.leadingAnchor.constraint(equalTo: findBar.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: findBar.trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: findBar.bottomAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1)
        ])
    }

    private var isRegexEnabled: Bool {
        regexButton.state == .on
    }

    private func compactButton(_ title: String, _ action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.font = NSFont.systemFont(ofSize: 12)
        return button
    }

    func showFindReplace(useSelection: Bool = true) {
        incrementalSearchAnchor = textView.selectedRange().location

        if useSelection {
            let selectedRange = textView.selectedRange()
            let text = textView.string as NSString
            if selectedRange.length > 0,
               NSMaxRange(selectedRange) <= text.length,
               selectedRange.length < 300 {
                findField.stringValue = text.substring(with: selectedRange)
            }
        }

        findBar.isHidden = false
        findBarHeightConstraint?.constant = 42
        panel.layoutIfNeeded()
        refreshFindHighlights()
        panel.makeFirstResponder(findField)
        findField.currentEditor()?.selectAll(nil)
    }

    func hideFindReplace() {
        clearFindHighlights()
        findBarHeightConstraint?.constant = 0
        findBar.isHidden = true
        panel.layoutIfNeeded()
        panel.makeFirstResponder(textView)
    }

    func useSelectionForFind() {
        let selectedRange = textView.selectedRange()
        let text = textView.string as NSString
        guard selectedRange.length > 0,
              NSMaxRange(selectedRange) <= text.length else {
            showFindReplace(useSelection: false)
            return
        }

        findField.stringValue = text.substring(with: selectedRange)
        incrementalSearchAnchor = selectedRange.location
        showFindReplace(useSelection: false)
    }

    @discardableResult
    func findNextMatch(
        backward: Bool = false,
        fromAnchor: Bool = false,
        focusTextView: Bool = true,
        beepOnFailure: Bool = true
    ) -> Bool {
        let needle = findField.stringValue
        guard !needle.isEmpty else {
            clearFindHighlights()
            showFindReplace(useSelection: false)
            return false
        }

        let source = textView.string
        let text = source as NSString
        guard text.length > 0 else {
            clearFindHighlights()
            return false
        }

        let selectedRange = textView.selectedRange()
        let foundRange = isRegexEnabled
            ? regexRange(
                in: source,
                length: text.length,
                selectedRange: selectedRange,
                backward: backward,
                fromAnchor: fromAnchor,
                beepOnFailure: beepOnFailure
            )
            : literalRange(
                for: needle,
                in: text,
                selectedRange: selectedRange,
                backward: backward,
                fromAnchor: fromAnchor
            )

        guard foundRange.location != NSNotFound else {
            refreshFindHighlights()
            if beepOnFailure {
                NSSound.beep()
            }
            return false
        }

        textView.setSelectedRange(foundRange)
        textView.scrollRangeToVisible(foundRange)
        refreshFindHighlights()
        if focusTextView {
            panel.makeFirstResponder(textView)
        }
        return true
    }

    private func literalRange(
        for needle: String,
        in text: NSString,
        selectedRange: NSRange,
        backward: Bool,
        fromAnchor: Bool
    ) -> NSRange {
        if backward {
            let start = min(fromAnchor ? incrementalSearchAnchor : selectedRange.location, text.length)
            let searchRange = NSRange(location: 0, length: start)
            let foundRange = text.range(of: needle, options: [.caseInsensitive, .backwards], range: searchRange)
            if foundRange.location != NSNotFound {
                return foundRange
            }

            let wrapRange = NSRange(location: 0, length: text.length)
            return text.range(of: needle, options: [.caseInsensitive, .backwards], range: wrapRange)
        }

        let anchoredStart = min(incrementalSearchAnchor, text.length)
        let selectedStart = min(NSMaxRange(selectedRange), text.length)
        let start = fromAnchor ? anchoredStart : selectedStart
        let searchRange = NSRange(location: start, length: text.length - start)
        let foundRange = text.range(of: needle, options: [.caseInsensitive], range: searchRange)
        if foundRange.location != NSNotFound {
            return foundRange
        }

        let wrapRange = NSRange(location: 0, length: text.length)
        return text.range(of: needle, options: [.caseInsensitive], range: wrapRange)
    }

    private func regexRange(
        in source: String,
        length: Int,
        selectedRange: NSRange,
        backward: Bool,
        fromAnchor: Bool,
        beepOnFailure: Bool
    ) -> NSRange {
        guard let regex = regularExpression(beepOnFailure: beepOnFailure) else {
            return NSRange(location: NSNotFound, length: 0)
        }

        let text = source as NSString
        let matches = regexLineMatches(regex, in: source, text: text)
        guard !matches.isEmpty else {
            return NSRange(location: NSNotFound, length: 0)
        }

        if backward {
            let start = min(fromAnchor ? incrementalSearchAnchor : selectedRange.location, length)
            if let range = matches.last(where: { $0.range.location < start })?.range {
                return range
            }

            return matches.last?.range ?? NSRange(location: NSNotFound, length: 0)
        }

        let anchoredStart = min(incrementalSearchAnchor, length)
        let selectedStart = min(NSMaxRange(selectedRange), length)
        let start = fromAnchor ? anchoredStart : selectedStart
        if let range = matches.first(where: { $0.range.location >= start })?.range {
            return range
        }

        return matches.first?.range ?? NSRange(location: NSNotFound, length: 0)
    }

    private func regularExpression(beepOnFailure: Bool = true) -> NSRegularExpression? {
        do {
            return try NSRegularExpression(
                pattern: findField.stringValue,
                options: [.caseInsensitive, .anchorsMatchLines]
            )
        } catch {
            if beepOnFailure {
                NSSound.beep()
            }
            return nil
        }
    }

    private func regexLineMatches(
        _ regex: NSRegularExpression,
        in source: String,
        text: NSString
    ) -> [NSTextCheckingResult] {
        lineContentRanges(in: text).flatMap { lineRange in
            regex.matches(in: source, range: lineRange)
        }
    }

    private func lineContentRanges(in text: NSString) -> [NSRange] {
        guard text.length > 0 else {
            return [NSRange(location: 0, length: 0)]
        }

        var ranges: [NSRange] = []
        var location = 0

        while location < text.length {
            var lineStart = 0
            var lineEnd = 0
            var contentsEnd = 0

            text.getLineStart(
                &lineStart,
                end: &lineEnd,
                contentsEnd: &contentsEnd,
                for: NSRange(location: location, length: 0)
            )

            ranges.append(NSRange(location: lineStart, length: contentsEnd - lineStart))
            location = max(lineEnd, location + 1)
        }

        let lastCharacterRange = NSRange(location: text.length - 1, length: 1)
        if text.substring(with: lastCharacterRange).rangeOfCharacter(from: .newlines) != nil {
            ranges.append(NSRange(location: text.length, length: 0))
        }

        return ranges
    }

    private func allFindMatchRanges(beepOnInvalidRegex: Bool = false) -> [NSRange]? {
        let needle = findField.stringValue
        guard !needle.isEmpty else {
            return []
        }

        let source = textView.string
        let text = source as NSString
        guard text.length > 0 else {
            return []
        }

        if isRegexEnabled {
            guard let regex = regularExpression(beepOnFailure: beepOnInvalidRegex) else {
                return nil
            }

            return regexLineMatches(regex, in: source, text: text)
                .map(\.range)
                .filter { $0.location != NSNotFound && $0.length > 0 }
        }

        return literalRanges(for: needle, in: text)
    }

    private func literalRanges(for needle: String, in text: NSString) -> [NSRange] {
        var ranges: [NSRange] = []
        var searchStart = 0

        while searchStart < text.length {
            let searchRange = NSRange(location: searchStart, length: text.length - searchStart)
            let foundRange = text.range(of: needle, options: [.caseInsensitive], range: searchRange)
            guard foundRange.location != NSNotFound else {
                break
            }

            ranges.append(foundRange)
            searchStart = max(NSMaxRange(foundRange), foundRange.location + 1)
        }

        return ranges
    }

    private func refreshFindHighlights() {
        guard !findBar.isHidden else {
            return
        }

        clearFindHighlights()

        guard let ranges = allFindMatchRanges(),
              let layoutManager = textView.layoutManager else {
            return
        }

        let selectedRange = textView.selectedRange()
        let activeRange = ranges.first { $0 == selectedRange }

        for range in ranges {
            layoutManager.addTemporaryAttribute(
                .backgroundColor,
                value: matchHighlightColor,
                forCharacterRange: range
            )
        }

        if let activeRange {
            layoutManager.addTemporaryAttribute(
                .backgroundColor,
                value: activeMatchHighlightColor,
                forCharacterRange: activeRange
            )
        }
    }

    private func clearFindHighlights() {
        guard let layoutManager = textView.layoutManager else {
            return
        }

        let fullRange = NSRange(location: 0, length: (textView.string as NSString).length)
        layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: fullRange)
    }

    @objc func findNext(_ sender: Any?) {
        if findBar.isHidden {
            showFindReplace(useSelection: false)
        }
        findNextMatch()
    }

    @objc func findPrevious(_ sender: Any?) {
        if findBar.isHidden {
            showFindReplace(useSelection: false)
        }
        findNextMatch(backward: true)
    }

    @objc private func findNextFromField(_ sender: Any?) {
        findNextMatch(focusTextView: false)
    }

    @objc private func regexModeChanged(_ sender: Any?) {
        _ = findNextMatch(fromAnchor: true, focusTextView: false, beepOnFailure: true)
    }

    @objc func replace(_ sender: Any?) {
        guard replaceSelectedMatch() else {
            findNextMatch()
            return
        }
    }

    @objc func replaceAndFind(_ sender: Any?) {
        if replaceSelectedMatch() {
            findNextMatch()
        } else {
            findNextMatch()
        }
    }

    @objc func replaceAll(_ sender: Any?) {
        let needle = findField.stringValue
        guard !needle.isEmpty else {
            showFindReplace(useSelection: false)
            return
        }

        if isRegexEnabled {
            replaceAllRegex()
            return
        }

        let source = textView.string
        let text = source as NSString
        let replacement = replaceField.stringValue
        let ranges = literalRanges(for: needle, in: text)
        guard !ranges.isEmpty else {
            NSSound.beep()
            return
        }

        let result = NSMutableString(string: source)
        for range in ranges.reversed() {
            result.replaceCharacters(in: range, with: replacement)
        }
        applyReplaceAll(result as String, originalLength: text.length)
    }

    private func replaceAllRegex() {
        guard let regex = regularExpression() else {
            return
        }

        let source = textView.string
        let text = source as NSString
        let matches = regexLineMatches(regex, in: source, text: text)
        guard !matches.isEmpty else {
            NSSound.beep()
            return
        }

        let template = replaceField.stringValue
        let result = NSMutableString(string: source)
        for match in matches.reversed() {
            let replacement = regex.replacementString(
                for: match,
                in: source,
                offset: 0,
                template: template
            )
            result.replaceCharacters(in: match.range, with: replacement)
        }
        applyReplaceAll(result as String, originalLength: text.length)
    }

    private func applyReplaceAll(_ replacement: String, originalLength: Int) {
        let fullRange = NSRange(location: 0, length: originalLength)
        textView.breakUndoCoalescing()
        guard let storage = textView.textStorage,
              textView.shouldChangeText(in: fullRange, replacementString: replacement) else {
            return
        }

        storage.replaceCharacters(in: fullRange, with: replacement)
        textView.didChangeText()
        textView.breakUndoCoalescing()
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        panel.makeFirstResponder(textView)
        refreshFindHighlights()
    }

    @objc private func hideFindReplace(_ sender: Any?) {
        hideFindReplace()
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField,
              field === findField,
              !findField.stringValue.isEmpty else {
            return
        }

        _ = findNextMatch(fromAnchor: true, focusTextView: false, beepOnFailure: false)
    }

    func controlTextDidBeginEditing(_ obj: Notification) {
        guard let field = obj.object as? NSTextField,
              field === findField else {
            return
        }

        incrementalSearchAnchor = textView.selectedRange().location
    }

    private func replaceSelectedMatch() -> Bool {
        let needle = findField.stringValue
        guard !needle.isEmpty else {
            showFindReplace(useSelection: false)
            return false
        }

        let selectedRange = textView.selectedRange()
        let text = textView.string as NSString
        guard selectedRange.length > 0,
              NSMaxRange(selectedRange) <= text.length else {
            return false
        }

        let replacement: String
        if isRegexEnabled {
            guard let regex = regularExpression(),
                  let match = regexLineMatches(
                    regex,
                    in: textView.string,
                    text: text
                  ).first(where: { $0.range == selectedRange }) else {
                return false
            }

            replacement = regex.replacementString(
                for: match,
                in: textView.string,
                offset: 0,
                template: replaceField.stringValue
            )
        } else {
            let selectedText = text.substring(with: selectedRange)
            guard selectedText.compare(needle, options: [.caseInsensitive]) == .orderedSame else {
                return false
            }

            replacement = replaceField.stringValue
        }

        guard textView.shouldChangeText(in: selectedRange, replacementString: replacement),
              let storage = textView.textStorage else {
            return false
        }

        storage.replaceCharacters(in: selectedRange, with: replacement)
        textView.didChangeText()
        textView.setSelectedRange(NSRange(location: selectedRange.location, length: replacement.utf16.count))
        refreshFindHighlights()
        return true
    }

    func textDidChange(_ notification: Notification) {
        refreshFindHighlights()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        refreshFindHighlights()
    }

    private func positionIfNeeded() {
        guard !panel.isVisible else {
            return
        }

        if let storedPosition = UserDefaults.standard.string(forKey: windowPositionKey) {
            let topLeft = NSPointFromString(storedPosition)
            let frame = panel.frame
            let headerHeight = frame.height - panel.contentLayoutRect.maxY
            let headerFrame = NSRect(
                x: topLeft.x,
                y: topLeft.y - headerHeight,
                width: frame.width,
                height: headerHeight
            )
            if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(headerFrame) }) {
                panel.setFrameTopLeftPoint(topLeft)
                return
            }
        }

        let screen = screenContainingMouse() ?? NSScreen.main ?? NSScreen.screens.first
        guard let visibleFrame = screen?.visibleFrame else {
            panel.center()
            return
        }

        let width = min(max(panel.frame.width, panel.minSize.width), visibleFrame.width - 48)
        let height = min(max(panel.frame.height, panel.minSize.height), visibleFrame.height - 64)
        let x = visibleFrame.midX - (width / 2)
        let y = visibleFrame.maxY - height - max(48, visibleFrame.height * 0.12)
        panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: false)
    }

    private func screenContainingMouse() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first { screen in
            screen.frame.contains(mouseLocation)
        }
    }
}

private final class HotKeyController {
    private static let signature = fourCharacterCode("TBTE")
    private static let hotKeyID = UInt32(1)

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRef: EventHotKeyRef?
    private let onPress: () -> Void

    init(onPress: @escaping () -> Void) {
        self.onPress = onPress
    }

    deinit {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }

        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
        }
    }

    func register() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPointer = Unmanaged.passUnretained(self).toOpaque()
        let callback: EventHandlerUPP = { _, eventRef, userData in
            guard let eventRef, let userData else {
                return noErr
            }

            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                eventRef,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )

            guard status == noErr,
                  hotKeyID.signature == HotKeyController.signature,
                  hotKeyID.id == HotKeyController.hotKeyID else {
                return noErr
            }

            let controller = Unmanaged<HotKeyController>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async {
                controller.onPress()
            }

            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            selfPointer,
            &eventHandlerRef
        )

        let hotKeyID = EventHotKeyID(
            signature: HotKeyController.signature,
            id: HotKeyController.hotKeyID
        )

        let status = RegisterEventHotKey(
            UInt32(kVK_ANSI_M),
            UInt32(optionKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )

        if status != noErr {
            let alert = NSAlert()
            alert.messageText = "Option+M を登録できませんでした"
            alert.informativeText = "同じショートカットを使っているアプリがないか確認してください。"
            alert.alertStyle = .warning
            alert.runModal()
        }
    }
}

private final class AppDelegate: NSObject, NSApplicationDelegate {
    private lazy var editorController: EditorController = {
        let controller = EditorController()
        controller.panel.onPinStateChange = { [weak self] isPinned in
            self?.updateStatusItem(isPinned: isPinned)
        }
        return controller
    }()
    private lazy var hotKeyController = HotKeyController { [weak self] in
        self?.toggleEditor(nil)
    }

    private var statusItem: NSStatusItem?
    private var isRelaunching = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.mainMenu = makeMainMenu()
        NSApp.servicesProvider = self

        configureStatusItem()
        hotKeyController.register()
        configureLaunchAtLoginIfNeeded()
    }

    private func configureLaunchAtLoginIfNeeded() {
        let preferences = UserDefaults.standard
        let setupKey = "didConfigureLaunchAtLogin"
        guard Bundle.main.bundleURL.pathExtension == "app",
              !preferences.bool(forKey: setupKey) else {
            return
        }

        let service = SMAppService.mainApp
        switch service.status {
        case .notRegistered:
            do {
                try service.register()
            } catch {
                let status = service.status
                guard status == .enabled || status == .requiresApproval else {
                    NSLog("%@ could not register for launch at login: %@", appName, error.localizedDescription)
                    return
                }
            }
        case .enabled, .requiresApproval:
            break
        case .notFound:
            return
        @unknown default:
            return
        }

        // Remember the setup so removing the login item in System Settings stays in effect.
        preferences.set(true, forKey: setupKey)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        relaunchFromBundle()
        return false
    }

    @objc private func showEditor(_ sender: Any?) {
        editorController.show()
    }

    @objc private func toggleEditor(_ sender: Any?) {
        editorController.toggle()
    }

    @objc private func hideEditor(_ sender: Any?) {
        editorController.hide()
    }

    @objc private func showFindReplace(_ sender: Any?) {
        editorController.show()
        editorController.showFindReplace()
    }

    @objc private func findNext(_ sender: Any?) {
        editorController.findNext(sender)
    }

    @objc private func findPrevious(_ sender: Any?) {
        editorController.findPrevious(sender)
    }

    @objc private func useSelectionForFind(_ sender: Any?) {
        editorController.useSelectionForFind()
    }

    @objc private func replace(_ sender: Any?) {
        editorController.replace(sender)
    }

    @objc private func replaceAndFind(_ sender: Any?) {
        editorController.replaceAndFind(sender)
    }

    @objc private func replaceAll(_ sender: Any?) {
        editorController.replaceAll(sender)
    }

    private func relaunchFromBundle() {
        guard !isRelaunching else {
            return
        }

        isRelaunching = true

        let relauncher = Process()
        relauncher.executableURL = URL(fileURLWithPath: "/bin/sh")
        relauncher.arguments = [
            "-c",
            "sleep 0.35; /usr/bin/open \"$1\"",
            "relaunch",
            Bundle.main.bundlePath
        ]

        do {
            try relauncher.run()
            NSApp.terminate(nil)
        } catch {
            isRelaunching = false
            editorController.show()
        }
    }

    private func configureStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.imagePosition = .imageOnly

        let menu = NSMenu()
        menu.addItem(withTitle: "Show Editor", action: #selector(showEditor(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Hide Editor", action: #selector(hideEditor(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit \(appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu

        statusItem = item
        updateStatusItem(isPinned: OverlayPanel.initiallyPinned)
    }

    private func updateStatusItem(isPinned: Bool) {
        guard let button = statusItem?.button else { return }

        let image = pinStateImage(isPinned: isPinned, pointSize: 15)
        image?.isTemplate = true
        let state = isPinned ? "Pinned" : "Unpinned"
        button.image = image
        button.setAccessibilityLabel("\(appName), \(state)")
        button.toolTip = "\(appName) (\(state)) - Option+M"
    }

    private func makeMainMenu() -> NSMenu {
        let mainMenu = NSMenu()
        mainMenu.addItem(appMenuItem())
        mainMenu.addItem(editMenuItem())
        mainMenu.addItem(windowMenuItem())
        return mainMenu
    }

    private func appMenuItem() -> NSMenuItem {
        let root = NSMenuItem()
        let menu = NSMenu(title: appName)
        root.submenu = menu

        let toggleItem = NSMenuItem(title: "Toggle Editor", action: #selector(toggleEditor(_:)), keyEquivalent: "m")
        toggleItem.keyEquivalentModifierMask = [.option]
        toggleItem.target = self
        menu.addItem(toggleItem)

        menu.addItem(.separator())
        menu.addItem(withTitle: "Hide \(appName)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        menu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
            .keyEquivalentModifierMask = [.command, .option]
        menu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit \(appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        return root
    }

    private func editMenuItem() -> NSMenuItem {
        let root = NSMenuItem()
        let menu = NSMenu(title: "Edit")
        root.submenu = menu

        menu.addItem(menuItem("Undo", "undo:", "z"))
        menu.addItem(menuItem("Redo", "redo:", "z", [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(menuItem("Cut", "cut:", "x"))
        menu.addItem(menuItem("Copy", "copy:", "c"))
        menu.addItem(menuItem("Paste", "paste:", "v"))
        menu.addItem(menuItem("Paste and Match Style", "pasteAsPlainText:", "v", [.command, .option, .shift]))
        menu.addItem(menuItem("Delete", "delete:", ""))
        menu.addItem(menuItem("Select All", "selectAll:", "a"))
        menu.addItem(.separator())
        menu.addItem(findMenuItem())

        return root
    }

    private func findMenuItem() -> NSMenuItem {
        let root = NSMenuItem(title: "Find", action: nil, keyEquivalent: "")
        let menu = NSMenu(title: "Find")
        root.submenu = menu

        menu.addItem(menuItem("Find/Replace...", "showFindReplace:", "f", target: self))
        menu.addItem(menuItem("Find Next", "findNext:", "g", target: self))
        menu.addItem(menuItem("Find Previous", "findPrevious:", "g", [.command, .shift], target: self))
        menu.addItem(menuItem("Use Selection for Find", "useSelectionForFind:", "e", target: self))
        menu.addItem(.separator())
        menu.addItem(menuItem("Replace", "replace:", "", target: self))
        menu.addItem(menuItem("Replace and Find", "replaceAndFind:", "", target: self))
        menu.addItem(menuItem("Replace All", "replaceAll:", "", target: self))
        menu.addItem(menuItem("Jump to Selection", "centerSelectionInVisibleArea:", "j"))

        return root
    }

    private func windowMenuItem() -> NSMenuItem {
        let root = NSMenuItem()
        let menu = NSMenu(title: "Window")
        root.submenu = menu

        let closeItem = NSMenuItem(title: "Close", action: #selector(hideEditor(_:)), keyEquivalent: "w")
        closeItem.keyEquivalentModifierMask = [.command]
        closeItem.target = self
        menu.addItem(closeItem)

        return root
    }

    private func menuItem(
        _ title: String,
        _ action: String,
        _ keyEquivalent: String,
        _ modifiers: NSEvent.ModifierFlags = [.command],
        target: AnyObject? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: Selector(action), keyEquivalent: keyEquivalent)
        item.keyEquivalentModifierMask = modifiers
        item.target = target
        return item
    }

}

@main
private enum Optm {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate

        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}
