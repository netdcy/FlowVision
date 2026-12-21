//
//  KeyChord.swift
//  FlowVision
//
//  Layout-independent keyboard chord representation backing ShortcutStore.
//

import Cocoa

/// OptionSet wrapper around the subset of `NSEvent.ModifierFlags` that participates
/// in user-rebindable shortcuts. ⌘ ⌥ ⌃ ⇧ Fn.
struct Modifiers: OptionSet, Hashable, Codable {
    let rawValue: UInt

    static let command  = Modifiers(rawValue: 1 << 0)
    static let option   = Modifiers(rawValue: 1 << 1)
    static let control  = Modifiers(rawValue: 1 << 2)
    static let shift    = Modifiers(rawValue: 1 << 3)
    static let function = Modifiers(rawValue: 1 << 4)

    private static let appKitFlags: [(Modifiers, NSEvent.ModifierFlags)] =
        [(.command, .command), (.option, .option), (.control, .control), (.shift, .shift), (.function, .function)]

    init(rawValue: UInt) { self.rawValue = rawValue }

    init(_ flags: NSEvent.ModifierFlags) {
        self.init(Self.appKitFlags.filter { flags.contains($0.1) }.map(\.0))
    }

    /// Inverse mapping for round-tripping to AppKit menu keyEquivalent masks.
    var nsFlags: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(Self.appKitFlags.filter { contains($0.0) }.map(\.1))
    }
}

/// A single key chord. Glyph keys store the layout's unmodified character for the key plus
/// the exact modifiers held (US Shift+= records as "=" with Shift); special keys store an
/// empty character. `keyCode` is kept for special keys and the position fallback described
/// in ShortcutMatching.
struct KeyChord: Codable {
    let keyCode: UInt16
    let character: String
    let modifiers: Modifiers

    /// F1-F20 in order.
    private static let functionKeys: [UInt16] = [0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D,
                                                 0x67, 0x6F, 0x69, 0x6B, 0x71, 0x6A, 0x40, 0x4F, 0x50, 0x5A]

    /// Display token of every special key except Help (0x72), which has none.
    private static let specialKeyTokens: [UInt16: String] = {
        var t: [UInt16: String] = [0x7B: "←", 0x7C: "→", 0x7D: "↓", 0x7E: "↑",
                                   0x73: "↖", 0x77: "↘", 0x74: "⇞", 0x79: "⇟",
                                   0x31: "␣", 0x24: "⏎", 0x4C: "⌤", 0x30: "⇥",
                                   0x35: "Esc", 0x33: "⌫", 0x75: "⌦"]
        for (i, code) in functionKeys.enumerated() { t[code] = "F\(i + 1)" }
        return t
    }()

    /// Keys without a layout-dependent glyph. They match by key code.
    static func isSpecialKey(_ k: UInt16) -> Bool { specialKeyTokens[k] != nil || k == 0x72 }

    /// Keys macOS flags with `.function` without a physical Fn press: arrows, Home/End,
    /// Page Up/Down, forward delete and F-keys. Stripped when recording.
    static func isImplicitFn(_ k: UInt16) -> Bool {
        (0x7B...0x7E).contains(k) || [0x73, 0x77, 0x74, 0x79, 0x75].contains(k) || functionKeys.contains(k)
    }
}

extension KeyChord {
    init(input: ShortcutMatching.Input) {
        self.init(keyCode: input.keyCode, character: input.baseGlyph, modifiers: input.modifiers)
    }

    init(event: NSEvent) {
        self.init(input: ShortcutMatching.Input(event: event))
    }
}

/// Identity is what the exact matching tier compares: glyph and modifiers for glyph keys,
/// so the same glyph recorded on two layouts is one binding, key code and modifiers for
/// special keys.
extension KeyChord: Hashable {
    static func == (l: KeyChord, r: KeyChord) -> Bool {
        guard l.modifiers == r.modifiers else { return false }
        let lSpecial = isSpecialKey(l.keyCode)
        guard lSpecial == isSpecialKey(r.keyCode) else { return false }
        return lSpecial ? l.keyCode == r.keyCode : l.character == r.character
    }

    func hash(into h: inout Hasher) {
        h.combine(modifiers)
        if Self.isSpecialKey(keyCode) {
            h.combine(keyCode)
        } else {
            h.combine(character)
        }
    }
}

extension ShortcutMatching.Input {
    init(event: NSEvent) {
        self.init(keyCode: event.keyCode,
                  modifiers: Modifiers(event.modifierFlags),
                  base: event.characters(byApplyingModifiers: []),
                  produced: event.characters,
                  ignoringModifiers: event.charactersIgnoringModifiers)
    }
}

extension KeyChord {
    /// Virtual keyCode for Escape. Named constant to replace magic 0x35 in call sites.
    static let escKeyCode: UInt16 = 0x35

    /// Apple HIG combos that shouldn't be silently hijacked. Glyph chords compare by
    /// character (see ==), so the key code is irrelevant here.
    private static let systemReservedSet = Set("qwn,hfracvxzm".map {
        KeyChord(keyCode: 0, character: String($0), modifiers: .command)
    } + [KeyChord(keyCode: 0, character: "h", modifiers: [.command, .option])])

    var isSystemReserved: Bool { Self.systemReservedSet.contains(self) }

    /// Whether the dispatcher consumes this chord before shortcut lookup wherever an
    /// action of `scope` could fire, so binding it would never trigger the action.
    func isReservedForNavigation(in scope: ContextScope) -> Bool {
        guard let key = NavigationKey(keyCode: keyCode, modifiers: modifiers) else { return false }
        return !key.scope.isDisjoint(with: scope)
    }

    /// AppKit matches menu key equivalents against typed text, so only ⌘ or ⌃ chords with
    /// a glyph are safe to mirror into the menu; a Shift- or Option-only letter would be
    /// taken from text fields.
    var isMenuKeyEquivalentEligible: Bool {
        !character.isEmpty && !Self.isSpecialKey(keyCode)
            && !modifiers.isDisjoint(with: [.command, .control])
    }
}

extension KeyChord {
    /// Human-readable glyph string. Modifier order matches macOS menu convention: Fn ⌃ ⌥ ⇧ ⌘.
    var displayString: String {
        var s = ""
        if modifiers.contains(.function) && !KeyChord.isImplicitFn(keyCode) { s += "Fn" }
        if modifiers.contains(.control)  { s += "⌃" }
        if modifiers.contains(.option)   { s += "⌥" }
        if modifiers.contains(.shift)    { s += "⇧" }
        if modifiers.contains(.command)  { s += "⌘" }
        s += Self.keyToken(keyCode: keyCode, character: character)
        return s
    }

    static func keyToken(keyCode: UInt16, character: String) -> String {
        specialKeyTokens[keyCode] ?? (character.isEmpty ? "?" : character.uppercased())
    }
}

/// Keys the dispatcher handles itself before shortcut lookup (KeyShortcut.swift). Settings
/// refuses to bind them in a scope where they are consumed. A new hard-coded key gets a
/// case here and its handler there.
enum NavigationKey {
    /// Bare or Shift arrows move the sidebar and grid selection.
    case browserArrows
    /// Tab / Shift+Tab cycle focus through the panes.
    case focusCycle
    /// Bare Return / keypad Enter / F2 rename, or open and close the viewer.
    case renameOrOpen

    /// Where the dispatcher consumes the key.
    var scope: ContextScope { self == .browserArrows ? .browser : .both }

    /// Fn is ignored, as macOS sets it on arrows and F-keys.
    init?(keyCode: UInt16, modifiers: Modifiers) {
        switch (keyCode, modifiers.subtracting(.function)) {
        case (0x7B...0x7E, []), (0x7B...0x7E, .shift): self = .browserArrows  // ← → ↓ ↑
        case (0x30, []), (0x30, .shift):               self = .focusCycle     // tab
        case (0x24, []), (0x4C, []), (0x78, []):       self = .renameOrOpen   // return, keypad enter, F2
        default: return nil
        }
    }
}

extension Notification.Name {
    /// Posted after every ShortcutStore mutation.
    static let shortcutsChanged = Notification.Name("shortcutsChanged")
}
