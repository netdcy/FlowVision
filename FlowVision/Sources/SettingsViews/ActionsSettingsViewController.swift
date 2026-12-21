//
//  ActionsSettingsViewController.swift
//  FlowVision
//
//  Two-column NSTableView. Each action shows one primary row + N extra rows,
//  one per additional bound chord. Primary row has [recorder][+][R]; extras
//  show [recorder][-]. Pending empty slots (from clicking +) live in the
//  controller until the user records into them.
//

import Settings
import Cocoa

private enum SettingsRow {
    case category(ShortcutCategory)
    /// `index` is the position within the action's chord list. Index 0 is the
    /// primary row (shows [+] and [R]); indices >= 1 are extra rows (show [-]).
    case actionSlot(ShortcutAction, index: Int)

    var isCategory: Bool {
        if case .category = self { return true }
        return false
    }
}

final class ActionsSettingsViewController: NSViewController, SettingsPane,
                                           NSTableViewDataSource, NSTableViewDelegate,
                                           NSSearchFieldDelegate {
    let paneIdentifier = Settings.PaneIdentifier.actions
    let paneTitle = NSLocalizedString("Actions", comment: "操作（设置里的面板）")
    let toolbarItemIcon = NSImage(systemSymbolName: "keyboard.badge.ellipsis",
                                   accessibilityDescription: "")!

    override var nibName: NSNib.Name? { nil }

    // MARK: - Controls

    private lazy var radioEnterKeyRename = NSButton(radioButtonWithTitle: NSLocalizedString("Rename", comment: ""),
        target: self, action: #selector(enterKeyToOpenToggled(_:)))
    private lazy var radioEnterKeyOpen = NSButton(radioButtonWithTitle: NSLocalizedString("Open / Close", comment: ""),
        target: self, action: #selector(enterKeyToOpenToggled(_:)))
    private lazy var radioEscKeyGoBack = NSButton(radioButtonWithTitle: NSLocalizedString("Go Back", comment: ""),
        target: self, action: #selector(escKeyFuncToggled(_:)))
    private lazy var radioEscKeyCloseWindow = NSButton(radioButtonWithTitle: NSLocalizedString("Close Window", comment: ""),
        target: self, action: #selector(escKeyFuncToggled(_:)))
    private let searchField = NSSearchField()
    private let tableView = NSTableView()

    private var rows: [SettingsRow] = []
    private var filterText = ""

    /// Empty recorder rows the user added via [+] that haven't been filled yet.
    /// Keyed by action. Count = number of trailing empty slots beyond stored chords.
    private var pendingExtraSlots: [ShortcutAction: Int] = [:]

    private static let nameColumnId    = NSUserInterfaceItemIdentifier("name")
    private static let bindingColumnId = NSUserInterfaceItemIdentifier("binding")

    // MARK: - View

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 760))
        root.autoresizingMask = [.width, .height]
        preferredContentSize = NSSize(width: 500, height: 760)

        // Grid keeps both radio pairs column-aligned. Radios sharing a superview
        // are grouped by action, so the Enter and Esc pairs stay independent.
        let radioGrid = NSGridView(views: [
            [Self.boldLabel(NSLocalizedString("Enter Key:", comment: "")), radioEnterKeyRename, radioEnterKeyOpen],
            [Self.boldLabel(NSLocalizedString("Esc Key:", comment: "")), radioEscKeyGoBack, radioEscKeyCloseWindow],
        ])
        radioGrid.columnSpacing = 12
        radioGrid.rowSpacing = 8
        radioGrid.rowAlignment = .firstBaseline

        searchField.delegate = self
        searchField.placeholderString = NSLocalizedString("Search shortcuts…", comment: "")

        tableView.dataSource = self
        tableView.delegate = self
        tableView.intercellSpacing = NSSize(width: 0, height: 2)
        tableView.allowsColumnReordering = false
        tableView.style = .inset
        tableView.floatsGroupRows = false
        tableView.headerView = nil

        let nameColumn = NSTableColumn(identifier: Self.nameColumnId)
        nameColumn.title = NSLocalizedString("Name", comment: "")
        nameColumn.minWidth = 120
        nameColumn.resizingMask = [.autoresizingMask, .userResizingMask]
        tableView.addTableColumn(nameColumn)

        let bindingColumn = NSTableColumn(identifier: Self.bindingColumnId)
        bindingColumn.title = NSLocalizedString("Binding", comment: "")
        bindingColumn.minWidth = 220
        bindingColumn.width = 230
        bindingColumn.maxWidth = 280
        bindingColumn.resizingMask = [.userResizingMask]
        tableView.addTableColumn(bindingColumn)

        let scroll = NSScrollView()
        scroll.documentView = tableView
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        let resetAllButton = NSButton(title: NSLocalizedString("Reset all to defaults", comment: ""),
                                      target: self, action: #selector(resetAllClicked(_:)))
        resetAllButton.bezelStyle = .rounded
        let bottomStack = NSStackView(views: [NSView(), resetAllButton])

        // NSStackView(views:) turns off autoresizing-mask constraints for itself and its views.
        let main = NSStackView(views: [radioGrid, searchField, scroll, bottomStack])
        main.orientation = .vertical
        main.spacing = 12
        main.alignment = .leading
        main.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)

        root.addSubview(main)
        NSLayoutConstraint.activate([
            main.topAnchor.constraint(equalTo: root.topAnchor),
            main.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            main.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            main.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 580),
        ] + [searchField, scroll, bottomStack].flatMap { [
            $0.leadingAnchor.constraint(equalTo: main.leadingAnchor, constant: 20),
            $0.trailingAnchor.constraint(equalTo: main.trailingAnchor, constant: -20),
        ] })

        self.view = root
    }

    private static func boldLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)
        return label
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        radioEnterKeyOpen.state   = globalVar.isEnterKeyToOpen ? .on  : .off
        radioEnterKeyRename.state = globalVar.isEnterKeyToOpen ? .off : .on

        radioEscKeyGoBack.state      = globalVar.isEscKeyToGoBack ? .on  : .off
        radioEscKeyCloseWindow.state = globalVar.isEscKeyToGoBack ? .off : .on

        reloadRows()
        // A binding change can change an action's row count; the table is small enough
        // to rebuild fully.
        NotificationCenter.default.addObserver(self, selector: #selector(reloadRows),
                                               name: .shortcutsChanged, object: nil)
    }

    // MARK: - Enter / Esc key + reset

    @objc func enterKeyToOpenToggled(_ sender: NSButton) {
        globalVar.isEnterKeyToOpen = sender === radioEnterKeyOpen
        UserDefaults.standard.set(globalVar.isEnterKeyToOpen, forKey: "isEnterKeyToOpen")
    }

    @objc func escKeyFuncToggled(_ sender: NSButton) {
        globalVar.isEscKeyToGoBack = sender === radioEscKeyGoBack
        UserDefaults.standard.set(globalVar.isEscKeyToGoBack, forKey: "isEscKeyToGoBack")
    }

    @objc func resetAllClicked(_ sender: NSButton) {
        if showConfirmation(title: NSLocalizedString("Reset all shortcuts to defaults?", comment: ""),
                            message: NSLocalizedString("This will discard all your custom keyboard shortcuts.", comment: ""),
                            confirmButtonText: NSLocalizedString("Reset", comment: "")) {
            pendingExtraSlots.removeAll()
            ShortcutStore.shared.resetAll()
        }
    }

    fileprivate func resetRow(_ action: ShortcutAction) {
        pendingExtraSlots.removeValue(forKey: action)
        ShortcutStore.shared.reset(action)
    }

    fileprivate func addEmptySlot(_ action: ShortcutAction) {
        pendingExtraSlots[action, default: 0] += 1
        reloadRows()
    }

    fileprivate func removeSlot(_ action: ShortcutAction, at index: Int) {
        if index < ShortcutStore.shared.chords(for: action).count {
            ShortcutStore.shared.removeChord(at: index, for: action)
        } else if dropPendingSlot(action) {
            reloadRows()
        }
    }

    /// Drops one pending empty slot of `action`. Returns false if it had none.
    @discardableResult
    private func dropPendingSlot(_ action: ShortcutAction) -> Bool {
        guard let n = pendingExtraSlots[action], n > 0 else { return false }
        pendingExtraSlots[action] = n > 1 ? n - 1 : nil
        return true
    }

    // MARK: - Recorder commit + conflict handling

    fileprivate func onRecordedChord(_ chord: KeyChord?, for action: ShortcutAction, at index: Int) {
        guard let chord else { return removeSlot(action, at: index) }
        let stored = ShortcutStore.shared.chords(for: action)
        let isPendingSlot = index >= stored.count
        if !isPendingSlot && stored[index] == chord { return }

        let glyphs = chord.displayString
        func reject(_ format: String) {
            showInformation(title: NSLocalizedString("Reserved shortcut", comment: ""),
                            message: String(format: format, glyphs))
            if isPendingSlot { dropPendingSlot(action) }
            reloadRows()
        }

        switch ShortcutStore.shared.verdict(binding: chord, to: action) {
        case .accept:
            break
        case .locked:
            return reject(NSLocalizedString("locked.reserved.body",
                value: "%@ is reserved by the system and cannot be reassigned.", comment: "%@ is chord glyphs"))
        case .reservedForNavigation:
            return reject(NSLocalizedString("navigation.reserved.body",
                value: "%@ is used to navigate the file browser and can't trigger this action.",
                comment: "%@ is chord glyphs"))
        case .conflicts(let others):
            let fmt = NSLocalizedString("conflict.body", value: "%@ is already used by: %@.\nReassign?",
                                        comment: "%@ chord, %@ comma-separated names")
            guard showConfirmation(title: NSLocalizedString("Shortcut conflict", comment: ""),
                                   message: String(format: fmt, glyphs, others.map(\.displayName).joined(separator: ", ")),
                                   confirmButtonText: NSLocalizedString("Reassign", comment: "")) else {
                return reloadRows()
            }
            ShortcutStore.shared.batchRemove(chord: chord, from: others)
        case .systemReserved:
            let fmt = NSLocalizedString("system.override.body",
                                        value: "%@ is conventionally used by macOS. Use it anyway?", comment: "")
            guard showConfirmation(title: NSLocalizedString("Override system-reserved shortcut?", comment: ""),
                                   message: String(format: fmt, glyphs),
                                   confirmButtonText: NSLocalizedString("Use anyway", comment: "")) else {
                return reloadRows()
            }
        }

        if isPendingSlot {
            dropPendingSlot(action)
            ShortcutStore.shared.appendChord(chord, for: action)
        } else {
            ShortcutStore.shared.setChord(chord, at: index, for: action)
        }
    }

    // MARK: - Search

    func controlTextDidChange(_ obj: Notification) {
        filterText = searchField.stringValue
        reloadRows()
    }

    // MARK: - Row building

    private func slotCount(for action: ShortcutAction) -> Int {
        let stored = ShortcutStore.shared.chords(for: action).count
        // At least one row so actions without chords can be bound.
        return max(1, stored + (pendingExtraSlots[action] ?? 0))
    }

    /// Actions grouped by category and sorted by display name; neither changes at runtime.
    private static let sections = ShortcutCategory.allCases.map { cat in
        (cat, ShortcutAction.allCases
            .filter { $0.category == cat }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending })
    }

    @objc private func reloadRows() {
        rows = Self.sections.flatMap { cat, actions -> [SettingsRow] in
            let shown = actions.filter(matchesFilter)
            guard !shown.isEmpty else { return [] }
            return [.category(cat)] + shown.flatMap { action in
                (0..<slotCount(for: action)).map { SettingsRow.actionSlot(action, index: $0) }
            }
        }
        tableView.reloadData()
    }

    private func matchesFilter(_ action: ShortcutAction) -> Bool {
        guard !filterText.isEmpty else { return true }
        if action.displayName.localizedCaseInsensitiveContains(filterText) { return true }
        if action.category.displayName.localizedCaseInsensitiveContains(filterText) { return true }
        return ShortcutStore.shared.chords(for: action).contains {
            $0.displayString.localizedCaseInsensitiveContains(filterText)
        }
    }

    // MARK: - NSTableViewDataSource

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    // MARK: - NSTableViewDelegate

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { rows[row].isCategory }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { rows[row].isCategory ? 24 : 28 }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { !rows[row].isCategory }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let isNameColumn = tableColumn?.identifier == Self.nameColumnId
        switch rows[row] {
        case .category(let cat):
            // Group rows get a nil column; skip the binding column if asked for it.
            guard tableColumn == nil || isNameColumn else { return nil }
            let cell = labelCell("CategoryCell", font: .boldSystemFont(ofSize: NSFont.systemFontSize),
                                 leading: 4, trailing: 0, lineBreak: .byClipping)
            cell.textField?.stringValue = cat.displayName
            return cell
        case .actionSlot(let action, let index) where isNameColumn:
            let cell = labelCell("NameCell", font: .systemFont(ofSize: NSFont.systemFontSize),
                                 leading: 8, trailing: 4, lineBreak: .byTruncatingTail)
            // Only the primary slot shows the action name.
            cell.textField?.stringValue = index == 0 ? action.displayName : ""
            return cell
        case .actionSlot(let action, let index):
            let cell = tableView.makeView(withIdentifier: BindingCell.reuseId, owner: self) as? BindingCell ?? BindingCell()
            cell.configure(for: action, at: index, host: self)
            return cell
        }
    }

    /// A reused cell holding one vertically centered label.
    private func labelCell(_ id: String, font: NSFont, leading: CGFloat, trailing: CGFloat,
                           lineBreak: NSLineBreakMode) -> NSTableCellView {
        let id = NSUserInterfaceItemIdentifier(id)
        if let cell = tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView { return cell }
        let cell = NSTableCellView()
        cell.identifier = id
        let label = NSTextField(labelWithString: "")
        label.font = font
        label.lineBreakMode = lineBreak
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        cell.textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: leading),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -trailing),
        ])
        return cell
    }
}

// MARK: - Binding cell

private final class BindingCell: NSTableCellView {
    static let reuseId = NSUserInterfaceItemIdentifier("BindingCell")

    private let recorder = ShortcutRecorderView()
    private lazy var plusButton  = button("+", #selector(plusTapped), NSLocalizedString("Add another shortcut", comment: ""))
    private lazy var minusButton = button("−", #selector(minusTapped), NSLocalizedString("Remove this shortcut", comment: ""))
    private lazy var resetButton = button("↺", #selector(resetTapped), NSLocalizedString("Reset to default", comment: ""))
    private weak var host: ActionsSettingsViewController?
    private var action: ShortcutAction?
    private var index: Int = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        identifier = Self.reuseId

        // Every button is added once and hidden per slot; the stack skips hidden views, so
        // [-] sits where [+] does and [R] trails on the primary row only.
        let stack = NSStackView(views: [recorder, plusButton, minusButton, resetButton])
        stack.spacing = 6
        stack.setHuggingPriority(.required, for: .horizontal)
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
            recorder.widthAnchor.constraint(equalToConstant: 130),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not implemented") }

    private func button(_ title: String, _ action: Selector, _ toolTip: String) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.bezelStyle = .roundRect
        b.font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        b.toolTip = toolTip
        return b
    }

    func configure(for action: ShortcutAction, at index: Int, host: ActionsSettingsViewController) {
        self.action = action
        self.index = index
        self.host = host

        let chords = ShortcutStore.shared.chords(for: action)
        let chordForSlot = index < chords.count ? chords[index] : nil
        let isLockedPrimary = action.hasLockedPrimary && index == 0

        recorder.isEnabled = !isLockedPrimary
        recorder.toolTip = isLockedPrimary
            ? NSLocalizedString("This shortcut is system-locked. Use [+] to add alternates.",
                                comment: "locked recorder tooltip")
            : nil
        recorder.chord = chordForSlot
        recorder.onChange = { [weak self, weak host] chord in
            guard let self, let host, let action = self.action else { return }
            host.onRecordedChord(chord, for: action, at: self.index)
        }

        // [+] needs a filled primary slot: an empty primary is already the place to record.
        plusButton.isHidden  = index != 0
        plusButton.isEnabled = chordForSlot != nil
        resetButton.isHidden = index != 0
        minusButton.isHidden = index == 0
    }

    @objc private func plusTapped() {
        guard let action, let host else { return }
        host.addEmptySlot(action)
    }

    @objc private func minusTapped() {
        guard let action, let host else { return }
        host.removeSlot(action, at: index)
    }

    @objc private func resetTapped() {
        guard let action, let host else { return }
        host.resetRow(action)
    }
}
