//
//  ShortcutRecorderView.swift
//  FlowVision
//
//  NSView subclass that captures a single key chord via first-responder + keyDown,
//  plus a local key monitor while recording so menu-owned Cmd chords get through.
//  Bare Esc (no modifiers) clears the binding; Esc with modifiers records normally.
//

import Cocoa

final class ShortcutRecorderView: NSView {

    /// Setting it programmatically does not fire `onChange`.
    var chord: KeyChord? {
        didSet { needsDisplay = true }
    }

    /// Called when the user records a chord, or clears it with Esc or the context menu.
    var onChange: ((KeyChord?) -> Void)?

    private func userSet(_ newChord: KeyChord?) {
        chord = newChord
        onChange?(newChord)
    }

    private var isRecording = false {
        didSet {
            needsDisplay = true
            isRecording ? installKeyMonitor() : removeKeyMonitor()
        }
    }

    private var keyMonitor: Any?
    private var resignKeyObserver: NSObjectProtocol?

    /// When false, mouseDown is ignored and the recorder draws greyed out.
    /// Used by settings rows where the primary chord is system-locked (e.g. Quit).
    var isEnabled: Bool = true {
        didSet { needsDisplay = true }
    }

    override var acceptsFirstResponder: Bool { isEnabled }
    override var canBecomeKeyView: Bool { isEnabled }
    override var isFlipped: Bool { false }
    override var intrinsicContentSize: NSSize { NSSize(width: 140, height: 22) }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { isEnabled }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        // Record only once we are first responder, or keyDown would never arrive.
        if window?.makeFirstResponder(self) == true {
            isRecording = true
        }
    }

    override func keyDown(with event: NSEvent) {
        guard isRecording else { super.keyDown(with: event); return }

        let bareEsc = event.keyCode == KeyChord.escKeyCode && Modifiers(event.modifierFlags).isEmpty
        // Stop recording before onChange so a conflict alert doesn't show over the highlight.
        isRecording = false
        window?.makeFirstResponder(nil)
        userSet(bareEsc ? nil : KeyChord(event: event))
    }

    override func resignFirstResponder() -> Bool {
        // External take-away (Tab to next view, etc): just exit state, no commit.
        isRecording = false
        return super.resignFirstResponder()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        // Table reloads can pull the cell out of the window without a resign.
        if newWindow == nil { isRecording = false }
        super.viewWillMove(toWindow: newWindow)
    }

    // Cmd chords never reach keyDown when a menu item owns them (⌘W closes the
    // window, ⌘Q quits). A local monitor runs before key-equivalent dispatch,
    // so while recording it routes every keyDown of this window here instead.
    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isRecording, event.window === self.window else { return event }
            self.keyDown(with: event)
            return nil
        }
        // Closing Settings only hides the window and keeps this view as first responder,
        // so without this the first key typed after reopening it would be recorded.
        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: window, queue: .main
        ) { [weak self] _ in
            self?.isRecording = false
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let resignKeyObserver {
            NotificationCenter.default.removeObserver(resignKeyObserver)
            self.resignKeyObserver = nil
        }
    }

    // MARK: - Context menu

    override func menu(for event: NSEvent) -> NSMenu? {
        // Disabled recorders (locked primary slots) have no context menu so the
        // user can't bypass the lock by right-clicking → "Clear".
        guard isEnabled else { return nil }
        let menu = NSMenu()
        menu.addItem(withTitle: NSLocalizedString("Clear this shortcut",
                                                   comment: "recorder context menu"),
                     action: #selector(clearRequested),
                     keyEquivalent: "").target = self
        return menu
    }

    @objc private func clearRequested() {
        userSet(nil)
    }

    // MARK: - Drawing

    override func draw(_ rect: NSRect) {
        let (fill, textColor): (NSColor, NSColor) =
            !isEnabled ? (.controlBackgroundColor.withAlphaComponent(0.4), .disabledControlTextColor)
            : isRecording ? (.controlAccentColor.withAlphaComponent(0.15), .controlAccentColor)
            : (.controlBackgroundColor, .labelColor)
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5)
        fill.setFill()
        path.fill()
        NSColor.separatorColor.setStroke()
        path.stroke()

        let text = isRecording
            ? NSLocalizedString("shortcut.recorder.prompt", value: "Press shortcut…", comment: "")
            : chord?.displayString ?? NSLocalizedString("shortcut.recorder.empty", value: "-", comment: "")
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: textColor,
        ]
        let str = NSAttributedString(string: text, attributes: attrs)
        let size = str.size()
        let origin = NSPoint(x: (bounds.width - size.width) / 2,
                              y: (bounds.height - size.height) / 2)
        str.draw(at: origin)
    }
}
