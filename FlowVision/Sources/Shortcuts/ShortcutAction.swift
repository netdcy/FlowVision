//
//  ShortcutAction.swift
//  FlowVision
//
//  Canonical catalog of every rebindable keyboard action. Backs ShortcutStore.
//
//  Adding an action:
//  1. Add the case below in the appropriate MARK group.
//  2. Add its `buildDef` row; the compiler requires one per action.
//  3. Add its `dispatch` case in KeyShortcut.swift.
//  4. Optional: give its menu item `identifier="<rawValue>"` in Main.storyboard so
//     NSMenu.syncShortcutKeyEquivalents mirrors the chord into the menu.
//

import Cocoa

enum ShortcutAction: String, CaseIterable, Codable {
    // MARK: Browser nav
    case browserDirLeft, browserDirRight, browserDirUp, browserDirDown
    case browserDirDownRight, browserBack, browserForward
    case browserScrollTop, browserScrollBottom
    case browserPageUp, browserPageDown
    case browserDeselect, browserToggleSidebar

    // MARK: Viewer nav
    case viewerPrev, viewerNext
    case viewerLocateFirst, viewerLocateLast
    case viewerClose, viewerOpenFromSelection

    // MARK: Viewer ops
    case viewerZoomIn, viewerZoomOut, viewerZoom100, viewerZoomFit
    case viewerZoomReset
    case viewerRotateLeft, viewerRotateRight, viewerMirrorH
    case viewerOCR, viewerQRCode, viewerGetInfo, viewerShowExif, viewerEditMode

    // MARK: Video (non-overlapping with zoom keys)
    case videoPauseResume
    case videoSeekFwd, videoSeekBack
    case videoSeekFrameFwd, videoSeekFrameBack
    case videoSetA, videoSetB, videoABPlay
    case videoSequentialPlay, videoRememberPosition

    // MARK: Window
    case windowMaximize, windowSuitable, windowImageActual
    case windowImageCurrent, windowCenter, windowToggleFullscreen
    case windowToggleOnTop, windowRefresh
    case windowNew, windowNewTab, windowClose, windowCloseTab
    case windowReopenClosedTab
    case quitApp

    // MARK: File ops
    case fileRename, fileDelete, fileDeleteNoPrompt, fileNewFolder
    case fileCopyToDownload, fileMoveToDownload, fileGetInfo

    // MARK: Thumb size (in fileOps category)
    case thumbSizeUp, thumbSizeDown, thumbSizeReset

    // MARK: View mode
    case viewModeJustified, viewModeWaterfall, viewModeGrid, viewModeDetail

    // MARK: Visibility toggles
    case toggleHiddenFiles, toggleImageFiles, toggleRawFiles, toggleVideoFiles, toggleAllFiles
    case toggleShowFinderTagsAndRating, toggleRawUseEmbeddedThumb
    case toggleAutoPlayVideo

    // MARK: Viewer behavior toggles
    case lockRotation, lockZoom, lockMirror, activatePanScroll

    // MARK: Rating
    case rating0, rating1, rating2, rating3, rating4, rating5

    // MARK: Finder tags
    case tag1, tag2, tag3, tag4, tag5, tag6, tag7, tag8, tag9

    // MARK: Profiles
    case profileUse1, profileUse2, profileUse3, profileUse4, profileUse5
    case profileUse6, profileUse7, profileUse8, profileUse9
    case profileSave1, profileSave2, profileSave3, profileSave4, profileSave5
    case profileSave6, profileSave7, profileSave8, profileSave9

    // MARK: Search (these fire while search overlay is open)
    case searchToggleOverlay, searchToggleRecursive, searchToggleRecursiveFolder

    // MARK: Quick search
    case quickSearchActivate
}

// MARK: - Definition

/// Where an action can fire. The dispatcher is in exactly one context at a time.
struct ContextScope: OptionSet {
    let rawValue: Int
    static let browser = ContextScope(rawValue: 1 << 0)
    static let viewer  = ContextScope(rawValue: 1 << 1)
    /// The browser's search overlay holds focus.
    static let search  = ContextScope(rawValue: 1 << 2)
    static let both: ContextScope = [.browser, .viewer]
}

/// Top-level grouping in the Settings → Actions outline view.
enum ShortcutCategory: String, CaseIterable {
    case navigation
    case viewer
    case video
    case window
    case fileOps
    case viewMode
    case visibility
    case viewerBehavior
    case rating
    case finderTags
    case profiles
    case search
    case quickSearch

    var displayName: String {
        let fallback: String
        switch self {
        case .navigation:     fallback = "Navigation"
        case .viewer:         fallback = "Viewer"
        case .video:          fallback = "Video"
        case .window:         fallback = "Window"
        case .fileOps:        fallback = "File Operations"
        case .viewMode:       fallback = "View Mode"
        case .visibility:     fallback = "Visibility"
        case .viewerBehavior: fallback = "Viewer Behavior"
        case .rating:         fallback = "Rating"
        case .finderTags:     fallback = "Finder Tags"
        case .profiles:       fallback = "Profiles"
        case .search:         fallback = "Search"
        case .quickSearch:    fallback = "Quick Search"
        }
        return NSLocalizedString("shortcut.category.\(rawValue)",
                                 value: fallback,
                                 comment: "shortcut category display name")
    }
}

/// Static metadata for an action. Handlers live in KeyShortcut.swift (`dispatch(_:)`).
struct ShortcutDef {
    let category: ShortcutCategory
    let scope: ContextScope
    let englishName: String
    let defaultChords: [KeyChord]
}

/// Shorthand for table readability. Order: keyCode, character, modifiers.
private func k(_ code: UInt16, _ ch: String = "", _ mods: Modifiers = []) -> KeyChord {
    KeyChord(keyCode: code, character: ch, modifiers: mods)
}

/// Number-row key for digit `n` (ANSI key codes for 0...9).
private func digitKey(_ n: Int, _ mods: Modifiers) -> KeyChord {
    let codes: [UInt16] = [0x1D, 0x12, 0x13, 0x14, 0x15, 0x17, 0x16, 0x1A, 0x1C, 0x19]
    return k(codes[n], String(n), mods)
}

/// One table row: category, scope, English name, default chords.
private func row(_ category: ShortcutCategory, _ scope: ContextScope, _ name: String,
                 _ chords: KeyChord...) -> ShortcutDef {
    ShortcutDef(category: category, scope: scope, englishName: name, defaultChords: chords)
}

extension ShortcutAction {
    private var def: ShortcutDef { Self.table[self]! }

    var category: ShortcutCategory { def.category }
    var scope: ContextScope        { def.scope }
    var englishName: String        { def.englishName }
    var defaultChords: [KeyChord]  { def.defaultChords }

    /// The primary slot is locked in Settings: Cmd+Q is owned by macOS.
    var hasLockedPrimary: Bool { self == .quitApp }

    /// Number of a numbered action: rating 0-5, tag and profile 1-9. Read only on those
    /// families; it is the trailing digit of the raw value.
    var slot: Int? { rawValue.last?.wholeNumberValue }

    var displayName: String {
        NSLocalizedString("shortcut.action.\(rawValue)",
                          value: englishName,
                          comment: "shortcut display name")
    }

    private static let table = Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.buildDef()) })

    private func buildDef() -> ShortcutDef {
        switch self {
        // MARK: Browser nav
        case .browserDirLeft:       return row(.navigation, .browser, "Switch directory left", k(0x00, "a"))
        case .browserDirRight:      return row(.navigation, .browser, "Switch directory right", k(0x02, "d"))
        case .browserDirUp:         return row(.navigation, .browser, "Switch directory up", k(0x0D, "w"))
        case .browserDirDown:       return row(.navigation, .browser, "Switch directory down", k(0x01, "s"))
        case .browserDirDownRight:  return row(.navigation, .browser, "Switch directory down-right", k(0x0E, "e"))
        case .browserBack:          return row(.navigation, .browser, "Go back", k(0x21, "[", .command))
        case .browserForward:       return row(.navigation, .browser, "Go forward", k(0x1E, "]", .command))
        case .browserScrollTop:     return row(.navigation, .browser, "Scroll to top", k(0x73), k(0x7E, "", .command))  // Home, Cmd+↑
        case .browserScrollBottom:  return row(.navigation, .browser, "Scroll to bottom", k(0x77), k(0x7D, "", .command))  // End, Cmd+↓
        case .browserPageUp:        return row(.navigation, .browser, "Page up", k(0x74), k(0x7E, "", .option))  // PageUp, Opt+↑
        case .browserPageDown:      return row(.navigation, .browser, "Page down", k(0x79), k(0x7D, "", .option))  // PageDn, Opt+↓
        case .browserDeselect:      return row(.navigation, .browser, "Deselect", k(0x35))  // Esc
        case .browserToggleSidebar: return row(.navigation, .browser, "Toggle sidebar", k(0x03, "f"))

        // MARK: Viewer nav. ←/→ are bound to videoSeekBack/Fwd, which step images on non-video.
        case .viewerPrev:
            return row(.navigation, .viewer, "Previous image", k(0x00, "a"), k(0x7E), k(0x74), k(0x21, "[", .command))
        case .viewerNext:
            return row(.navigation, .viewer, "Next image", k(0x02, "d"), k(0x7D), k(0x79), k(0x1E, "]", .command))
        case .viewerLocateFirst:       return row(.navigation, .viewer, "Locate first", k(0x73), k(0x7E, "", .command))
        case .viewerLocateLast:        return row(.navigation, .viewer, "Locate last", k(0x77), k(0x7D, "", .command))
        case .viewerClose:             return row(.navigation, .viewer, "Close viewer", k(0x35))
        case .viewerOpenFromSelection: return row(.navigation, .browser, "Open selection in viewer", k(0x31))

        // MARK: Viewer ops. W and S share keys with browserDirUp/Down via disjoint scopes.
        case .viewerZoomIn:      return row(.viewer, .viewer, "Zoom in / Volume up", k(0x18, "="), k(0x0D, "w"))
        case .viewerZoomOut:     return row(.viewer, .viewer, "Zoom out / Volume down", k(0x1B, "-"), k(0x01, "s"))
        case .viewerZoom100:     return row(.viewer, .viewer, "Zoom 100%", k(0x06, "z"))
        case .viewerZoomFit:     return row(.viewer, .viewer, "Zoom fit", k(0x07, "x"))
        case .viewerZoomReset:   return row(.viewer, .viewer, "Reset zoom", k(0x1D, "0"))
        case .viewerRotateLeft:  return row(.viewer, .viewer, "Rotate left", k(0x0C, "q"))
        case .viewerRotateRight: return row(.viewer, .viewer, "Rotate right", k(0x0E, "e"))
        case .viewerMirrorH:     return row(.viewer, .viewer, "Mirror horizontal", k(0x03, "f"))
        case .viewerOCR:         return row(.viewer, .viewer, "OCR", k(0x1F, "o"))
        case .viewerQRCode:      return row(.viewer, .viewer, "QR code", k(0x23, "p"))
        case .viewerGetInfo:     return row(.viewer, .viewer, "Get info (viewer)", k(0x20, "u"))
        case .viewerShowExif:    return row(.viewer, .viewer, "Show EXIF", k(0x22, "i"))
        case .viewerEditMode:    return row(.viewer, .viewer, "Edit image", k(0x0E, "e", [.command, .shift]))

        // MARK: Video
        case .videoPauseResume:      return row(.video, .viewer, "Play / Pause", k(0x31))
        case .videoSeekFwd:          return row(.video, .viewer, "Seek forward", k(0x7C))
        case .videoSeekBack:         return row(.video, .viewer, "Seek backward", k(0x7B))
        case .videoSeekFrameFwd:     return row(.video, .viewer, "Seek forward 1 frame", k(0x7C, "", .command))
        case .videoSeekFrameBack:    return row(.video, .viewer, "Seek backward 1 frame", k(0x7B, "", .command))
        case .videoSetA:             return row(.video, .viewer, "Set A point", k(0x2B, ","))
        case .videoSetB:             return row(.video, .viewer, "Set B point", k(0x2F, "."))
        case .videoABPlay:           return row(.video, .viewer, "A-B play", k(0x28, "k"))
        case .videoSequentialPlay:   return row(.video, .viewer, "Sequential play", k(0x25, "l"))
        case .videoRememberPosition: return row(.video, .viewer, "Remember play position", k(0x26, "j"))

        // MARK: Window
        case .windowMaximize:     return row(.window, .both, "Maximize window", k(0x12, "1"))
        case .windowSuitable:     return row(.window, .both, "Suitable window size", k(0x13, "2"))
        case .windowImageActual:  return row(.window, .viewer, "Window to image (actual)", k(0x14, "3"))
        case .windowImageCurrent: return row(.window, .viewer, "Window to image (current)", k(0x15, "4"))
        case .windowCenter:       return row(.window, .both, "Center window", k(0x17, "5"))
        case .windowToggleFullscreen:  // Cmd+Ctrl+F, Opt+Return, Opt+keypad Enter
            return row(.window, .both, "Toggle full screen",
                       k(0x03, "f", [.command, .control]), k(0x24, "", .option), k(0x4C, "", .option))
        case .windowToggleOnTop:  return row(.window, .both, "Toggle always on top", k(0x11, "t"))
        case .windowRefresh:      return row(.window, .both, "Refresh", k(0x0F, "r", .command), k(0x60))  // Cmd+R, F5
        case .windowNew:          return row(.window, .both, "New window", k(0x2D, "n", .command))
        case .windowNewTab:       return row(.window, .both, "New tab", k(0x11, "t", .command))
        case .windowClose:        return row(.window, .both, "Close window", k(0x0D, "w", .command))
        case .windowCloseTab:     return row(.window, .both, "Close tab")
        case .windowReopenClosedTab:
            return row(.window, [.both, .search], "Reopen closed tab", k(0x11, "t", [.command, .shift]))
        case .quitApp:            return row(.window, .both, "Quit application", k(0x0C, "q", .command))

        // MARK: File ops
        case .fileRename:         return row(.fileOps, .both, "Rename", k(0x0F, "r"))
        case .fileDelete:         return row(.fileOps, .both, "Delete", k(0x33), k(0x75))  // Backspace, Forward-Delete
        case .fileDeleteNoPrompt: return row(.fileOps, .both, "Delete (no prompt)", k(0x33, "", .command), k(0x75, "", .command))
        case .fileNewFolder:      return row(.fileOps, .browser, "New folder", k(0x2D, "n", [.command, .shift]))
        case .fileCopyToDownload: return row(.fileOps, .both, "Copy to Downloads", k(0x2D, "n"))
        case .fileMoveToDownload: return row(.fileOps, .both, "Move to Downloads", k(0x2E, "m"))
        case .fileGetInfo:        return row(.fileOps, .browser, "Get info", k(0x22, "i"))
        case .thumbSizeUp:        return row(.fileOps, .browser, "Thumbnail size up", k(0x18, "="))
        case .thumbSizeDown:      return row(.fileOps, .browser, "Thumbnail size down", k(0x1B, "-"))
        case .thumbSizeReset:     return row(.fileOps, .browser, "Reset thumbnail size", k(0x1D, "0"))

        // MARK: View mode
        case .viewModeJustified: return row(.viewMode, .browser, "Justified view")
        case .viewModeWaterfall: return row(.viewMode, .browser, "Waterfall view")
        case .viewModeGrid:      return row(.viewMode, .browser, "Grid view")
        case .viewModeDetail:    return row(.viewMode, .browser, "Detail view")

        // MARK: Visibility toggles
        case .toggleHiddenFiles:   return row(.visibility, .browser, "Show hidden files", k(0x2F, ".", [.command, .shift]))
        case .toggleImageFiles:    return row(.visibility, .browser, "Show image files")
        case .toggleRawFiles:      return row(.visibility, .browser, "Show RAW files")
        case .toggleVideoFiles:    return row(.visibility, .browser, "Show video files")
        case .toggleAllFiles:      return row(.visibility, .browser, "Show all file types", k(0x2B, ",", [.command, .shift]))
        case .toggleShowFinderTagsAndRating: return row(.visibility, .browser, "Show Finder tags and rating")
        case .toggleRawUseEmbeddedThumb:     return row(.visibility, .browser, "Use embedded RAW thumbnail")
        case .toggleAutoPlayVideo: return row(.visibility, .browser, "Auto-play videos in grid", k(0x09, "v", [.command, .shift]))

        // MARK: Viewer behavior
        case .lockRotation:      return row(.viewerBehavior, .viewer, "Lock rotation")
        case .lockZoom:          return row(.viewerBehavior, .viewer, "Lock zoom")
        case .lockMirror:        return row(.viewerBehavior, .viewer, "Lock mirror")
        case .activatePanScroll: return row(.viewerBehavior, .viewer, "Activate pan scroll")

        // MARK: Numbered families, bound to the number row by default.
        case .rating0, .rating1, .rating2, .rating3, .rating4, .rating5:  // Ctrl+0..5
            return row(.rating, .both, slot == 0 ? "Rating: clear" : "Rating: \(slot!)", digitKey(slot!, .control))
        case .tag1, .tag2, .tag3, .tag4, .tag5, .tag6, .tag7, .tag8, .tag9:  // Cmd+1..9
            return row(.finderTags, .both, "Toggle Finder tag \(slot!)", digitKey(slot!, .command))
        case .profileUse1, .profileUse2, .profileUse3, .profileUse4, .profileUse5,
             .profileUse6, .profileUse7, .profileUse8, .profileUse9:  // Opt+1..9
            return row(.profiles, .browser, "Use profile \(slot!)", digitKey(slot!, .option))
        case .profileSave1, .profileSave2, .profileSave3, .profileSave4, .profileSave5,
             .profileSave6, .profileSave7, .profileSave8, .profileSave9:  // Cmd+Opt+1..9
            return row(.profiles, .browser, "Save profile \(slot!)", digitKey(slot!, [.command, .option]))

        // MARK: Search
        case .searchToggleOverlay:  // Cmd+F, F3
            return row(.search, [.browser, .search], "Toggle search", k(0x03, "f", .command), k(0x63))
        case .searchToggleRecursive:
            return row(.search, [.browser, .search], "Toggle recursive search", k(0x0F, "r", [.command, .shift]))
        case .searchToggleRecursiveFolder:
            return row(.search, [.browser, .search], "Toggle recursive folder search", k(0x03, "f", [.command, .shift]))
        case .quickSearchActivate: return row(.quickSearch, .browser, "Activate quick search", k(0x0C, "q"))
        }
    }
}
