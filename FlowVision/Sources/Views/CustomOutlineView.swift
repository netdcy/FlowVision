//
//  CustomOutlineView.swift
//  FlowVision
//

import Foundation
import Cocoa

final class SidebarScrollView: NSScrollView {
    static let outlineBackground = NSColor(named: "OutlineViewBgColor") ?? .controlBackgroundColor

    private let leftGap = makeGapView()
    private let rightGap = makeGapView()

    private static func makeGapView() -> NSBox {
        let box = NSBox()
        box.boxType = .custom
        box.borderWidth = 0
        box.titlePosition = .noTitle
        box.fillColor = outlineBackground
        return box
    }

    override func tile() {
        super.tile()
        guard scrollerStyle == .legacy,
              let horizontal = horizontalScroller, !horizontal.isHidden else {
            leftGap.removeFromSuperview()
            rightGap.removeFromSuperview()
            return
        }

        // 填充窗口圆角和滚动条交汇处的留白，保留系统的滚动条布局。
        // Fill the gaps at the window corner and scroller junction without moving the scroller.
        let frame = horizontal.frame
        func fillGap(_ box: NSBox, from minX: CGFloat, to maxX: CGFloat) {
            guard maxX > minX else {
                box.removeFromSuperview()
                return
            }
            box.frame = NSRect(x: minX, y: frame.minY, width: maxX - minX, height: frame.height)
            if box.superview == nil { addSubview(box) }
        }
        fillGap(leftGap, from: bounds.minX, to: frame.minX)
        fillGap(rightGap, from: frame.maxX, to: bounds.maxX)
    }
}

final class SidebarScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }
    override var isOpaque: Bool { false }

    override var scrollerStyle: NSScroller.Style {
        didSet { updateBackground() }
    }

    private var isHovered = false {
        didSet { needsDisplay = true }
    }

    override func awakeFromNib() {
        super.awakeFromNib()
        updateBackground()
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBackground()
    }

    // AppKit 可能裁剪轨道绘制区域，用整个滚动条的背景层铺满常驻滚动条。
    // AppKit may clip the slot, so color the full backing layer for legacy scrollers.
    private func updateBackground() {
        guard let layer else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer.backgroundColor = scrollerStyle == .legacy ? SidebarScrollView.outlineBackground.cgColor : nil
        }
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isHovered = false
    }

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}

    override func drawKnob() {
        // 系统已在两端预留 1 或 2 pt，仅在绘制时补足到 5 pt，保留原有拖动范围。
        // Bring AppKit's 1 or 2 pt end gaps to 5 pt without changing the drag target.
        let endInset: CGFloat = scrollerStyle == .overlay ? 4 : 3
        let isVertical = bounds.height > bounds.width
        var knob = rect(for: .knob).insetBy(dx: isVertical ? 0 : endInset,
                                            dy: isVertical ? endInset : 0)
        guard !knob.isEmpty else { return }
        let width: CGFloat = isHovered ? 6 : 6 // 悬停宽度 : 常态宽度
        if isVertical {
            knob.origin.x = (bounds.midX - width / 2).rounded()
            knob.size.width = width
        } else {
            knob.origin.y = (bounds.midY - width / 2).rounded()
            knob.size.height = width
        }
        let alpha: CGFloat = isHovered || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.5 : 0.28
        NSColor.labelColor.withAlphaComponent(alpha).setFill()
        NSBezierPath(roundedRect: knob, xRadius: width / 2, yRadius: width / 2).fill()
    }
}

class CustomOutlineView: NSOutlineView, NSMenuDelegate {
    
    var curRightClickedPath = ""
    var curRightClickedIndex = -1
    
    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        guard result else { return false }
        log("CustomOutlineView becomeFirstResponder")
        if let pane = getViewController(self) {
            pane.publicVar.isOutlineViewFirstResponder = true
            pane.paneContainer?.setActivePane(pane, moveFocus: false)
        }
        return result
    }
    
    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        guard result else { return false }
        log("CustomOutlineView resignFirstResponder")
        getViewController(self)?.publicVar.isOutlineViewFirstResponder = false
        return result
    }
    
    override func keyDown(with event: NSEvent) {
        // 不执行任何操作，从而忽略按键，避免字母定位与目录切换快捷键同时触发
        // Do nothing to ignore key press, avoid letter navigation and directory switch shortcut triggering simultaneously
        // super.keyDown(with: event)
        return
    }
    
    override func mouseDown(with event: NSEvent) {
        guard let viewController = getViewController(self) else { return }
        let locationInWindow = event.locationInWindow
        let locationInOutlineView = convert(locationInWindow, from: nil)
        let clickedRow = row(at: locationInOutlineView)
        
        // 检查是否在有效的区域内点击
        // Check if clicking in valid area
        // 为了解决点击目录树后，在右边CollectionView中空白处快速右击左击，会出现目录树异常响应的问题
        // To solve the issue where after clicking directory tree, quickly right-clicking and left-clicking in blank area of CollectionView on the right causes abnormal response in directory tree
        // 且弹出重命名对话框时异常响应的问题
        // And abnormal response when rename dialog pops up
        if clickedRow >= 0 && !viewController.publicVar.isInSearchState && NSApp.modalWindow == nil && self.window?.attachedSheet == nil {
            super.mouseDown(with: event)
            viewController.restoreBrowserFocus()
        } else {
            // 如果点击区域无效，不执行默认的点击处理
            // If click area is invalid, don't execute default click handling
            nextResponder?.mouseDown(with: event)
        }
    }
    
    override func rightMouseDown(with event: NSEvent) {
        if let viewController = getViewController(self),
           !viewController.publicVar.isInSearchState,
           NSApp.modalWindow == nil, self.window?.attachedSheet == nil {
            self.window?.makeFirstResponder(self)
        }
        super.rightMouseDown(with: event)
    }
    
    func menuDidClose(_ menu: NSMenu) {
        // curRightClickedPath = ""
        curRightClickedIndex = -1

        (self.delegate as? CustomOutlineViewManager)?.ifActWhenSelected=false
        let selectedRows = self.selectedRowIndexes
        self.reloadData()
        self.selectRowIndexes(selectedRows, byExtendingSelection: false)
        (self.delegate as? CustomOutlineViewManager)?.ifActWhenSelected=true
    }
    
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let viewController = getViewController(self) else { return nil }
        
        let locationInView = self.convert(event.locationInWindow, from: nil)
        let clickedRow = self.row(at: locationInView)

        if clickedRow != -1 {
            // self.selectRowIndexes(IndexSet(integer: clickedRow), byExtendingSelection: false)
            
            guard let item = self.item(atRow: clickedRow) as? TreeNode else { return nil }
            curRightClickedPath=item.fullPath
            curRightClickedIndex=clickedRow
            
            (self.delegate as? CustomOutlineViewManager)?.ifActWhenSelected=false
            let selectedRows = self.selectedRowIndexes
            self.reloadData()
            self.selectRowIndexes(selectedRows, byExtendingSelection: false)
            (self.delegate as? CustomOutlineViewManager)?.ifActWhenSelected=true

            var canPasteOrMove=true
            let pasteboard = NSPasteboard.general
            let types = pasteboard.types ?? []
            if !types.contains(.fileURL) {
                canPasteOrMove=false
            }

            // 创建菜单
            // Create menu
            let menu = NSMenu()
            menu.autoenablesItems = false
            
            let actionItemOpenInNewTab = menu.addItem(withTitle: NSLocalizedString("Open in New Tab", comment: "在新标签页中打开"), action: #selector(actOpenInNewTab), keyEquivalent: "")

            if curRightClickedPath.hasPrefix("file:///VirtualFinderTagsFolder") {
                
            } else {
                
                menu.addItem(NSMenuItem.separator())
                
                menu.addItem(withTitle: NSLocalizedString("Show in Finder", comment: "在Finder中显示"), action: #selector(actShowInFinder), keyEquivalent: "")
                
                let actionItemGetInfo = menu.addItem(withTitle: NSLocalizedString("file-rightmenu-get-info", comment: "显示简介"), action: #selector(actGetInfoFromMenu(_:)), keyEquivalent: "i")
                actionItemGetInfo.keyEquivalentModifierMask = []
                
                menu.addItem(NSMenuItem.separator())
                
                let actionItemSort = menu.addItem(withTitle: NSLocalizedString("Sort", comment: "排序"), action: nil, keyEquivalent: "")
                actionItemSort.keyEquivalentModifierMask = []
                
                let sortSubmenu = NSMenu()
                let sortTypes: [(SortType, String)] = [
                    (.pathA, NSLocalizedString("sort-pathA", comment: "文件名")),
                    (.pathZ, NSLocalizedString("sort-pathZ", comment: "文件名(降序)")),
                    (.createDateA, NSLocalizedString("sort-createDateA", comment: "创建日期")),
                    (.createDateZ, NSLocalizedString("sort-createDateZ", comment: "创建日期(降序)")),
                    (.modDateA, NSLocalizedString("sort-modDateA", comment: "修改日期")),
                    (.modDateZ, NSLocalizedString("sort-modDateZ", comment: "修改日期(降序)")),
                    (.addDateA, NSLocalizedString("sort-addDateA", comment: "添加日期")),
                    (.addDateZ, NSLocalizedString("sort-addDateZ", comment: "添加日期(降序)"))
                ]
                
                let currentDirTreeSortType = SortType(rawValue: Int(viewController.publicVar.profile.getValue(forKey: "dirTreeSortType")) ?? 0)
                
                for (sortType, title) in sortTypes {
                    let item = sortSubmenu.addItem(withTitle: title, action: #selector(actSortByType(_:)), keyEquivalent: "")
                    item.target = self
                    item.representedObject = sortType
                    if sortType == currentDirTreeSortType {
                        item.state = .on
                    }
                }
                
                actionItemSort.submenu = sortSubmenu
                
                menu.addItem(NSMenuItem.separator())
                
                let actionItemDelete = menu.addItem(withTitle: NSLocalizedString("Move to Trash", comment: "移动到废纸篓"), action: #selector(actDeleteFromMenu(_:)), keyEquivalent: "\u{8}")
                actionItemDelete.keyEquivalentModifierMask = []
                
                menu.addItem(NSMenuItem.separator())
                
                let actionItemRename = menu.addItem(withTitle: NSLocalizedString("Rename", comment: "重命名"), action: #selector(actRenameFromMenu(_:)), keyEquivalent: "r")
                actionItemRename.keyEquivalentModifierMask = []
                
                let actionItemCopy = menu.addItem(withTitle: NSLocalizedString("Copy", comment: "复制"), action: #selector(actCopyFromMenu(_:)), keyEquivalent: "c")
                
                let actionItemCopyPath = menu.addItem(withTitle: NSLocalizedString("Copy Path", comment: "复制路径"), action: #selector(actCopyPath), keyEquivalent: "")
                
                let actionItemPaste = menu.addItem(withTitle: NSLocalizedString("Paste", comment: "粘贴"), action: #selector(actPaste), keyEquivalent: "v")
                actionItemPaste.isEnabled = canPasteOrMove
                
                let actionItemMove = menu.addItem(withTitle: NSLocalizedString("Move Here", comment: "移动到此"), action: #selector(actMove), keyEquivalent: "v")
                actionItemMove.keyEquivalentModifierMask = [.command,.option]
                actionItemMove.isEnabled = canPasteOrMove

                menu.addItem(NSMenuItem.separator())

                let finderTagMenu = NSMenu()
                let finderTagMenuItem = NSMenuItem(title: NSLocalizedString("Finder Tags", comment: "Finder标签"), action: nil, keyEquivalent: "")
                finderTagMenuItem.submenu = finderTagMenu

                // if let folderURL = URL(string: curRightClickedPath) {
                //     let currentTags = FinderTagHelper.readTags(from: folderURL)
                //     for tag in FinderTag.all {
                //         let item = finderTagMenu.addItem(withTitle: NSLocalizedString(tag.name, comment: ""), action: #selector(actToggleFinderTag(_:)), keyEquivalent: "")
                //         item.representedObject = tag.name
                //         if currentTags.contains(tag.name) {
                //             item.state = .on
                //         }
                //         item.image = tag.dotImage
                //     }
                // }

                // finderTagMenu.addItem(NSMenuItem.separator())
                // finderTagMenu.addItem(withTitle: NSLocalizedString("Remove All Tags", comment: "移除所有标签"), action: #selector(actRemoveAllFinderTags), keyEquivalent: "")

                // finderTagMenu.addItem(NSMenuItem.separator())
                finderTagMenu.addItem(withTitle: NSLocalizedString("Scan & Update Enhanced Index", comment: "扫描并更新增强索引"), action: #selector(actScanEnhancedIndex), keyEquivalent: "")

                // let scanEnhancedIndexReadmeItem = NSMenuItem(title: NSLocalizedString("Readme...", comment: "说明..."), action: #selector(actScanEnhancedIndexReadmeAction), keyEquivalent: "")
                // scanEnhancedIndexReadmeItem.target = self
                // finderTagMenu.addItem(scanEnhancedIndexReadmeItem)

                finderTagMenu.addItem(NSMenuItem.separator())
                finderTagMenu.addItem(withTitle: NSLocalizedString("Learn More...", comment: "了解更多..."), action: #selector(actTagLearnMore), keyEquivalent: "")

                for item in finderTagMenu.items where item.action != nil { item.target = self }
                menu.addItem(finderTagMenuItem)
                
                menu.addItem(NSMenuItem.separator())
                
                let actionItemOpenInTerminal = menu.addItem(withTitle: NSLocalizedString("Open in Terminal", comment: "在终端中打开"), action: #selector(actOpenInTerminal), keyEquivalent: "")

                menu.addItem(NSMenuItem.separator())

                let actionItemNewFolder = menu.addItem(withTitle: NSLocalizedString("New Folder", comment: "新建文件夹"), action: #selector(actNewFolder), keyEquivalent: "n")
                actionItemNewFolder.keyEquivalentModifierMask = [.command,.shift]
                
            }
            
            menu.addItem(NSMenuItem.separator())

            let actionItemAutoExpand = menu.addItem(withTitle: NSLocalizedString("Follow Current Folder", comment: "跟随当前目录"), action: #selector(actAutoExpand), keyEquivalent: "")
            actionItemAutoExpand.keyEquivalentModifierMask = []
            actionItemAutoExpand.state = globalVar.dirTreeAutoExpand ? .on : .off

            menu.addItem(NSMenuItem.separator())
            
            let actionItemRefresh = menu.addItem(withTitle: NSLocalizedString("Refresh", comment: "刷新"), action: #selector(refreshAll), keyEquivalent: "r")
            actionItemRefresh.keyEquivalentModifierMask = [.command]

            for item in menu.items where item.action != nil { item.target = self }
            menu.delegate = self

            return menu
        }

        return nil
    }
    
    func getFirstSelectedUrl() -> URL? {
        let selectedIndexes = self.selectedRowIndexes
        for index in selectedIndexes {
            if let item = self.item(atRow: index) as? TreeNode {
                return URL(string: item.fullPath)
            }
        }
        return nil
    }
    
    @objc func refreshTreeView() {
        getViewController(self)?.refreshTreeView()
    }
    
    @objc func refreshAll() {
        getViewController(self)?.handleUserRefresh()
    }

    @objc func actAutoExpand() {
        globalVar.dirTreeAutoExpand.toggle()
        UserDefaults.standard.set(globalVar.dirTreeAutoExpand, forKey: "dirTreeAutoExpand")
        (delegate as? CustomOutlineViewManager)?.saveExpandedItems()
    }
    
    @objc func actOpenInNewTab() {
        guard let url=URL(string: curRightClickedPath) else{return}
        if let appDelegate=NSApplication.shared.delegate as? AppDelegate {
            // 按住 Cmd 点击菜单项时在后台打开
            // Hold Cmd when clicking the menu item to open in background
            _ = appDelegate.createNewWindow(url.absoluteString, openInBackground: NSEvent.modifierFlags.contains(.command))
        }
    }

    @objc func actOpenInFinder() {
        guard let url=URL(string: curRightClickedPath) else{return}
        NSWorkspace.shared.open(url)
    }
    
    @objc func actShowInFinder() {
        guard let file=URL(string: curRightClickedPath) else{return}
//        let folderPath = (file.path.replacingOccurrences(of: "file://", with: "").removingPercentEncoding! as NSString).deletingLastPathComponent
//        NSWorkspace.shared.selectFile(file.path.replacingOccurrences(of: "file://", with: "").removingPercentEncoding!, inFileViewerRootedAtPath: folderPath)
        NSWorkspace.shared.activateFileViewerSelecting([file])
    }
    
    @objc private func actGetInfoFromMenu(_ sender: Any?) {
        actGetInfo(isByKeyboard: false)
    }

    func actGetInfo(isByKeyboard: Bool = false) {
        var url: URL?
        if isByKeyboard {
            url = getFirstSelectedUrl()
        }else{
            url=URL(string: curRightClickedPath)
        }
        guard let url = url else {return}
        
        getViewController(self)?.handleGetInfo([url])
    }
    
    @objc private func actRenameFromMenu(_ sender: Any?) {
        actRename(isByKeyboard: false)
    }

    func actRename(isByKeyboard: Bool = false) {
        var url: URL?
        if isByKeyboard {
            url = getFirstSelectedUrl()
        }else{
            url=URL(string: curRightClickedPath)
        }
        guard let url = url else {return}
        
        getViewController(self)?.handleRename(urls: [url])

        if curRightClickedIndex != self.selectedRowIndexes.first {
            refreshTreeView()
        }
    }
    
    @objc func actNewFolder() {
        guard let url=URL(string: curRightClickedPath) else{return}
        guard let viewController = getViewController(self) else{return}
        
        if viewController.handleNewFolder(targetURL: url).0 {
            if curRightClickedIndex != self.selectedRowIndexes.first {
                refreshTreeView()
            }
        }
    }
    
    @objc private func actCopyFromMenu(_ sender: Any?) {
        actCopy(isByKeyboard: false)
    }

    func actCopy(isByKeyboard: Bool = false) {
        var url: URL?
        if isByKeyboard {
            url = getFirstSelectedUrl()
        }else{
            url=URL(string: curRightClickedPath)
        }
        guard let url = url else {return}

        let pasteboard = NSPasteboard.general
        // 清除剪贴板现有内容
        // Clear existing clipboard contents
        pasteboard.clearContents()

        var urls=[URL]()
        urls.append(url)
        // 将文件URL添加到剪贴板
        // Add file URL to clipboard
        pasteboard.writeObjects(urls as [NSPasteboardWriting])

        // 复制操作重置剪切模式
        // Copy operation resets cut mode
        globalVar.isCutMode = false
        getViewController(self)?.clearCutItemsDimEffect()
    }
    
    @objc private func actDeleteFromMenu(_ sender: Any?) {
        actDelete(isByKeyboard: false, isShowPrompt: false)
    }

    func actDelete(isByKeyboard: Bool = false, isShowPrompt: Bool = true) {
        var url: URL?
        if isByKeyboard {
            url = getFirstSelectedUrl()
        }else{
            url=URL(string: curRightClickedPath)
        }
        guard let url = url else {return}
        
        let result = getViewController(self)?.handleDelete(fileUrls: [url], isShowPrompt: isByKeyboard && isShowPrompt)
        
        if result == true && curRightClickedIndex != self.selectedRowIndexes.first {
            refreshTreeView()
        }
    }
    
    @objc func actPaste() {
        guard let url=URL(string: curRightClickedPath) else{return}
        getViewController(self)?.handlePaste(targetURL: url)
        
        if curRightClickedIndex != self.selectedRowIndexes.first {
            refreshTreeView()
        }
    }
    
    @objc func actMove() {
        guard let url=URL(string: curRightClickedPath) else{return}
        getViewController(self)?.handleMove(targetURL: url)
        
        if curRightClickedIndex != self.selectedRowIndexes.first {
            refreshTreeView()
        }
    }

    @objc func actCopyPath() {
        guard let url=URL(string: curRightClickedPath) else{return}
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(url.path, forType: .string)
    }

    @objc func actOpenInTerminal() {
        guard let url=URL(string: curRightClickedPath) else{return}
        let task = Process()
        task.launchPath = "/usr/bin/open"
        task.arguments = ["-a", "Terminal", url.path]
        task.launch()
    }

    @objc func actToggleFinderTag(_ sender: NSMenuItem) {
        guard let tagName = sender.representedObject as? String,
              let url = URL(string: curRightClickedPath) else { return }
        getViewController(self)?.handleToggleFinderTag(tagName, urls: [url])
    }

    @objc func actRemoveAllFinderTags() {
        guard let url = URL(string: curRightClickedPath) else { return }
        getViewController(self)?.handleRemoveAllFinderTags(urls: [url])
    }

    @objc func actScanEnhancedIndex() {
        guard let url = URL(string: curRightClickedPath) else { return }
        getViewController(self)?.handleScanEnhancedIndex(url: url)
    }

    @objc func actScanEnhancedIndexReadmeAction() {
        getViewController(self)?.handleScanEnhancedIndexReadme()
    }

    @objc func actTagLearnMore() {
        getViewController(self)?.handleTagLearnMore()
    }

    @objc func actSortByType(_ sender: NSMenuItem) {
        guard let sortType = sender.representedObject as? SortType else { return }
        getViewController(self)?.changeDirSortType(sortType: sortType)
    }
}
