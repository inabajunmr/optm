import AppKit
import Carbon.HIToolbox

private let appName = "TBT Mini Editor"

private func fourCharacterCode(_ string: String) -> OSType {
    precondition(string.utf8.count == 4)

    var result: UInt32 = 0
    for byte in string.utf8 {
        result = (result << 8) + UInt32(byte)
    }
    return result
}

private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        orderOut(sender)
    }
}

private final class WrappingTextView: NSTextView {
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

private final class EditorController: NSObject, NSWindowDelegate, NSTextFieldDelegate, NSSearchFieldDelegate {
    private let windowWidth: CGFloat = 780
    private let windowHeight: CGFloat = 520

    let panel: OverlayPanel
    let textView: WrappingTextView

    private let findBar = NSView()
    private let findField = NSSearchField()
    private let replaceField = NSTextField()
    private var findBarHeightConstraint: NSLayoutConstraint?
    private var incrementalSearchAnchor = 0

    override init() {
        panel = OverlayPanel(
            contentRect: NSRect(x: 0, y: 0, width: windowWidth, height: windowHeight),
            styleMask: [.borderless, .resizable],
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

        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeFirstResponder(textView)
    }

    func hide() {
        panel.orderOut(nil)
    }

    func toggle() {
        if panel.isVisible && NSApp.isActive {
            hide()
        } else {
            show()
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        hide()
        return false
    }

    private func configureWindow() {
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.level = .floating
        panel.backgroundColor = NSColor.clear
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.isOpaque = false
        panel.minSize = NSSize(width: 420, height: 260)
    }

    private func configureEditor() {
        let editorBackgroundColor = NSColor(calibratedWhite: 1.0, alpha: 1.0)
        let editorTextColor = NSColor(calibratedWhite: 0.08, alpha: 1.0)
        let editorFont = NSFont.monospacedSystemFont(ofSize: 15, weight: .regular)
        let textInset: CGFloat = 12
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineBreakMode = .byCharWrapping

        let scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = true
        scrollView.backgroundColor = editorBackgroundColor
        scrollView.borderType = .noBorder

        textView.frame = NSRect(
            origin: .zero,
            size: NSSize(width: windowWidth, height: windowHeight)
        )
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
            width: windowWidth - (textInset * 2),
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.minSize = NSSize(width: 0, height: windowHeight)
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false

        scrollView.documentView = textView

        configureFindBar()

        let contentView = NSView()
        contentView.translatesAutoresizingMaskIntoConstraints = false
        contentView.wantsLayer = true
        contentView.layer?.backgroundColor = editorBackgroundColor.cgColor
        contentView.layer?.cornerRadius = 14
        contentView.layer?.masksToBounds = true
        contentView.addSubview(findBar)
        contentView.addSubview(scrollView)
        panel.contentView = contentView

        let findBarHeightConstraint = findBar.heightAnchor.constraint(equalToConstant: 0)
        self.findBarHeightConstraint = findBarHeightConstraint

        NSLayoutConstraint.activate([
            findBar.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            findBar.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            findBar.topAnchor.constraint(equalTo: contentView.topAnchor),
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

        let previousButton = compactButton("Prev", #selector(findPrevious(_:)))
        let nextButton = compactButton("Next", #selector(findNext(_:)))
        let replaceButton = compactButton("Replace", #selector(replace(_:)))
        let allButton = compactButton("All", #selector(replaceAll(_:)))
        let doneButton = compactButton("Done", #selector(hideFindReplace(_:)))

        for view in [
            findField,
            replaceField,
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

            previousButton.leadingAnchor.constraint(equalTo: replaceField.trailingAnchor, constant: 8),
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
        panel.makeFirstResponder(findField)
        findField.currentEditor()?.selectAll(nil)
    }

    func hideFindReplace() {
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
            showFindReplace(useSelection: false)
            return false
        }

        let text = textView.string as NSString
        guard text.length > 0 else {
            return false
        }

        let selectedRange = textView.selectedRange()
        var foundRange: NSRange

        if backward {
            let start = min(fromAnchor ? incrementalSearchAnchor : selectedRange.location, text.length)
            let searchRange = NSRange(location: 0, length: start)
            foundRange = text.range(of: needle, options: [.caseInsensitive, .backwards], range: searchRange)
            if foundRange.location == NSNotFound {
                let wrapRange = NSRange(location: 0, length: text.length)
                foundRange = text.range(of: needle, options: [.caseInsensitive, .backwards], range: wrapRange)
            }
        } else {
            let anchoredStart = min(incrementalSearchAnchor, text.length)
            let selectedStart = min(NSMaxRange(selectedRange), text.length)
            let start = fromAnchor ? anchoredStart : selectedStart
            let searchRange = NSRange(location: start, length: text.length - start)
            foundRange = text.range(of: needle, options: [.caseInsensitive], range: searchRange)
            if foundRange.location == NSNotFound {
                let wrapRange = NSRange(location: 0, length: text.length)
                foundRange = text.range(of: needle, options: [.caseInsensitive], range: wrapRange)
            }
        }

        guard foundRange.location != NSNotFound else {
            if beepOnFailure {
                NSSound.beep()
            }
            return false
        }

        textView.setSelectedRange(foundRange)
        textView.scrollRangeToVisible(foundRange)
        if focusTextView {
            panel.makeFirstResponder(textView)
        }
        return true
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

        let text = textView.string as NSString
        let replacement = replaceField.stringValue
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

        guard !ranges.isEmpty else {
            NSSound.beep()
            return
        }

        if textView.shouldChangeText(in: NSRange(location: 0, length: text.length), replacementString: nil),
           let storage = textView.textStorage {
            for range in ranges.reversed() {
                storage.replaceCharacters(in: range, with: replacement)
            }
            textView.didChangeText()
            textView.setSelectedRange(NSRange(location: 0, length: 0))
        }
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

        let selectedText = text.substring(with: selectedRange)
        guard selectedText.compare(needle, options: [.caseInsensitive]) == .orderedSame else {
            return false
        }

        let replacement = replaceField.stringValue
        guard textView.shouldChangeText(in: selectedRange, replacementString: replacement),
              let storage = textView.textStorage else {
            return false
        }

        storage.replaceCharacters(in: selectedRange, with: replacement)
        textView.didChangeText()
        textView.setSelectedRange(NSRange(location: selectedRange.location, length: replacement.utf16.count))
        return true
    }

    private func positionIfNeeded() {
        let currentFrame = panel.frame
        guard currentFrame.origin == .zero || !panel.isVisible else {
            return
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
    private lazy var editorController = EditorController()
    private lazy var hotKeyController = HotKeyController { [weak self] in
        self?.editorController.toggle()
    }

    private var statusItem: NSStatusItem?
    private var isRelaunching = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.mainMenu = makeMainMenu()
        NSApp.servicesProvider = self

        configureStatusItem()
        hotKeyController.register()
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
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "TBT"
        item.button?.toolTip = "\(appName) - Option+M"

        let menu = NSMenu()
        menu.addItem(withTitle: "Show Editor", action: #selector(showEditor(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Hide Editor", action: #selector(hideEditor(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit \(appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu

        statusItem = item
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

        let showItem = NSMenuItem(title: "Show Editor", action: #selector(showEditor(_:)), keyEquivalent: "m")
        showItem.keyEquivalentModifierMask = [.option]
        showItem.target = self
        menu.addItem(showItem)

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

private let app = NSApplication.shared
private let delegate = AppDelegate()
app.delegate = delegate
app.run()
