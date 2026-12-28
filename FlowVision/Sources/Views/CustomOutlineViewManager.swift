//
//  CustomOutlineViewManager.swift
//  FlowVision
//

import Foundation
import Cocoa

class CustomOutlineViewManager: NSObject {
    var fileDB: DatabaseModel
    var treeViewData: TreeViewModel
    var ifActWhenSelected = true
    weak var outlineView: NSOutlineView?
    
    private var adjustColumnWidthWorkItem: DispatchWorkItem?
    private let expandedItemsKey = "dirTreeExpandedItems"
    private var isRestoring = false
    
    init(fileDB: DatabaseModel, treeViewData: TreeViewModel, outlineView: NSOutlineView) {
        self.fileDB = fileDB
        self.treeViewData = treeViewData
        self.outlineView = outlineView
    }
}

extension CustomOutlineViewManager: NSOutlineViewDataSource {
    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let treeNode = item as? TreeNode else {
            return treeViewData.root?.children?.count ?? 0
        }
        return treeNode.children?.count ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let treeNode = item as? TreeNode else {
            return treeViewData.root?.children?[index] ?? ""
        }
        return treeNode.children?[index] ?? ""
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let treeNode = item as? TreeNode else {
            return false
        }
        if (treeNode.children?.count ?? 0) > 0 {
            return true
        }
        if treeNode.hasChild {
            return true
        }
        return false
    }
    func outlineViewItemWillExpand(_ notification: Notification) {
        if let item = notification.userInfo?["NSObject"] as? TreeNode {
            // 在这里执行你的代码
            // Execute your code here
            log("TreeData expand: \(item.fullPath)")
            treeViewData.expand(node: item, isLookSub: true)
        }
    }

}
extension CustomOutlineViewManager: NSOutlineViewDelegate {

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let treeNode = item as? TreeNode else { return nil }
        let view = outlineView.makeView(withIdentifier: NSUserInterfaceItemIdentifier("DataCell"), owner: self) as! CustomTableCellView
        view.textField?.stringValue = treeNode.localizedName ?? treeNode.name
        
        if treeNode.fullPath.contains("FlowVisionTitleFolder") {
            view.imageView?.image = NSImage(named: "AppIcon")
            view.imageView?.contentTintColor = nil
        } else if treeNode.fullPath.hasPrefix("file:///VirtualFinderTagsFolder") {
            let tagIcon = NSImage(systemSymbolName: "tag.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 14, weight: .regular))
            if let url = URL(string: treeNode.fullPath), url.path != "/VirtualFinderTagsFolder" {
                let tag = FinderTag.byName(url.lastPathComponent)
                if let dotImage = tag?.dotImage {
                    view.imageView?.image = dotImage
                    view.imageView?.contentTintColor = nil
                } else {
                    view.imageView?.image = tagIcon
                    view.imageView?.contentTintColor = .secondaryLabelColor
                }
            } else {
                view.imageView?.image = tagIcon
                view.imageView?.contentTintColor = .secondaryLabelColor
            }
        } else {
            let folderIcon = NSImage(named: NSImage.folderName)?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 20, weight: .regular))
            view.imageView?.image = folderIcon
            view.imageView?.contentTintColor = nil
        }
        
//        let backgroundView = NSView()
//        backgroundView.wantsLayer = true
//        backgroundView.layer?.backgroundColor = NSColor.lightGray.cgColor
//        view.addSubview(backgroundView, positioned: .below, relativeTo: view.textField)
//
//        // 确保背景视图填充整个cell
//        backgroundView.frame = view.bounds
//        backgroundView.autoresizingMask = [.width, .height]
        
        let isCut = globalVar.cutItemPaths.contains(treeNode.fullPath)
        if isCut {
            view.alphaValue = 0.4
        } else if treeNode.isHidden {
            view.alphaValue = 0.5
        } else {
            view.alphaValue = 1.0
        }
        
        return view
    }
    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard let outlineView = notification.object as? NSOutlineView else { return }
        
        let selectedIndex = outlineView.selectedRow
        if selectedIndex != -1, let item = outlineView.item(atRow: selectedIndex) as? TreeNode {
            // 这里调用你的函数，例如:
            // Call your function here, for example:
            itemSelected(item)
        }
    }
    
    func itemSelected(_ item: TreeNode) {
        guard let viewController = getViewController(outlineView) else { return }
        if ifActWhenSelected {
            // log("Selected item: \(item.name)")
            // fileDB.lock()
            // let lastFolderPath = fileDB.curFolder
            // fileDB.curFolder = item.fullPath
            // log(fileDB.curFolder)
            // fileDB.unlock()
            // viewController.publicVar.folderStepStack.insert(lastFolderPath, at: 0)
            viewController.switchDirByDirection(direction: .zero, dest: item.fullPath, doCollapse: false, expandLast: false, skip: false, stackDeep: 0)
        }
        
    }
    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        return CustomTableRowView()
    }
    
    func outlineViewItemDidExpand(_ notification: Notification) {
        adjustColumnWidth()
        saveExpandedItems()
        
        // 重新选中之前选中的项
        // Re-select previously selected item
        fileDB.lock()
        let curFolder = fileDB.curFolder
        fileDB.unlock()
        if let item = notification.userInfo?["NSObject"] as? TreeNode,
           let children = item.children {
            for child in children {
                if child.fullPath == curFolder {
                    if let row = outlineView?.row(forItem: child),
                       row != -1 {
                        ifActWhenSelected=false
                        outlineView?.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                        ifActWhenSelected=true
                        break
                    }
                }
            }
        }
        
    }
    
    func outlineViewItemDidCollapse(_ notification: Notification) {
        adjustColumnWidth()
        saveExpandedItems()
    }

    func saveExpandedItems() {
        guard !globalVar.dirTreeAutoExpand, !isRestoring, let outlineView else { return }

        let paths = (0..<outlineView.numberOfRows).compactMap { row -> String? in
            guard let item = outlineView.item(atRow: row) as? TreeNode,
                  outlineView.isItemExpanded(item) else { return nil }
            return item.fullPath
        }
        UserDefaults.standard.set(paths, forKey: expandedItemsKey)
    }

    func restoreExpandedItems() {
        guard !globalVar.dirTreeAutoExpand, let outlineView,
              let paths = UserDefaults.standard.stringArray(forKey: expandedItemsKey) else { return }

        isRestoring = true
        defer { isRestoring = false }

        // 展开后会插入子节点，每次都要重新读取行数。
        // Expanding a node inserts child rows, so recheck the row count each time.
        var remaining = Set(paths)
        var row = 0
        while !remaining.isEmpty, row < outlineView.numberOfRows {
            if let item = outlineView.item(atRow: row) as? TreeNode,
               remaining.remove(item.fullPath) != nil {
                outlineView.expandItem(item)
            }
            row += 1
        }
    }
    
    func adjustColumnWidth() {
        // 防抖：短时间内多次调用时，只执行最后一次
        // Debounce: when called frequently in a short time, only execute the last one
        adjustColumnWidthWorkItem?.cancel()
        
        let workItem = DispatchWorkItem { [weak self] in
            guard let self = self, let outlineView = self.outlineView else { return }
            
            // 指定你需要调整的列的索引
            // Specify the index of the column you need to adjust
            let columnIndex = 0
            let column = outlineView.tableColumns[columnIndex]
            var maxWidth: CGFloat = 10
            
            // 遍历所有可见行
            // Iterate through all visible rows
            for i in 0..<outlineView.numberOfRows {
                // 获取每行对应列的单元格内容
                // Get cell content for each row's corresponding column
                if let item = outlineView.item(atRow: i) as? TreeNode {
                    // 计算这个单元格内容的宽度
                    // Calculate width of this cell content
                    let content = item.localizedName ?? item.name
                    let attributes = [NSAttributedString.Key.font: NSFont.systemFont(ofSize: 13)]
                    let size = (content as NSString).size(withAttributes: attributes)
                    
                    // 获取当前行的层级，并计算缩进
                    // Get current row's level and calculate indentation
                    let level = outlineView.level(forRow: i)
                    let indentation = outlineView.indentationPerLevel * CGFloat(level)
                    
                    // 更新最大宽度
                    // Update maximum width
                    // 再留一点边距
                    // Leave a bit more margin
                    maxWidth = max(maxWidth, size.width + indentation + 35)
                }
            }
            
            column.width = maxWidth
        }
        
        adjustColumnWidthWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: workItem)
    }
    
    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        if let node = item as? TreeNode, node.fullPath.hasPrefix("file:///VirtualFinderTagsFolder") {
            return []
        }
        return .move
    }
    
    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        guard let outlineItem = item as? TreeNode else { return false }
        guard let viewController = getViewController(outlineView) else { return false }

        if let targetUrl = URL(string: outlineItem.fullPath) {
            let pasteboard = info.draggingPasteboard
            if let data = pasteboard.data(forType: .fileURL),
               let pasteboardUrl = URL(dataRepresentation: data, relativeTo: nil),
               pasteboardUrl == targetUrl {
                // URLs are identical, do not perform the move
                return false
            }
            
            if viewController.handleFilePromiseDrop(targetURL: targetUrl, pasteboard: pasteboard) {
                return true
            }
            
            // 从outlineView自身拖拽时，显示确认对话框防止误操作
            if info.draggingSource is NSOutlineView,
               let data = pasteboard.data(forType: .fileURL),
               let sourceUrl = URL(dataRepresentation: data, relativeTo: nil) {
                let sourceName = sourceUrl.lastPathComponent
                let confirmed = showConfirmation(
                    title: NSLocalizedString("Move Items", comment: "移动项目"),
                    message: String(format: NSLocalizedString("Are you sure you want to move xxx to xxx?", comment: "确定要移动 xxx 到 xxx?"), sourceName, targetUrl.lastPathComponent)
                )
                if !confirmed {
                    return false
                }
            }
            
            viewController.handleMove(targetURL: targetUrl, pasteboard: pasteboard)
            return true
        }
        
        return false
    }
    
    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard let outlineItem = item as? TreeNode else { return nil }
        if outlineItem.fullPath.hasPrefix("file:///VirtualFinderTagsFolder") { return nil }
        
        let pasteboardItem = NSPasteboardItem()

        if let url=URL(string: outlineItem.fullPath) {
            pasteboardItem.setString(url.absoluteString, forType: .fileURL)
        }
        
        return pasteboardItem
    }
    
}

class CustomTableCellView: NSTableCellView {
    
    private var didSetupConstraints = false

    override func awakeFromNib() {
        super.awakeFromNib()

        guard !didSetupConstraints, let imageView = imageView, let textField = textField else { return }
        didSetupConstraints = true

        // 仅在RTL布局时使用Auto Layout约束替换storyboard的固定frame，以支持阿拉伯语等RTL语言的布局镜像
        // Only apply Auto Layout constraints under RTL to mirror the layout for Arabic etc.
        guard userInterfaceLayoutDirection == .rightToLeft else { return }

        imageView.translatesAutoresizingMaskIntoConstraints = false
        textField.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            imageView.widthAnchor.constraint(equalToConstant: 16),
            imageView.heightAnchor.constraint(equalToConstant: 16),

            textField.leadingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 3),
            textField.trailingAnchor.constraint(equalTo: trailingAnchor),
            textField.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    
//    override var backgroundStyle: NSView.BackgroundStyle {
//        didSet {
//            imageView?.contentTintColor = backgroundStyle == .emphasized ? NSColor.black : NSColor.green
//            // 检查是否处于选中状态
//            switch backgroundStyle {
//            case .emphasized: // 选中状态
//                textField?.textColor = NSColor.green
//                // 如果需要，还可以在这里修改imageView的contentTintColor
//            default: // 非选中状态
//                textField?.textColor = NSColor.red
//                // 根据需要恢复imageView的contentTintColor
//            }
//        }
//    }
}

class CustomTableRowView: NSTableRowView {

    override func drawSelection(in dirtyRect: NSRect) {
        if self.selectionHighlightStyle != .none {
            // 边距
            // Margin
            let selectionRect = NSInsetRect(self.bounds, 8, 1.5)
            // 圆角半径
            // Corner radius
            let selectionPath = NSBezierPath(roundedRect: selectionRect, xRadius: 4, yRadius: 4)
            
            // 自定义选中状态下的背景色
            // Customize background color in selected state
            let theme=NSApp.effectiveAppearance.name
            
            // 检查是否是第一响应者
            // Check if is first responder
            if let window = self.window, window.isKeyWindow, let firstResponder = window.firstResponder as? NSView, (firstResponder === self || self.isDescendant(of: firstResponder)) {
                if theme == .darkAqua {
                    // 暗模式下的颜色
                    // Color in dark mode
                    NSColor.controlAccentColor.setFill()
                } else {
                    // 光模式下的颜色
                    // Color in light mode
                    NSColor.controlAccentColor.setFill()
                }
            }else{
                NSColor.systemGray.setFill()
            }
            
            selectionPath.fill()
        }
    }

    // 为了更好的视觉效果，可能还需要重写背景色绘制方法
    // For better visual effect, may need to override background color drawing method
    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)

        // 自定义非选中状态下的背景色
        // Customize background color in unselected state
        let theme=NSApp.effectiveAppearance.name
        
        if theme == .darkAqua {
            // 暗模式下的颜色
            // Color in dark mode
            // hexToNSColor(hex: "#333333").setFill()
            NSColor(named: NSColor.Name("OutlineViewBgColor"))?.setFill()
        }else {
            // 光模式下的颜色
            // Color in light mode
            // hexToNSColor(hex: "#F4F5F5").setFill()
            NSColor(named: NSColor.Name("OutlineViewBgColor"))?.setFill()
        }

        __NSRectFillUsingOperation(dirtyRect, .sourceOver)
        
        // 边距
        // Margin
        let selectionRect = NSInsetRect(self.bounds, 9, 2.5)
        // 圆角半径
        // Corner radius
        let selectionPath = NSBezierPath(roundedRect: selectionRect, xRadius: 4, yRadius: 4)
        // 获取当前 row 的 index
        // Get current row's index
        if let tableView = self.superview as? NSTableView {
            let rowIndex = tableView.row(for: self)
            if rowIndex == getViewController(self)?.outlineView.curRightClickedIndex {
                // 设置边框颜色
                // Set border color
                NSColor.controlAccentColor.setStroke()
                // 设置边框宽度
                // Set border width
                selectionPath.lineWidth = 2.0
                // 绘制边框
                // Draw border
                selectionPath.stroke()
            }
        }
    }
}
