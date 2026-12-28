//
//  SplitPane.swift
//  FlowVision
//

import Foundation
import Cocoa

// MARK: - 窗口/窗口控制器的窗格访问器
// MARK: - Pane accessors on windows and window controllers

extension NSWindow {

    var paneContainer: PaneContainerViewController? {
        return contentViewController as? PaneContainerViewController
    }

    // 当前活动窗格的ViewController（未分屏时即为唯一的ViewController）
    // The active pane's ViewController (the only one when not split)
    var flowViewController: ViewController? {
        if let container = paneContainer {
            return container.activePane
        }
        return contentViewController as? ViewController
    }

    // 该窗口中的全部窗格
    // Every pane in this window
    var flowViewControllers: [ViewController] {
        if let container = paneContainer {
            return container.panes
        }
        if let viewController = contentViewController as? ViewController {
            return [viewController]
        }
        return []
    }
}

extension NSWindowController {

    var paneContainer: PaneContainerViewController? {
        return contentViewController as? PaneContainerViewController
    }

    var mainViewController: ViewController? {
        if let container = paneContainer {
            return container.activePane
        }
        return contentViewController as? ViewController
    }

    var paneViewControllers: [ViewController] {
        if let container = paneContainer {
            return container.panes
        }
        if let viewController = contentViewController as? ViewController {
            return [viewController]
        }
        return []
    }
}

// 所有窗口中的所有窗格，用于全局设置变更时统一刷新
// Every pane across every window, used when a global setting changes
func getAllViewControllers() -> [ViewController] {
    var result = [ViewController]()
    for window in NSApplication.shared.windows {
        result += window.flowViewControllers
    }
    return result
}

// MARK: - ViewController的窗格相关能力
// MARK: - Pane related helpers on ViewController

extension ViewController {

    var paneContainer: PaneContainerViewController? {
        return parent as? PaneContainerViewController
    }

    // 所在窗口是否处于分屏状态
    // Whether the containing window is currently split
    var isInSplitLayout: Bool {
        return paneContainer?.isSplit ?? false
    }

    // 是否是当前活动窗格（未分屏时恒为true）
    // Whether this is the active pane (always true when not split)
    var isActivePane: Bool {
        guard let container = paneContainer else { return true }
        return container.activePane === self
    }

    // 当前窗口第一响应者是否已落在本窗格的合法浏览控件上
    // Whether the window's first responder is already a valid browser control in this pane
    func hasValidBrowserFocus() -> Bool {
        guard let window = view.window else { return false }
        if publicVar.isInSearchState {
            if let editor = searchField?.currentEditor(), window.firstResponder === editor { return true }
            return window.firstResponder === searchField
        }
        if window.firstResponder === collectionView { return true }
        return !publicVar.isInLargeView && !publicVar.profile.isDirTreeHidden && window.firstResponder === outlineView
    }

    // 仅当本窗格是活动窗格时，把缺失或失效的焦点恢复到默认宿主控件
    // Restore missing or invalid focus to this pane's default host when active
    func restoreBrowserFocus() {
        guard isActivePane, let window = view.window, !hasValidBrowserFocus() else { return }
        window.makeFirstResponder(publicVar.isInSearchState ? (searchField ?? collectionView) : collectionView)
    }

    // 沿用已有焦点标记，按窗格顺序循环目录树和collectionView。
    // Use the existing focus flags to cycle through each pane's tree and collection.
    func moveBrowserFocus(backward: Bool) -> Bool {
        guard !publicVar.isInSearchState, let window = view.window,
              NSApp.modalWindow == nil, window.attachedSheet == nil else { return false }
        let currentView: NSView?
        if publicVar.isOutlineViewFirstResponder {
            currentView = outlineView
        } else if publicVar.isCollectionViewFirstResponder {
            currentView = collectionView
        } else {
            // 焦点意外丢失到窗口本身或非文本控件时，按Tab主动拉回活动窗格
            // Recover focus into the active pane if it drifted to the window or a non-text control
            if window.firstResponder is NSText { return false }
            restoreBrowserFocus()
            return true
        }
        var targets: [(pane: ViewController, view: NSView)] = []
        for pane in paneContainer?.panes ?? [self] {
            if let tree = pane.outlineView { targets.append((pane, tree)) }
            if let collection = pane.collectionView { targets.append((pane, collection)) }
        }
        guard let current = targets.firstIndex(where: { $0.view === currentView }) else { return false }
        let step = backward ? -1 : 1
        for distance in 1...targets.count {
            let target = targets[(current + step * distance + targets.count) % targets.count]
            let visibleArea = target.view.enclosingScrollView ?? target.view
            guard !target.pane.publicVar.isInSearchState, target.view.window === window,
                  !target.view.isHiddenOrHasHiddenAncestor, !visibleArea.visibleRect.isEmpty else { continue }
            if target.view === target.pane.outlineView &&
                (target.pane.publicVar.profile.isDirTreeHidden || target.pane.publicVar.isInLargeView) {
                continue
            }
            // 侧栏收起时可能只有祖先容器尺寸变为零；空目录本身仍可获得焦点。
            // A collapsed sidebar may only have a zero-sized ancestor; an empty tree remains focusable.
            var ancestor: NSView? = visibleArea
            while let candidate = ancestor, !candidate.bounds.isEmpty { ancestor = candidate.superview }
            guard ancestor == nil else { continue }
            if window.makeFirstResponder(target.view), window.firstResponder === target.view {
                paneContainer?.setActivePane(target.pane, moveFocus: false)
                return true
            }
        }
        return true
    }

    private func isClickTargetingOutlineView(_ event: NSEvent) -> Bool {
        guard !publicVar.isInLargeView, !publicVar.profile.isDirTreeHidden,
              let outlineView = outlineView, !outlineView.isHiddenOrHasHiddenAncestor,
              let contentView = view.window?.contentView else { return false }
        let hitPoint = contentView.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
        guard let hitView = contentView.hitTest(hitPoint),
              hitView === outlineView || hitView.isDescendant(of: outlineView),
              !(hitView is NSButton) else { return false }
        if event.type == .rightMouseDown { return true }
        let pointInOutline = outlineView.convert(event.locationInWindow, from: nil)
        return outlineView.row(at: pointInOutline) >= 0
    }

    // 鼠标事件是否发生在本窗格内
    // Whether a mouse event happened inside this pane
    func isEventInThisPane(_ event: NSEvent) -> Bool {
        guard event.window === view.window else { return false }
        if isPointOnPaneCloseButton(event.locationInWindow) { return false }
        guard isInSplitLayout else { return true }
        if isPointInAutoHiddenToolbar(event.locationInWindow) { return false }
        let point = view.convert(event.locationInWindow, from: nil)
        return view.bounds.contains(point)
    }

    func isPointOnPaneCloseButton(_ locationInWindow: NSPoint) -> Bool {
        return paneContainer?.isPointOnPaneCloseButton(locationInWindow) ?? false
    }

    // 按下时命中窗格，拖动和松开跟随该窗格；滚动等事件仍按当前位置处理
    // Capture the pane on mouse down; keep drags/releases there and hit-test other events normally
    func shouldHandleMouseEvent(_ event: NSEvent, activate: Bool = false) -> Bool {
        guard event.window === view.window else { return false }
        let shouldHandle: Bool
        switch event.type {
        case .leftMouseDown:
            ownsLeftMouseSequence = isEventInThisPane(event)
            shouldHandle = ownsLeftMouseSequence
        case .rightMouseDown:
            ownsRightMouseSequence = isEventInThisPane(event)
            shouldHandle = ownsRightMouseSequence
        case .leftMouseDragged:
            shouldHandle = ownsLeftMouseSequence
        case .rightMouseDragged:
            shouldHandle = ownsRightMouseSequence
        case .leftMouseUp:
            shouldHandle = ownsLeftMouseSequence
            ownsLeftMouseSequence = false
        case .rightMouseUp:
            shouldHandle = ownsRightMouseSequence
            ownsRightMouseSequence = false
        default:
            shouldHandle = isEventInThisPane(event)
        }
        guard shouldHandle else { return false }
        if activate && !isActivePane,
           NSApp.modalWindow == nil, view.window?.attachedSheet == nil {
            // 点击目录树有效行时交由其自身获取焦点；其余区域（大图、空白处、滚动条等）同步把焦点切到本窗格
            // Let clicks on outline rows focus the tree directly; move focus to this pane for everything else
            paneContainer?.setActivePane(self, moveFocus: !isClickTargetingOutlineView(event))
        }
        return true
    }

    // 某个窗口坐标是否落在本窗格的核心区域（缩略图/大图区域）内
    // Whether a window-space point falls inside this pane's core area (thumbnails / large image)
    func isPointInCoreArea(_ locationInWindow: NSPoint) -> Bool {
        let point = coreAreaView.convert(locationInWindow, from: nil)
        return coreAreaView.bounds.contains(point)
    }

    // 自动隐藏工具栏的热区位于整个窗口顶部，而不是每个窗格顶部
    // The auto-hidden toolbar hot zone is at the top of the window, not each pane
    func isPointInAutoHiddenToolbar(_ locationInWindow: NSPoint) -> Bool {
        guard globalVar.autoHideToolbar, let window = view.window, !window.styleMask.contains(.fullScreen) else { return false }
        // 与WindowController.mouseMoved中的工具栏显示阈值保持一致
        // Match the toolbar reveal threshold in WindowController.mouseMoved
        return locationInWindow.y > window.frame.height - WindowController.toolbarRevealHeight
    }

    // MARK: - 分屏命令
    // MARK: - Split commands

    // 在当前窗格旁新增一个窗格
    // Add a pane next to the current one
    func splitPane(direction: PaneSplitDirection, folder: String? = nil) {
        guard let container = paneContainer else { return }
        if container.panes.count >= PaneContainerViewController.maxPanes {
            coreAreaView.showInfo(NSLocalizedString("Maximum Number of Panes Reached", comment: "已达到窗格数量上限"), timeOut: 1.5, cannotBeCleard: true)
            return
        }
        container.setActivePane(self, moveFocus: false)
        container.addPane(direction: direction, folder: folder)
    }

    // 关闭当前窗格；如果只剩一个窗格，则关闭整个窗口（标签页）
    // Close the current pane; with only one pane left, close the whole window (tab)
    func closeCurrentPaneOrWindow() {
        guard let container = paneContainer, container.isSplit else {
            view.window?.performClose(nil)
            return
        }
        container.closePane(self)
    }

    // 把当前窗格移出为独立的标签页/窗口
    // Move the current pane out into its own tab / window
    func movePaneToNewTab() {
        guard let container = paneContainer, container.isSplit else { return }
        guard let appDelegate = NSApplication.shared.delegate as? AppDelegate else { return }
        guard container.detachPane(self) != nil else { return }
        _ = appDelegate.createWindowAdopting(pane: self)
    }

    // 把同组的其它标签页并入本窗口，作为并排的窗格
    // Merge the other tabs of this group into this window as side by side panes
    func mergeTabsIntoPanes(direction: PaneSplitDirection = .right) {
        guard let window = view.window, let container = paneContainer else { return }

        var sourceWindows: [NSWindow] = []
        if let group = window.tabGroup, group.windows.count > 1 {
            sourceWindows = group.windows.filter { $0 !== window }
        } else {
            sourceWindows = NSApplication.shared.windows.filter { $0 !== window && $0.paneContainer != nil && $0.isVisible }
        }
        guard !sourceWindows.isEmpty else {
            coreAreaView.showInfo(NSLocalizedString("No Other Tabs to Merge", comment: "没有可合并的标签页"), timeOut: 1.5, cannotBeCleard: true)
            return
        }

        container.setSplitDirection(direction)

        for sourceWindow in sourceWindows {
            guard container.panes.count < PaneContainerViewController.maxPanes else { break }
            guard let sourceContainer = sourceWindow.paneContainer else { continue }
            for pane in sourceContainer.panes {
                guard container.panes.count < PaneContainerViewController.maxPanes else { break }
                if sourceContainer.detachPane(pane) != nil {
                    container.adoptPane(pane, makeActive: false)
                }
            }
            if sourceContainer.panes.isEmpty {
                sourceWindow.close()
            }
        }

        container.equalizePanes()
        container.setActivePane(self)
    }

    // 均分所有窗格
    // Give every pane the same size
    func equalizePanes() {
        paneContainer?.equalizePanes()
    }
}
