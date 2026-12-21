//
//  KeyShortcut.swift
//  FlowVision
//
//  Dispatcher: receives NSEvent keyDowns, runs the hard-coded keys (quick search,
//  NavigationKey, text editing) first, then matches the rest against ShortcutStore
//  and runs the bound action.
//

import Foundation
import Cocoa

extension ViewController {

    func KeyShortcutManager(event: NSEvent) -> NSEvent? {
        // 分屏时，键盘事件只交给活动窗格，否则同一按键会被每个窗格各处理一次
        // When split, only the active pane takes keyboard events, otherwise every pane would handle the same key
        if !isActivePane {
            return event
        }

        // 严格按窗口隔离：非本窗口事件只对本窗口挂载的Sheet或当前Modal放行文本编辑键，绝不劫持其他窗口/标签页
        // Isolate by window: only forward text-editing keys for this window's sheet or the active modal, never hijack other windows/tabs
        guard let browserWindow = self.view.window else { return event }
        if event.window !== browserWindow {
            guard let eventWindow = event.window else { return event }
            let isOwnedSheet = (eventWindow.sheetParent === browserWindow)
            let primaryBrowserWindow: NSWindow? = (NSApp.mainWindow?.paneContainer != nil)
                ? NSApp.mainWindow
                : (NSApp.delegate as? AppDelegate)?.windowControllers.first?.window
            let isActiveModal = (eventWindow === NSApp.modalWindow && browserWindow === primaryBrowserWindow)
            if (isOwnedSheet || isActiveModal) && handleTextEditingShortcuts(event) {
                return nil
            }
            return event
        }

        logKeyEvent(event)

        // 模态弹窗或Sheet挂载期间，本窗口不响应浏览器快捷键
        // Do not handle browser shortcuts while a modal or sheet is active on this window
        if NSApp.modalWindow != nil || browserWindow.attachedSheet != nil {
            return event
        }

        // The search field owns typing: only dismiss, text editing and actions scoped
        // to `.search` run while the overlay is open.
        if publicVar.isInSearchState {
            if event.keyCode == KeyChord.escKeyCode {
                closeSearchOverlay()
                return nil
            }
            return (handleTextEditingShortcuts(event) || dispatchBoundKey(event)) ? nil : event
        }

        // Tab按语义识别，并在快捷键节流前处理。
        // Recognize Tab semantically and handle it before shortcut throttling.
        if event.navigationKey == .focusCycle
            && moveBrowserFocus(backward: event.modifierFlags.contains(.shift)) {
            return nil
        }
        if handleQuickSearch(event) { return nil }
        // OCR text selection keeps Home/End and Cmd+ACVXZ away from viewer bindings.
        if publicVar.isInLargeView && largeImageView.isInOcrState && handleTextEditingShortcuts(event) {
            return nil
        }
        return dispatchBoundKey(event) ? nil : event
    }

    // MARK: - Helpers

    /// Debounced: hard-coded contextual keys first, then the user's bindings.
    private func dispatchBoundKey(_ event: NSEvent) -> Bool {
        // Held-down keys are rate-limited.
        guard publicVar.timer.intervalSafe(name: "keyEvent", second: 0.1) else { return false }
        if !publicVar.isInSearchState && handleContextualKey(event) { return true }

        // Layout-aware tiers (exact, symbol, position); see ShortcutMatching. Only the
        // first tier with an eligible action runs, so a handler that declines (e.g. tag1
        // without a selection) passes the key on instead of firing another binding.
        let tiers = ShortcutStore.shared.candidateTiers(for: ShortcutMatching.Input(event: event))
        return ShortcutMatching.firstEligibleTier(tiers, where: isEligible).contains(where: dispatch)
    }

    private func isEligible(_ action: ShortcutAction) -> Bool {
        let context: ContextScope = publicVar.isInSearchState ? .search
            : publicVar.isInLargeView ? .viewer : .browser
        return action.scope.contains(context)
    }

    private var isInFullScreen: Bool {
        view.window?.styleMask.contains(.fullScreen) == true
    }

    private var isShowingVideo: Bool {
        largeImageView.file.type == .video
    }

    /// File ops, rating and tags act on the viewed image or the grid selection.
    private var isLargeViewOrCollectionFocused: Bool {
        publicVar.isInLargeView || publicVar.isCollectionViewFirstResponder
    }

    /// 把按键信息打印出来，用于调试不同键盘的键值差异
    /// Logs raw key info to debug keyCode differences across keyboards.
    private func logKeyEvent(_ event: NSEvent) {
        log("Key Event Debug - chord: \(KeyChord(event: event).displayString), keyCode: \(event.keyCode), characters: \(event.characters ?? ""), modifierFlags: \(event.modifierFlags.rawValue)", level: .debug)
    }

    /// Quick search typing in the file browser. Returns true if consumed.
    private func handleQuickSearch(_ event: NSEvent) -> Bool {
        guard !publicVar.isInLargeView else { return false }
        let characters = (event.charactersIgnoringModifiers ?? "").lowercased()
        let mods = event.shortcutModifiers

        if mods.isEmpty, characters.count == 1, let c = characters.first, c.isLetter || c.isNumber,
           quickSearchState || globalVar.useQuickSearch {
            quickSearch(characters)
            return true
        }
        if mods.isEmpty && event.specialKey == .delete {
            if quickSearchState { quickSearch("backspace"); return true }
            if globalVar.useQuickSearch { return true }
        }
        if event.keyCode == KeyChord.escKeyCode && quickSearchState {
            quickSearchText = ""
            quickSearchState = false
            coreAreaView.hideInfo(force: true)
            return true
        }
        return false
    }

    /// Keys whose meaning depends on focus or settings rather than a binding: F2/Return
    /// rename or open, Esc closing the window, sidebar and grid arrows. Returns true if consumed.
    private func handleContextualKey(_ event: NSEvent) -> Bool {
        let navigationKey = event.navigationKey
        let mods = event.shortcutModifiers

        if navigationKey == .renameOrOpen {
            let opens = event.specialKey != .f2 && globalVar.isEnterKeyToOpen
            let action: ShortcutAction = !opens ? .fileRename
                : publicVar.isInLargeView ? .viewerClose : .viewerOpenFromSelection
            if dispatch(action) { return true }
        }

        // "Close Window" in settings: Esc pre-empts the Esc-bound viewerClose / browserDeselect.
        if event.keyCode == KeyChord.escKeyCode && mods.isEmpty && !globalVar.isEscKeyToGoBack {
            view.window?.close()
            return true
        }

        let isArrow = navigationKey == .browserArrows
        let isSpace = event.charactersIgnoringModifiers == " "
        let isEnterToOpen = (event.specialKey == .carriageReturn || event.specialKey == .enter)
            && globalVar.isEnterKeyToOpen
        guard (isArrow || isSpace || isEnterToOpen) && mods.isSubset(of: .shift)
              && !publicVar.isInLargeView else {
            return false
        }

        // Sidebar: ↑ ↓ move the selection, ← → / Space / Return toggle expansion.
        if publicVar.isOutlineViewFirstResponder, let outlineView {
            let row = outlineView.selectedRow
            if event.specialKey == .upArrow || event.specialKey == .downArrow {
                let target = row + (event.specialKey == .upArrow ? -1 : 1)
                if row >= 0 && target >= 0 && target < outlineView.numberOfRows {
                    outlineView.selectRowIndexes(IndexSet(integer: target), byExtendingSelection: false)
                    outlineView.scrollRowToVisible(target)
                }
            } else if let item = outlineView.item(atRow: row), outlineView.isExpandable(item) {
                outlineView.isItemExpanded(item) ? outlineView.collapseItem(item) : outlineView.expandItem(item)
            }
            return true
        }

        // Grid: arrows only. Space / Return fall through to the rebindable `viewerOpenFromSelection`.
        guard publicVar.isCollectionViewFirstResponder && isArrow,
              let direction = event.specialKey,
              let collectionView,
              let scrollView = collectionView.enclosingScrollView else {
            return false
        }

        let selection = collectionView.selectionIndexPaths
        let target: IndexPath?
        if selection.isEmpty {
            // No selection: anchor on the first visible item.
            let visibleRect = collectionView.visibleRect
            target = collectionView.indexPathsForVisibleItems()
                .filter { (collectionView.layoutAttributesForItem(at: $0)?.frame ?? .zero).intersects(visibleRect) }
                .min { $0.item < $1.item }
        } else {
            let forward = direction == .rightArrow || direction == .downArrow
            // findClosestItem scrolls while searching; restore the offset so the view doesn't jitter.
            let savedOrigin = scrollView.contentView.bounds.origin
            target = findClosestItem(currentIndexPath: forward ? selection.max()! : selection.min()!,
                                     direction: direction)
            scrollView.contentView.setBoundsOrigin(savedOrigin)
            scrollView.reflectScrolledClipView(scrollView.contentView)
            if target != nil && !(isCommandKeyPressed() || isShiftKeyPressed()) {
                collectionView.deselectAll(nil)
            }
        }

        if let target,
           let toSelect = collectionView.delegate?.collectionView?(collectionView, shouldSelectItemsAt: [target]) {
            collectionView.scrollToItems(at: [target], scrollPosition: .nearestHorizontalEdge)
            collectionView.selectItems(at: toSelect, scrollPosition: [])
            collectionView.delegate?.collectionView?(collectionView,
                                                      didSelectItemsAt: selection.isEmpty ? [target] : toSelect)
            setLoadThumbPriority(ifNeedVisable: true)
        }
        return true
    }

    /// Home/End (Shift extends the selection) and Cmd+A/C/V/X/Z for the key window's
    /// text responder. Returns true if consumed.
    private func handleTextEditingShortcuts(_ event: NSEvent) -> Bool {
        let responder = NSApp.keyWindow?.firstResponder
        switch (event.specialKey, event.shortcutModifiers) {
        case (.home?, []):     responder?.moveToBeginningOfDocument(nil)
        case (.home?, .shift): responder?.moveToBeginningOfDocumentAndModifySelection(nil)
        case (.end?, []):      responder?.moveToEndOfDocument(nil)
        case (.end?, .shift):  responder?.moveToEndOfDocumentAndModifySelection(nil)
        case (_, .command):
            // Lowercased so Caps Lock doesn't break the chords.
            guard let key = event.charactersIgnoringModifiers?.lowercased(),
                  let selector = Self.textEditingSelectors[key] else { return false }
            NSApp.sendAction(selector, to: nil, from: nil)
        default:
            return false
        }
        return true
    }

    private static let textEditingSelectors: [String: Selector] = [
        "a": #selector(NSText.selectAll(_:)),
        "c": #selector(NSText.copy(_:)),
        "v": #selector(NSText.paste(_:)),
        "x": #selector(NSText.cut(_:)),
        "z": Selector(("undo:")),
    ]

    private enum BrowserScroll { case top, bottom, pageUp, pageDown }

    private func scrollBrowser(_ target: BrowserScroll) {
        guard let scrollView = collectionView.enclosingScrollView else { return }
        let origin = scrollView.contentView.bounds.origin
        let page = scrollView.contentSize.height
        let bottom = collectionView.bounds.height - page
        let newOrigin: NSPoint
        switch target {
        case .top:      newOrigin = .zero
        case .bottom:   newOrigin = NSPoint(x: 0, y: bottom)
        case .pageUp:   newOrigin = NSPoint(x: origin.x, y: max(origin.y - page, 0))
        case .pageDown: newOrigin = NSPoint(x: origin.x, y: min(origin.y + page, bottom))
        }
        scrollView.contentView.scroll(to: newOrigin)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        DispatchQueue.main.async { [weak self] in
            self?.setLoadThumbPriority(ifNeedVisable: true)
        }
    }

    // MARK: - Dispatch table

    /// Runs one action. Returns false when its context gate is closed (e.g. a video-only
    /// key on an image), so the key passes on. The switch stays exhaustive so every
    /// action needs a handler.
    func dispatch(_ action: ShortcutAction) -> Bool {
        let isRTL = view.userInterfaceLayoutDirection == .rightToLeft

        switch action {

        // MARK: Browser nav
        case .browserDirLeft:       switchDirByDirection(direction: isRTL ? .right : .left, stackDeep: 0)
        case .browserDirRight:      switchDirByDirection(direction: isRTL ? .left : .right, stackDeep: 0)
        case .browserDirUp:         switchDirByDirection(direction: .up, stackDeep: 0)
        case .browserDirDown:       switchDirByDirection(direction: .down, stackDeep: 0)
        case .browserDirDownRight:  switchDirByDirection(direction: .down_right, stackDeep: 0)
        case .browserBack:          handleHistoryBack()
        case .browserForward:       handleHistoryForward()
        case .browserScrollTop:     scrollBrowser(.top)
        case .browserScrollBottom:  scrollBrowser(.bottom)
        case .browserPageUp:        scrollBrowser(.pageUp)
        case .browserPageDown:      scrollBrowser(.pageDown)
        case .browserToggleSidebar: toggleSidebar()
        case .browserDeselect:
            if publicVar.isCollectionViewFirstResponder { collectionView.deselectAll(nil) }

        // MARK: Viewer nav
        case .viewerPrev:        isRTL ? nextLargeImage() : previousLargeImage()
        case .viewerNext:        isRTL ? previousLargeImage() : nextLargeImage()
        case .viewerLocateFirst: locateLargeImage(direction: -2)
        case .viewerLocateLast:  locateLargeImage(direction: 2)
        case .viewerClose:       closeLargeImage(0)
        case .viewerOpenFromSelection:
            guard let indexPath = collectionView.selectionIndexPaths.min(),
                  publicVar.isCollectionViewFirstResponder else { return false }
            openLargeImage(indexPath)

        // MARK: Viewer ops. Zoom keys adjust the volume on video.
        case .viewerZoomIn:      isShowingVideo ? largeImageView.increaseVolume() : largeImageView.zoom(direction: +1)
        case .viewerZoomOut:     isShowingVideo ? largeImageView.decreaseVolume() : largeImageView.zoom(direction: -1)
        case .viewerZoom100:     largeImageView.zoom100()
        case .viewerZoomFit:     largeImageView.zoomFit()
        case .viewerZoomReset:   changeLargeImage(firstShowThumb: false, resetSize: true, triggeredByLongPress: true)
        case .viewerRotateLeft:  largeImageView.actRotateL()
        case .viewerRotateRight: largeImageView.actRotateR()
        case .viewerMirrorH:     largeImageView.actMirrorH()
        case .viewerOCR:         largeImageView.actOCR()
        case .viewerQRCode:      largeImageView.actQRCode()
        case .viewerGetInfo:     handleGetInfo()
        case .viewerShowExif:    largeImageView.actShowExif()
        case .viewerEditMode:
            guard EDIT_FEATURE_ENABLED else { return false }
            largeImageView.enterEditMode { [weak self] editedImage in
                self?.largeImageView.imageView.image = editedImage
            }

        // MARK: Video. On an image, pause closes the viewer and seek steps through images.
        case .videoPauseResume: isShowingVideo ? largeImageView.pauseOrResumeVideo() : closeLargeImage(0)
        case .videoSeekFwd:
            guard isShowingVideo else { return dispatch(.viewerNext) }
            largeImageView.seekVideo(direction: isRTL ? -1 : 1)
        case .videoSeekBack:
            guard isShowingVideo else { return dispatch(.viewerPrev) }
            largeImageView.seekVideo(direction: isRTL ? 1 : -1)
        case .videoSeekFrameFwd where isShowingVideo:     largeImageView.seekVideoByFrame(direction: isRTL ? -1 : 1)
        case .videoSeekFrameBack where isShowingVideo:    largeImageView.seekVideoByFrame(direction: isRTL ? 1 : -1)
        case .videoSetA where isShowingVideo:             largeImageView.specifyABPlayPositionA()
        case .videoSetB where isShowingVideo:             largeImageView.specifyABPlayPositionB()
        case .videoABPlay where isShowingVideo:           largeImageView.actABPlay()
        case .videoSequentialPlay where isShowingVideo:   largeImageView.actSequentialPlay()
        case .videoRememberPosition where isShowingVideo: largeImageView.actRememberPlayPosition()
        case .videoSeekFrameFwd, .videoSeekFrameBack, .videoSetA, .videoSetB, .videoABPlay,
             .videoSequentialPlay, .videoRememberPosition:
            return false

        // MARK: Window. Resizing is skipped in full screen.
        case .windowMaximize where !isInFullScreen:     adjustWindowMaximize()
        case .windowSuitable where !isInFullScreen:     adjustWindowSuitable()
        case .windowImageActual where !isInFullScreen:  adjustWindowImageActual()
        case .windowImageCurrent where !isInFullScreen: adjustWindowImageCurrent()
        case .windowCenter where !isInFullScreen:       adjustWindowToCenter()
        case .windowMaximize, .windowSuitable, .windowImageActual, .windowImageCurrent, .windowCenter:
            return false
        case .windowToggleFullscreen:       view.window?.toggleFullScreen(nil)
        case .windowToggleOnTop:            toggleOnTop()
        case .windowRefresh:                handleUserRefresh()
        case .windowNew:                    _ = (NSApp.delegate as? AppDelegate)?.createNewWindow()
        case .windowNewTab:                 NSApp.sendAction(#selector(AppDelegate.fileNewTab(_:)), to: nil, from: nil)
        case .windowClose, .windowCloseTab: view.window?.performClose(nil)
        case .windowReopenClosedTab:        handleReopenClosedTabs()
        case .quitApp:                      NSApp.terminate(nil)

        // MARK: File ops. The viewed image or grid selection first, then the sidebar.
        case .fileRename:
            if isLargeViewOrCollectionFocused {
                _ = handleRename(urls: publicVar.selectedUrls())
            } else if publicVar.isOutlineViewFirstResponder {
                outlineView.actRename(isByKeyboard: true)
            } else {
                return false
            }
        case .fileDelete, .fileDeleteNoPrompt:
            let isShowPrompt = action == .fileDelete
            if isLargeViewOrCollectionFocused {
                _ = handleDelete(isShowPrompt: isShowPrompt)
            } else if publicVar.isOutlineViewFirstResponder {
                outlineView.actDelete(isByKeyboard: true, isShowPrompt: isShowPrompt)
            } else {
                return false
            }
        case .fileGetInfo:
            if publicVar.isOutlineViewFirstResponder {
                outlineView.actGetInfo(isByKeyboard: true)
            } else if publicVar.isCollectionViewFirstResponder {
                handleGetInfo()
            } else {
                return false
            }
        case .fileNewFolder: _ = handleNewFolder()
        case .fileCopyToDownload where isLargeViewOrCollectionFocused: handleCopyToDownload()
        case .fileMoveToDownload where isLargeViewOrCollectionFocused: handleMoveToDownload()
        case .fileCopyToDownload, .fileMoveToDownload: return false

        // MARK: Thumb size
        case .thumbSizeUp:    adjustThumbSizeByDirection(direction: +1)
        case .thumbSizeDown:  adjustThumbSizeByDirection(direction: -1)
        case .thumbSizeReset: adjustThumbSizeByDirection(direction: 0)

        // MARK: View mode
        case .viewModeJustified: switchToJustifiedView()
        case .viewModeWaterfall: switchToWaterfallView()
        case .viewModeGrid:      switchToGridView()
        case .viewModeDetail:    switchToDetailView()

        // MARK: Visibility toggles
        case .toggleHiddenFiles:             toggleIsShowHiddenFile()
        case .toggleImageFiles:              toggleIsShowImageFile()
        case .toggleRawFiles:                toggleIsShowRawFile()
        case .toggleVideoFiles:              toggleIsShowVideoFile()
        case .toggleAllFiles:                toggleIsShowAllTypeFile()
        case .toggleShowFinderTagsAndRating: toggleLargeImageViewShowTagsAndRating()
        case .toggleRawUseEmbeddedThumb:     toggleRawUseEmbeddedThumb()
        case .toggleAutoPlayVideo:           toggleAutoPlayVisibleVideo()

        // MARK: Viewer behavior
        case .lockRotation:      toggleLockRotation()
        case .lockZoom:          toggleLockZoom()
        case .lockMirror:        toggleLockMirror()
        case .activatePanScroll: togglePanWhenZoomed()

        // MARK: Rating and tags act on the viewed image or the grid selection.
        case .rating0, .rating1, .rating2, .rating3, .rating4, .rating5:
            guard isLargeViewOrCollectionFocused else { return false }
            handleRating(rating: action.slot!)
        case .tag1, .tag2, .tag3, .tag4, .tag5, .tag6, .tag7, .tag8, .tag9:
            guard isLargeViewOrCollectionFocused, action.slot! <= FinderTag.all.count else { return false }
            handleToggleFinderTag(FinderTag.all[action.slot! - 1].name)

        // MARK: Profiles
        case .profileUse1, .profileUse2, .profileUse3, .profileUse4, .profileUse5,
             .profileUse6, .profileUse7, .profileUse8, .profileUse9:
            useCustomProfile(String(action.slot!))
        case .profileSave1, .profileSave2, .profileSave3, .profileSave4, .profileSave5,
             .profileSave6, .profileSave7, .profileSave8, .profileSave9:
            setCustomProfileTo(String(action.slot!))

        // MARK: Search
        case .searchToggleOverlay:         toggleSearchOverlay()
        case .searchToggleRecursive:       toggleRecursiveMode()
        case .searchToggleRecursiveFolder: toggleRecursiveContainFolder()

        // MARK: Quick search
        case .quickSearchActivate:
            guard !quickSearchState, !globalVar.useQuickSearch else { return false }
            quickSearch("backspace")
        }
        return true
    }
}

private extension NSEvent {
    /// ⌘⌥⌃⇧ held for this key. Fn is ignored: macOS sets it on arrows, Home/End and F-keys.
    var shortcutModifiers: Modifiers { Modifiers(modifierFlags).subtracting(.function) }

    var navigationKey: NavigationKey? { NavigationKey(keyCode: keyCode, modifiers: Modifiers(modifierFlags)) }
}
