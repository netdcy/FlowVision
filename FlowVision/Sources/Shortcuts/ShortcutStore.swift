//
//  ShortcutStore.swift
//  FlowVision
//
//  Each action holds zero, one, or many KeyChords. Persists to UserDefaults
//  (`shortcutBindings.v2`) and posts `.shortcutsChanged` on every mutation.
//  Main-thread only, no locking.
//

import Cocoa

final class ShortcutStore {
    static let shared = ShortcutStore()

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// User overrides. A missing key means defaults; an empty array means the user cleared
    /// every chord, so defaults don't sneak back.
    private var bindings: [ShortcutAction: [KeyChord]] = [:]

    /// Exact-match index keyed by chord identity (see KeyChord ==). Multiple actions may
    /// share a chord when their scopes are disjoint; `verdict` enforces that, not the store.
    private var reverseIndex: [KeyChord: [ShortcutAction]] = [:]

    /// Bare-symbol bindings by glyph and ⌘/⌃, for the symbol tier in ShortcutMatching.
    private var symbolIndex: [ShortcutMatching.GlyphKey: [ShortcutAction]] = [:]

    /// Glyph bindings by recorded key position, for the position tier in ShortcutMatching.
    private var positionIndex: [ShortcutMatching.PositionKey: [(glyph: String, action: ShortcutAction)]] = [:]

    // v2 is the first format ever persisted (no build wrote a v1 blob), so there
    // is nothing to migrate from. Bump the suffix only alongside a migration.
    private let defaultsKey = "shortcutBindings.v2"

    // MARK: - Wire format v2

    private struct Wire: Codable {
        let version: Int
        let entries: [Entry]
    }

    private struct Entry: Codable {
        let action: ShortcutAction?
        let chords: [KeyChord]

        init(action: ShortcutAction?, chords: [KeyChord]) {
            self.action = action
            self.chords = chords
        }

        /// An unreadable chord list would otherwise load as "user cleared every chord", and
        /// an unknown action would fail the whole blob. Both drop just this entry.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let chords = try? c.decode([KeyChord].self, forKey: .chords)
            self.init(action: chords == nil ? nil : (try? c.decode(ShortcutAction.self, forKey: .action)),
                      chords: chords ?? [])
        }
    }

    // MARK: - Public API

    func chords(for action: ShortcutAction) -> [KeyChord] {
        bindings[action] ?? action.defaultChords
    }

    func load() {
        bindings = [:]
        if let data = defaults.data(forKey: defaultsKey),
           let wire = try? JSONDecoder().decode(Wire.self, from: data), wire.version == 2 {
            for entry in wire.entries {
                if let action = entry.action { bindings[action] = entry.chords }
            }
        }
        rebuildIndex()
    }

    /// Replaces the chord at an existing `index`.
    func setChord(_ chord: KeyChord, at index: Int, for action: ShortcutAction) {
        var current = chords(for: action)
        guard current.indices.contains(index) else { return }
        current[index] = chord
        commit(current, for: action)
    }

    func appendChord(_ chord: KeyChord, for action: ShortcutAction) {
        commit(chords(for: action) + [chord], for: action)
    }

    func removeChord(at index: Int, for action: ShortcutAction) {
        var current = chords(for: action)
        guard current.indices.contains(index) else { return }
        current.remove(at: index)
        commit(current, for: action)
    }

    /// Removes `chord` from every action in `actions` with a single `.shortcutsChanged`.
    func batchRemove(chord: KeyChord, from actions: [ShortcutAction]) {
        let affected = actions.filter { chords(for: $0).contains(chord) }
        guard !affected.isEmpty else { return }
        for action in affected { bindings[action] = chords(for: action).filter { $0 != chord } }
        didChange()
    }

    /// Reset `action` to its built-in defaults (or empty if no default).
    func reset(_ action: ShortcutAction) {
        bindings.removeValue(forKey: action)
        didChange()
    }

    /// Wipe all custom bindings, restore defaults.
    func resetAll() {
        bindings.removeAll()
        defaults.removeObject(forKey: defaultsKey)
        rebuildIndex()
        NotificationCenter.default.post(name: .shortcutsChanged, object: nil)
    }

    /// How Settings should treat recording `chord` for `action`, checked in this order.
    enum Verdict: Equatable {
        case accept
        /// Another action's locked primary (Cmd+Q on Quit).
        case locked
        /// The dispatcher handles the key itself wherever `action` fires.
        case reservedForNavigation
        /// Bound to these actions where `action` can also fire; reassigning asks first.
        case conflicts([ShortcutAction])
        /// A macOS convention (Cmd+W, Cmd+H, ...) the action doesn't own by default; asks first.
        case systemReserved
    }

    func verdict(binding chord: KeyChord, to action: ShortcutAction) -> Verdict {
        if ShortcutAction.allCases.contains(where: { $0 != action && $0.hasLockedPrimary && $0.defaultChords.first == chord }) {
            return .locked
        }
        if chord.isReservedForNavigation(in: action.scope) { return .reservedForNavigation }
        let others = (reverseIndex[chord] ?? []).filter { $0 != action && !$0.scope.isDisjoint(with: action.scope) }
        if !others.isEmpty { return .conflicts(others) }
        return chord.isSystemReserved && !action.defaultChords.contains(chord) ? .systemReserved : .accept
    }

    /// Candidate actions for a key event, grouped into ShortcutMatching's tiers (exact,
    /// symbol, position). A glyph and its zoom-cluster partner get separate tiers so a '+'
    /// binding that declines never hands the key to '='. The dispatcher runs only the
    /// first tier with an eligible action.
    func candidateTiers(for input: ShortcutMatching.Input) -> [[ShortcutAction]] {
        guard !input.baseGlyph.isEmpty else {
            let chord = KeyChord(keyCode: input.keyCode, character: "", modifiers: input.modifiers)
            return [reverseIndex[chord] ?? []]
        }

        var tiers = ShortcutMatching.equivalents(of: input.baseGlyph).map { glyph in
            reverseIndex[KeyChord(keyCode: input.keyCode, character: glyph, modifiers: input.modifiers)] ?? []
        }

        let produced = input.producedGlyph
        if produced != input.baseGlyph && ShortcutMatching.isSymbol(produced) {
            let mods = input.modifiers.intersection(ShortcutMatching.symbolModifiers)
            tiers += ShortcutMatching.equivalents(of: produced).map { glyph in
                symbolIndex[ShortcutMatching.GlyphKey(glyph: glyph, modifiers: mods)] ?? []
            }
        }

        // One action can hold two glyphs on the same key (recorded on two layouts), so only
        // this tier needs deduping; rebuildIndex already dedupes the others.
        let positionKey = ShortcutMatching.PositionKey(keyCode: input.keyCode, modifiers: input.modifiers)
        var seen: Set<ShortcutAction> = []
        tiers.append((positionIndex[positionKey] ?? [])
            .filter { ShortcutMatching.allowsPositionMatch(eventGlyph: input.baseGlyph, boundGlyph: $0.glyph) }
            .map(\.action)
            .filter { seen.insert($0).inserted })
        return tiers
    }

    // MARK: - Internals

    private func commit(_ chords: [KeyChord], for action: ShortcutAction) {
        bindings[action] = chords
        didChange()
    }

    private func didChange() {
        persist()
        rebuildIndex()
        NotificationCenter.default.post(name: .shortcutsChanged, object: nil)
    }

    private func rebuildIndex() {
        var exact: [KeyChord: [ShortcutAction]] = [:]
        var symbol: [ShortcutMatching.GlyphKey: [ShortcutAction]] = [:]
        var position: [ShortcutMatching.PositionKey: [(glyph: String, action: ShortcutAction)]] = [:]
        for action in ShortcutAction.allCases {
            // Dedupe within an action so intra-action chord duplicates
            // don't show up twice in reverseIndex[chord].
            var seen: Set<KeyChord> = []
            for chord in chords(for: action) where seen.insert(chord).inserted {
                exact[chord, default: []].append(action)
                guard !KeyChord.isSpecialKey(chord.keyCode), !chord.character.isEmpty else { continue }
                position[ShortcutMatching.PositionKey(keyCode: chord.keyCode, modifiers: chord.modifiers),
                         default: []].append((chord.character, action))
                if ShortcutMatching.isSymbol(chord.character)
                    && chord.modifiers.isSubset(of: ShortcutMatching.symbolModifiers) {
                    symbol[ShortcutMatching.GlyphKey(glyph: chord.character, modifiers: chord.modifiers),
                           default: []].append(action)
                }
            }
        }
        reverseIndex = exact
        symbolIndex = symbol
        positionIndex = position
    }

    private func persist() {
        let entries = ShortcutAction.allCases.compactMap { a in bindings[a].map { Entry(action: a, chords: $0) } }
        do {
            defaults.set(try JSONEncoder().encode(Wire(version: 2, entries: entries)), forKey: defaultsKey)
        } catch {
            NSLog("[shortcuts] ShortcutStore.persist failed: \(error)")
        }
    }
}

extension NSMenu {
    /// Mirrors each item's first menu-eligible chord (see `KeyChord.isMenuKeyEquivalentEligible`)
    /// into its key equivalent. Items opt in with an `identifier` equal to a ShortcutAction raw
    /// value; other chords clear it so AppKit doesn't take keys from text input.
    func syncShortcutKeyEquivalents(from store: ShortcutStore = .shared) {
        for item in items {
            if let id = item.identifier?.rawValue, let action = ShortcutAction(rawValue: id) {
                let chord = store.chords(for: action).first { $0.isMenuKeyEquivalentEligible }
                item.keyEquivalent = chord?.character ?? ""
                item.keyEquivalentModifierMask = chord?.modifiers.nsFlags ?? []
            }
            item.submenu?.syncShortcutKeyEquivalents(from: store)
        }
    }
}
