//
//  LayoutManagement.swift
//  FlowVision
//

import Foundation
import Cocoa
import AVFoundation
import DiskArbitration
import os.signpost

extension ViewController {
    
    func changeWaterfallLayoutNumberOfColumns(){
        var singleWidth = Double(publicVar.profile.thumbSize) / 512 * 300
        
        let scrollbarWidth = publicVar.profile.ThumbnailScrollbarWidth
        var totalWidth=self.mainScrollView.bounds.width - scrollbarWidth - 2 * publicVar.profile.ThumbnailCellPadding
        if totalWidth < 25 {totalWidth = 25}
        if publicVar.isInLargeView && globalVar.portableMode {totalWidth = 1000}
        
        var columnNum = Int(ceil(totalWidth / singleWidth))
        if columnNum <= 0 {columnNum=1}
        publicVar.waterfallLayout.numberOfColumns = columnNum
    }
    
    func recalcLayout(_ targetFolder: String){
        recalcLayoutTimes+=1
        // log("recalcLayout:"+String(recalcLayoutTimes))
        
        // var WIDTH_THRESHOLD=6.0/2000
        var WIDTH_THRESHOLD=6.4/1920*512/Double(publicVar.profile.thumbSize)
        
        if publicVar.profile.layoutType == .grid {
            WIDTH_THRESHOLD=10.0/1920*512/Double(publicVar.profile.thumbSize)
        }
        
        let scrollbarWidth = publicVar.profile.ThumbnailScrollbarWidth
        var totalWidth = self.mainScrollView.bounds.width - scrollbarWidth - 2 * publicVar.profile.ThumbnailCellPadding
        if totalWidth < 25 {totalWidth = 25}
        if publicVar.isInLargeView && globalVar.portableMode {totalWidth = 1000}
        
        let actualThreshold=WIDTH_THRESHOLD*totalWidth
        var sum=0.0
        var rowFiles = [FileModel]()

        fileDB.lock()
        guard let directory = fileDB.db[SortKeyDir(targetFolder)] else {
            fileDB.unlock()
            return
        }
        let count = directory.files.count
        let layoutCalcPos = directory.layoutCalcPos
        let previousRow = directory.files.elementSafe(atOffset: layoutCalcPos - 1)?.1.lineNo ?? -1
        var lineCount = previousRow + 1
        if layoutCalcPos < count {
            let start = directory.files.index(ofOffset: layoutCalcPos)
            for (offset, element) in directory.files[start..<directory.files.endIndex].enumerated() {
                let file = element.1
                let i = layoutCalcPos + offset
                guard let originalSize = file.originalSize, file.canBeCalcued else { break }

                // if publicVar.profile.layoutType == .grid { originalSize=DEFAULT_SIZE }
                sum+=(originalSize.width/originalSize.height)
                rowFiles.append(file)
                if sum>=actualThreshold || i==count-1 {
                    sum=max(sum,actualThreshold)
                    var singleHeight = floor((totalWidth - 2 * (publicVar.profile.ThumbnailBorderThickness+publicVar.profile.ThumbnailCellPadding) * Double(rowFiles.count))/sum)
                    for rowFile in rowFiles {
                        let originalSizeSingle = rowFile.originalSize!
                        
                        // if publicVar.profile.layoutType == .grid { originalSizeSingle=DEFAULT_SIZE }
                        
                        var singleWidth = floor(originalSizeSingle.width/originalSizeSingle.height*singleHeight)
                        
                        if publicVar.profile.layoutType == .waterfall {
                            let numberOfColumns=Double(publicVar.waterfallLayout.numberOfColumns)
                            singleWidth = floor(totalWidth/numberOfColumns-2*(publicVar.profile.ThumbnailBorderThickness+publicVar.profile.ThumbnailCellPadding))
                            singleHeight = round(originalSizeSingle.height/originalSizeSingle.width*singleWidth)
                        }
                        
                        if publicVar.profile.layoutType == .grid {
                            let numberOfColumns=Double(publicVar.waterfallLayout.numberOfColumns)
                            let sideLength = floor(totalWidth/CGFloat(numberOfColumns+1)-2*(publicVar.profile.ThumbnailBorderThickness+publicVar.profile.ThumbnailCellPadding))
                            let squareFrame = NSRect(x: 0, y: 0, width: sideLength, height: sideLength)
                            let newFrame = AVMakeRect(aspectRatio: originalSizeSingle, insideRect: squareFrame)
                            singleWidth = round(newFrame.width)
                            singleHeight = round(newFrame.height)
                        }
                        
                        let size=NSSize(width: singleWidth+2*publicVar.profile.ThumbnailBorderThickness, height: singleHeight+2*publicVar.profile.ThumbnailBorderThickness+publicVar.profile.ThumbnailFilenamePadding)
                        rowFile.thumbSize=size
                        rowFile.lineNo=lineCount
                    }
                    for rowFile in rowFiles.reversed() {
                        rowFile.isLayoutCalcued=true
                    }
                    rowFiles.removeAll(keepingCapacity: true)
                    sum=0.0
                    lineCount+=1
                    directory.layoutCalcPos=i+1
                }
            }
        }
        fileDB.unlock()
    }
    
    func switchToJustifiedView(doNotRefresh: Bool = false){
//        let defaults = UserDefaults.standard
//        defaults.setEnum(LayoutType.justified, forKey: "layoutType")
        publicVar.profile.layoutType = .justified
        publicVar.profile.saveToUserDefaults(withKey: "CustomStyle_v2_current")
        publicVar.updateToolbar()
        publicVar.isNeedChangeLayoutType = true
        if !doNotRefresh {
            refreshCollectionView(dryRun: true, needLoadThumbPriority: true)
        }
    }
    
    func switchToGridView(doNotRefresh: Bool = false){
//        let defaults = UserDefaults.standard
//        defaults.setEnum(LayoutType.grid, forKey: "layoutType")
        publicVar.profile.layoutType = .grid
        publicVar.profile.saveToUserDefaults(withKey: "CustomStyle_v2_current")
        publicVar.updateToolbar()
        publicVar.isNeedChangeLayoutType = true
        if !doNotRefresh {
            refreshCollectionView(dryRun: true, needLoadThumbPriority: true)
        }
    }
    
    func switchToWaterfallView(doNotRefresh: Bool = false){
//        let defaults = UserDefaults.standard
//        defaults.setEnum(LayoutType.waterfall, forKey: "layoutType")
        publicVar.profile.layoutType = .waterfall
        publicVar.profile.saveToUserDefaults(withKey: "CustomStyle_v2_current")
        publicVar.updateToolbar()
        publicVar.isNeedChangeLayoutType = true
        if !doNotRefresh {
            refreshCollectionView(dryRun: true, needLoadThumbPriority: true)
        }
    }
    
    func switchToDetailView(doNotRefresh: Bool = false){
        assertionFailure()
        return
    }
    
    func changeThumbSize(thumbSize: Int, doNotRefresh: Bool = false){
        publicVar.profile.thumbSize = thumbSize
        // UserDefaults.standard.set(thumbSize, forKey: "thumbSize")
        publicVar.profile.saveToUserDefaults(withKey: "CustomStyle_v2_current")
        changeWaterfallLayoutNumberOfColumns()
        if !doNotRefresh {
            refreshCollectionView(dryRun: true, needLoadThumbPriority: true)
        }
    }
    
    func refreshAll(_ reloadThumbType: [FileType] = [], dryRun: Bool = false, needStopAutoScroll: Bool = true, needLoadThumbPriority: Bool){
        refreshTreeView()
        refreshCollectionView(reloadThumbType, dryRun: dryRun, needStopAutoScroll: needStopAutoScroll, needLoadThumbPriority: needLoadThumbPriority)
    }
    
    func refreshCollectionView(_ reloadThumbType: [FileType] = [], dryRun: Bool = false, needStopAutoScroll: Bool = true, needLoadThumbPriority: Bool){
        fileDB.lock()
        let curFolder = fileDB.curFolder
        if let files = fileDB.db[SortKeyDir(curFolder)]?.files {
            for file in files {
                if reloadThumbType.contains(file.1.type) || reloadThumbType.contains(.all) {
                    file.1.originalSize=nil
                    file.1.thumbSize=nil
                    file.1.image=nil
                    file.1.folderImages=[]
                }
            }
        }
        fileDB.unlock()
        switchDirByDirection(direction: .zero, doCollapse: false, skip: dryRun, stackDeep: 0, dryRun: dryRun, needStopAutoScroll: needStopAutoScroll)
        
        if needLoadThumbPriority {
            DispatchQueue.main.async { [weak self] in
                self?.setLoadThumbPriority(ifNeedVisable: true)
            }
        }
    }
    
    func refreshTreeView(){
        var expandedItems: [TreeNode] = []
        
        func checkExpandedItems(item: TreeNode) {
            if outlineView.isItemExpanded(item) {
                expandedItems.append(item)
                if let children = item.children {
                    for child in children {
                        checkExpandedItems(item: child)
                    }
                }
            }
        }

        if let root = treeViewData.root {
            treeViewData.expand(node: root, isLookSub: true)
        }
        
        if let children = treeViewData.root?.children {
            for item in children {
                checkExpandedItems(item: item)
            }
        }

        // 对已展开的项进行操作
        // Operate on the expanded items
        for item in expandedItems {
            treeViewData.expand(node: item, isLookSub: true)
        }
        
        fileDB.lock()
        let curFolder = fileDB.curFolder
        fileDB.unlock()
        outlineView.reloadData()
        if globalVar.dirTreeAutoExpand {
            treeReLocate(path: curFolder, doCollapse: false, expandLast: false)
        }
        outlineViewManager.adjustColumnWidth()
    }
}

private let galleryDeletionLog = OSLog(subsystem: Bundle.main.bundleIdentifier ?? "FlowVision", category: "Deletion")

struct GalleryDeletionChanges {
    var removed = Set<URL>()
    var unavailable = Set<URL>()
    var unavailableIndexPaths = Set<String>()
    var recreated = [URL]()
    var refreshTree: Bool

    // Check each spelling off the main thread before presenting a removal.
    // Finder's Put Back or another writer may have already reused the name.
    init(_ reported: Set<URL>, physicalPaths: Set<String> = []) {
        var urls = reported
        if !physicalPaths.isEmpty {
            let additional = physicalPaths.subtracting(reported.map(\.path))
            urls.formUnion(additional.map { URL(fileURLWithPath: $0, isDirectory: false) })
        }
        for url in urls {
            var info = stat()
            if lstat(url.path, &info) == 0 {
                recreated.append(URL(fileURLWithPath: url.path, isDirectory: info.st_mode & S_IFMT == S_IFDIR))
            } else if errno == ENOENT || errno == ENOTDIR {
                removed.insert(url)
            } else {
                unavailable.insert(url)
                if physicalPaths.contains(url.path) { unavailableIndexPaths.insert(url.path) }
            }
        }
        // A former directory may now be a regular file.
        refreshTree = !recreated.isEmpty && (reported.contains(where: \.hasDirectoryPath) || recreated.contains(where: \.hasDirectoryPath))
    }
}

// FileModel.path is a file URL string (including percent escaping). Keep it in
// that representation, including for aliases and same-named recursive results.
struct DeletedGalleryPaths {
    let exact: Set<String>
    let parents: Set<String>
    let includesFolder: Bool

    init(_ urls: Set<URL>) {
        exact = Set(urls.map { Self.key($0.absoluteString) })
        parents = Set(urls.map { $0.deletingLastPathComponent().path })
        includesFolder = urls.contains(where: \.hasDirectoryPath)
    }

    static func key(_ path: String) -> String {
        path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    func contains(_ urlString: String, includingParents: Bool) -> Bool {
        let key = Self.key(urlString)
        if exact.contains(key) { return true }
        guard includingParents else { return false }
        var ancestor = key[...]
        while let separator = ancestor.lastIndex(of: "/") {
            ancestor = ancestor[..<separator]
            if exact.contains(String(ancestor)) { return true }
        }
        return false
    }
}

// A recursive scan can run a nested AppKit event loop. Collect its result locally,
// then discard entries removed by operations that finished while the panel was open.
final class GalleryDirectoryScan {
    var deletions = [DeletedGalleryPaths]()

    func reconciled(_ listing: [URL]) -> [URL] {
        guard !deletions.isEmpty else { return listing }
        return listing.compactMap { url in
            guard deletions.contains(where: { $0.contains(url.absoluteString, includingParents: $0.includesFolder) })
            else { return url }
            // The removed name can already belong to a new object. Use fresh
            // attributes rather than resource values cached by the enumerator.
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
            let isDirectory = attributes[.type] as? FileAttributeType == .typeDirectory
            return URL(fileURLWithPath: url.path, isDirectory: isDirectory)
        }
    }
}

private struct GalleryDeletionSelection {
    let replacement: FileModel?
    let selection: [FileModel]

    init(files: [(SortKeyFile, FileModel)], selected: [Int], focus: Int?, removed: IndexSet, includeVideos: Bool) {
        var nextFile: FileModel?
        if let focus, removed.contains(focus) {
            let browsingVideos = includeVideos && files[focus].1.type == .video
            func canSelect(_ index: Int) -> Bool {
                let type = files[index].1.type
                return !removed.contains(index) && (type == .image || (browsingVideos && type == .video))
            }
            if let neighbor = files.indices[focus...].first(where: canSelect)
                ?? files.indices[..<focus].reversed().first(where: canSelect) {
                nextFile = files[neighbor].1
            }
        }
        replacement = nextFile
        var survivors = selected.filter { !removed.contains($0) }.map { files[$0].1 }
        if let nextFile, !survivors.contains(where: { $0 === nextFile }) { survivors.append(nextFile) }
        selection = survivors
    }
}

struct GalleryAnchor {
    let folder: String
    let path: String
    let offsetY: CGFloat
    let selection: [String]
    let leadPath: String?
    var viewportRestored = false
    var appliedSelection: Set<IndexPath>?
}

extension ViewController {
    // Recursive and tag galleries cannot observe a name returned while the UI
    // queue was busy. Also resolve the previously displayed children of a
    // recreated directory so a vanished selection can advance to a real row.
    private func reconcileDeletionChanges(_ changes: GalleryDeletionChanges, completion: @escaping (GalleryDeletionChanges, Set<URL>) -> Void) {
        var reported = changes.unavailable
        var children = Set<URL>()
        let restored = DeletedGalleryPaths(Set(changes.recreated))
        let removedFolder = changes.removed.contains(where: \.hasDirectoryPath)
        for window in (NSApp.delegate as? AppDelegate)?.windowControllers ?? [] {
            guard let controller = window.contentViewController as? ViewController, controller.isViewLoaded,
                  !controller.willTerminate, let folder = controller.galleryDirectoryURL else { continue }
            if controller.fileDB.curFolder.hasPrefix("file:///VirtualFinderTagsFolder") {
                reported.formUnion(changes.removed)
            } else if controller.watchDispatchSource == nil || removedFolder {
                let listing = folder.absoluteString
                for url in changes.removed {
                    let name = DeletedGalleryPaths.key(url.absoluteString) + "/"
                    if listing.hasPrefix(name) || (controller.watchDispatchSource == nil && name.hasPrefix(listing)) {
                        reported.insert(url)
                    }
                }
            }
            guard changes.refreshTree else { continue }
            func includeChild(_ path: String) {
                guard !restored.exact.contains(DeletedGalleryPaths.key(path)), restored.contains(path, includingParents: true),
                      let url = URL(string: path) else { return }
                children.insert(url)
            }
            controller.fileDB.lock()
            if let files = controller.fileDB.db[SortKeyDir(controller.fileDB.curFolder)]?.files {
                for (_, file) in files { includeChild(file.path) }
            }
            controller.fileDB.unlock()
            if controller.publicVar.isInLargeView { includeChild(controller.largeImageView.file.path) }
        }
        let candidates = reported.union(children)
        guard !candidates.isEmpty else { return completion(changes, []) }
        let reportedPaths = Set(reported.map(\.path))
        DispatchQueue.global(qos: .userInitiated).async {
            let checked = GalleryDeletionChanges(candidates)
            if !changes.unavailableIndexPaths.isEmpty {
                let missing = changes.unavailableIndexPaths.intersection(checked.removed.map(\.path))
                if !missing.isEmpty { EnhancedIndex.handleFilesDeleted(missing) }
            }
            var current = changes
            current.removed.subtract(candidates)
            current.removed.formUnion(checked.removed)
            let returned = checked.recreated.filter { reportedPaths.contains($0.path) }
            if !returned.isEmpty {
                EnhancedIndex.updateFiles(returned)
                current.recreated += returned
                current.refreshTree = current.refreshTree || checked.refreshTree
            }
            let verified = current
            let additional = checked.removed.subtracting(changes.removed)
            DispatchQueue.main.async { completion(verified, additional) }
        }
    }

    func collectGalleryListing(_ scan: () -> [URL]) -> [URL] {
        let session = GalleryDirectoryScan()
        activeGalleryScans.append(session)
        defer { activeGalleryScans.removeLast() }
        let listing = scan()
        return session.reconciled(listing)
    }

    private var deletionModelVersion: Int {
        fileDB.lock()
        defer { fileDB.unlock() }
        return fileDB.ver
    }

    /// Called on the main thread on either side of the asynchronous system operation.
    func beginDeletionPresentation(urls: [URL]) -> (GalleryDeletionChanges, @escaping () -> Void) -> Void {
        let requested = DeletedGalleryPaths(Set(urls))
        let token = UUID()
        var controllers = (NSApp.delegate as? AppDelegate)?.windowControllers.compactMap {
            $0.contentViewController as? ViewController
        } ?? []
        if !controllers.contains(where: { $0 === self }) { controllers.append(self) }

        let versions = Dictionary(uniqueKeysWithValues: controllers.filter(\.isViewLoaded).map {
            (ObjectIdentifier($0), $0.deletionModelVersion)
        })
        let completions = controllers.filter { $0.isViewLoaded }.map { controller in
            var parents = requested.parents
            if let current = controller.galleryDirectoryURL, requested.contains(current.absoluteString, includingParents: true) {
                parents.insert(current.path)
            }
            controller.deletionWatchParents[token] = parents
            if let path = controller.galleryDirectoryURL?.path, parents.contains(path),
               controller.folderMonitorTimer?.isValid == true {
                controller.folderMonitorTimer?.invalidate()
                controller.deferredDeletionWatchPath = path
            }
            return { [weak controller] (successful: Set<URL>, deferred: [ObjectIdentifier: (folder: String, version: Int)]) in
                guard let controller, !controller.willTerminate else { return }
                controller.deletionWatchParents.removeValue(forKey: token)
                let deleted = DeletedGalleryPaths(successful)
                if !successful.isEmpty && deferred[ObjectIdentifier(controller)] == nil { controller.applyGalleryDeletion(deleted) }
                guard let path = controller.galleryDirectoryURL?.path else { return }
                if deleted.parents.contains(path) {
                    controller.recentDeletionTime = Date()
                    controller.recentDeletionWatchPath = path
                }
                if controller.deferredDeletionWatchPath == path,
                   !controller.deletionWatchParents.values.contains(where: { $0.contains(path) }) {
                    controller.deferredDeletionWatchPath = nil
                    controller.scheduleDeletionReconciliation(path: path)
                }
            }
        }
        return { changes, finished in
            let successful = changes.removed
            lazy var deleted = DeletedGalleryPaths(successful)
            var deferred = [ObjectIdentifier: (folder: String, version: Int)]()
            let windows = (NSApp.delegate as? AppDelegate)?.windowControllers.compactMap { $0.contentViewController as? ViewController } ?? []
            for controller in windows where controller.isViewLoaded && !controller.willTerminate && !successful.isEmpty {
                let id = ObjectIdentifier(controller)
                // A new listing may already contain a selected replacement. Keep
                // it in place until the post-presentation lookup resolves its name.
                if controller.watchDispatchSource == nil, versions[id] != controller.deletionModelVersion,
                   controller.publicVar.selectedUrls().contains(where: { deleted.contains($0.absoluteString, includingParents: true) }) {
                    deferred[id] = (controller.fileDB.curFolder, controller.deletionModelVersion)
                } else if versions[id] == nil {
                    controller.applyGalleryDeletion(deleted)
                }
            }
            completions.forEach { $0(successful, deferred) }
            self.reconcileDeletionChanges(changes) { verified, additional in
                guard !deferred.isEmpty || !additional.isEmpty || !verified.recreated.isEmpty else { return finished() }
                var presentedLate = Set<URL>()
                for window in (NSApp.delegate as? AppDelegate)?.windowControllers ?? [] {
                    guard let controller = window.contentViewController as? ViewController,
                          controller.isViewLoaded, !controller.willTerminate else { continue }
                    let held = deferred[ObjectIdentifier(controller)]
                    if let held, held.folder != controller.fileDB.curFolder { continue }
                    let missing = held == nil ? additional : verified.removed
                    guard !missing.isEmpty else { continue }
                    if let held, held.version != controller.deletionModelVersion {
                        // This window read yet another listing while its selection was held.
                        // A fresh scan keeps its newest selection if that entry actually exists.
                        controller.pendingGalleryAnchor = controller.currentGalleryAnchor()
                        controller.dirURLCache.removeAll()
                        controller.refreshCollectionView(needStopAutoScroll: false, needLoadThumbPriority: true)
                    } else {
                        controller.applyGalleryDeletion(DeletedGalleryPaths(missing))
                    }
                    if controller.watchDispatchSource == nil { presentedLate.formUnion(missing) }
                }
                Self.refreshReturnedEntries(verified)
                if !presentedLate.isEmpty {
                    // Some rows could only be removed after verification. Check after their
                    // actual presentation too. This last pass can only bring entries back.
                    let paths = presentedLate
                    DispatchQueue.global(qos: .utility).async {
                        let last = GalleryDeletionChanges(paths)
                        guard !last.recreated.isEmpty else { return }
                        EnhancedIndex.updateFiles(last.recreated)
                        DispatchQueue.main.async { Self.refreshReturnedEntries(last) }
                    }
                }
                finished()
            }
        }
    }

    private static func refreshReturnedEntries(_ changes: GalleryDeletionChanges) {
        guard !changes.recreated.isEmpty else { return }
        RunLoop.main.perform(inModes: [.default]) {
            for window in (NSApp.delegate as? AppDelegate)?.windowControllers ?? [] {
                guard let controller = window.contentViewController as? ViewController,
                      controller.isViewLoaded, !controller.willTerminate else { continue }
                controller.refreshRecreatedEntries(changes)
            }
        }
    }

    private func refreshRecreatedEntries(_ changes: GalleryDeletionChanges) {
        guard let folder = galleryDirectoryURL else { return }
        let urls = changes.recreated
        let paths = DeletedGalleryPaths(Set(urls))
        let isInsideRecursiveView = publicVar.isRecursiveMode && urls.contains {
            $0.absoluteString.hasPrefix(folder.absoluteString)
        }
        if changes.refreshTree { refreshTreeView() }
        guard paths.parents.contains(folder.path) || paths.contains(folder.absoluteString, includingParents: true)
                || isInsideRecursiveView || fileDB.curFolder.hasPrefix("file:///VirtualFinderTagsFolder") else { return }
        pendingGalleryAnchor = currentGalleryAnchor()
        dirURLCache.removeAll()
        refreshCollectionView(needStopAutoScroll: false, needLoadThumbPriority: true)
    }

    // The directory watcher reports a single coalesced event, even when another
    // app changed the directory at the same time. Compare names off the UI thread
    // before deciding an unrelated change requires a rescan.
    func scheduleDeletionReconciliation(path: String) {
        deletionWatchRevision += 1
        folderMonitorTimer?.invalidate()
        folderMonitorPath = path
        folderMonitorTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: false) { [weak self] _ in
            guard let self, galleryDirectoryURL?.path == path,
                  !publicVar.isRecursiveMode else { return }
            let revision = deletionWatchRevision
            let expected = dirURLCache
            fileDB.lock()
            let modelVersion = fileDB.ver
            let revisions = fileDB.db[SortKeyDir(fileDB.curFolder)]?.files.map { item in
                (item.1.path, item.1.fileSize, item.1.modDate, item.1.createDate)
            } ?? []
            fileDB.unlock()
            DispatchQueue.global(qos: .utility).async {
                let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .creationDateKey]
                let folder = URL(fileURLWithPath: path, isDirectory: true)
                guard let actual = try? FileManager.default.contentsOfDirectory(at: folder,
                        includingPropertiesForKeys: Array(keys)) else {
                    // A disconnected share cannot confirm that the directory is empty.
                    return
                }
                let matches = Set(actual.map(\.lastPathComponent)) == Set(expected.map(\.lastPathComponent))
                    && Self.galleryRevisionsMatch(revisions, urls: actual, keys: keys)
                DispatchQueue.main.async { [weak self] in
                    guard let self, deletionWatchRevision == revision,
                          galleryDirectoryURL?.path == path, !publicVar.isRecursiveMode, !matches else { return }
                    if deletionWatchParents.values.contains(where: { $0.contains(path) }) {
                        deferredDeletionWatchPath = path
                        return
                    }
                    fileDB.lock()
                    let modelChanged = fileDB.ver != modelVersion
                    fileDB.unlock()
                    if modelChanged {
                        // A same-folder reload may have obtained a newer listing while this read was running.
                        scheduleDeletionReconciliation(path: path)
                        return
                    }
                    pendingGalleryAnchor = currentGalleryAnchor()
                    // Reuse the listing already obtained by the background check.
                    dirURLCache = actual
                    let oldDirectories = Set(expected.filter(\.hasDirectoryPath).map(\.absoluteString))
                    let newDirectories = Set(actual.filter(\.hasDirectoryPath).map(\.absoluteString))
                    if oldDirectories != newDirectories { refreshTreeView() }
                    refreshCollectionView(needStopAutoScroll: false, needLoadThumbPriority: true)
                }
            }
        }
    }

    private nonisolated static func galleryRevisionsMatch(_ revisions: [(String, Int?, Date?, Date?)],
                                                          urls: [URL], keys: Set<URLResourceKey>) -> Bool {
        let urlsByPath = Dictionary(uniqueKeysWithValues: urls.map { ($0.absoluteString, $0) })
        for (path, size, modified, created) in revisions {
            guard let url = urlsByPath[path], let values = try? url.resourceValues(forKeys: keys) else { continue }
            if let size, size != values.fileSize { return false }
            if let modified, modified != values.contentModificationDate { return false }
            if let created, created != values.creationDate { return false }
        }
        return true
    }

    func currentGalleryAnchor() -> GalleryAnchor? {
        var pending = applicablePendingGalleryAnchor()
        // The upcoming reload clears AppKit's selection before rows are inserted.
        pending?.appliedSelection = nil
        fileDB.lock()
        guard let directory = fileDB.db[SortKeyDir(fileDB.curFolder)] else {
            fileDB.unlock()
            return nil
        }
        let files = directory.files
        fileDB.unlock()
        let visible = mainScrollView.contentView.bounds
        let selection = collectionView.selectionIndexPaths.sorted()
        let candidates = collectionView.indexPathsForVisibleItems().compactMap { index -> (IndexPath, NSRect)? in
            guard let frame = collectionView.layoutAttributesForItem(at: index)?.frame,
                  frame.intersects(visible) else { return nil }
            return (index, frame)
        }
        guard let (index, frame) = candidates.min(by: {
            abs($0.1.midY - visible.midY) < abs($1.1.midY - visible.midY)
        }), let anchorFile = files.elementSafe(atOffset: index.item)?.1 else {
            pending?.viewportRestored = false
            return pending
        }
        if let pending, !pending.viewportRestored { return pending }
        let leadPath = collectionViewManager.lastSelectedIndexPath.flatMap { files.elementSafe(atOffset: $0.item)?.1.path }
        return GalleryAnchor(folder: directory.path, path: anchorFile.path, offsetY: frame.midY - visible.minY,
                             selection: pending?.selection ?? selection.compactMap { files.elementSafe(atOffset: $0.item)?.1.path },
                             leadPath: pending?.leadPath ?? leadPath)
    }

    private func applicablePendingGalleryAnchor() -> GalleryAnchor? {
        guard let pending = pendingGalleryAnchor, pending.folder == fileDB.curFolder,
              pending.appliedSelection == nil || pending.appliedSelection == collectionView.selectionIndexPaths
        else { return nil }
        return pending
    }

    @discardableResult
    func restoreGalleryAnchor(_ anchor: inout GalleryAnchor) -> Bool {
        guard fileDB.curFolder == anchor.folder else { return false }
        // A user selection made between progressive insertions takes precedence.
        if let applied = anchor.appliedSelection, applied != collectionView.selectionIndexPaths { return true }
        let selectedPaths = Set(anchor.selection)
        var selected = Set<IndexPath>()
        var anchorIndex: IndexPath?
        var leadIndex: IndexPath?
        fileDB.lock()
        if let directory = fileDB.db[SortKeyDir(anchor.folder)] {
            for (_, file) in directory.files {
                if file.path == anchor.path { anchorIndex = IndexPath(item: file.id, section: 0) }
                if selectedPaths.contains(file.path) {
                    let index = IndexPath(item: file.id, section: 0)
                    selected.insert(index)
                    if file.path == anchor.leadPath { leadIndex = index }
                }
            }
        }
        fileDB.unlock()
        let count = collectionView.numberOfItems(inSection: 0)
        let presented = Set(selected.filter { $0.item < count })
        if collectionView.selectionIndexPaths != presented { collectionView.selectionIndexPaths = presented }
        collectionViewManager.lastSelectedIndexPath = leadIndex.flatMap { presented.contains($0) ? $0 : nil } ?? presented.min()
        anchor.appliedSelection = presented
        if !anchor.viewportRestored, let index = anchorIndex, index.item < count,
           let frame = collectionView.layoutAttributesForItem(at: index)?.frame {
            positionGallery(frame: frame, offsetY: anchor.offsetY)
            anchor.viewportRestored = true
        }
        return (anchor.viewportRestored || anchorIndex == nil) && selected == presented
    }

    private func positionGallery(frame: NSRect, offsetY: CGFloat) {
        let clip = mainScrollView.contentView
        var bounds = clip.bounds
        bounds.origin.y = frame.midY - offsetY
        clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
        mainScrollView.reflectScrolledClipView(clip)
    }

    private func updateTreeAfterDeletion(_ deleted: DeletedGalleryPaths) {
        guard deleted.includesFolder, let root = treeViewData.root else { return }
        let selected = outlineView.selectedRowIndexes.compactMap { outlineView.item(atRow: $0) as? TreeNode }
        guard root.removeLoadedFolders(matching: { deleted.contains($0, includingParents: false) }) else { return }
        let actOnSelection = outlineViewManager.ifActWhenSelected
        outlineViewManager.ifActWhenSelected = false
        outlineView.reloadData()
        let rows = selected.map { outlineView.row(forItem: $0) }.filter { $0 >= 0 }
        outlineView.selectRowIndexes(IndexSet(rows), byExtendingSelection: false)
        outlineViewManager.ifActWhenSelected = actOnSelection
        outlineViewManager.adjustColumnWidth()
    }

    fileprivate func applyGalleryDeletion(_ deleted: DeletedGalleryPaths) {
        for scan in activeGalleryScans { scan.deletions.append(deleted) }
        updateTreeAfterDeletion(deleted)
        let folder = fileDB.curFolder
        guard let folderURL = galleryDirectoryURL ?? URL(string: folder) else { return }
        let recursive = publicVar.isRecursiveMode || folder.hasPrefix("file:///VirtualFinderTagsFolder")
        let folderDeleted = deleted.contains(folderURL.absoluteString, includingParents: true)
        let shownDeleted = publicVar.isInLargeView && deleted.contains(largeImageView.file.path, includingParents: true)
        if shownDeleted { publicVar.openFromFinderPath = "" }
        guard recursive || folderDeleted || deleted.parents.contains(folderURL.path) else {
            if shownDeleted { closeDeletedLargeImage() }
            return
        }

        let operation = OSSignpostID(log: galleryDeletionLog)
        os_signpost(.begin, log: galleryDeletionLog, name: "Gallery deletion", signpostID: operation)
        defer { os_signpost(.end, log: galleryDeletionLog, name: "Gallery deletion", signpostID: operation) }
        let matches: (String) -> Bool = { folderDeleted || deleted.contains($0, includingParents: recursive) }
        dirURLCache.removeAll { matches($0.absoluteString) }
        let oldPresentedCount = collectionView.numberOfItems(inSection: 0)
        fileDB.lock()
        guard let directory = fileDB.db[SortKeyDir(folder)] else {
            fileDB.unlock()
            if shownDeleted { closeDeletedLargeImage() }
            return
        }
        let oldFiles = Array(directory.files)
        fileDB.unlock()
        let removed = IndexSet(oldFiles.indices.filter { matches(oldFiles[$0].1.path) })
        guard !removed.isEmpty else {
            // Finder can open a large image before the gallery has listed its row.
            if shownDeleted { closeDeletedLargeImage() }
            return
        }

        let pending = applicablePendingGalleryAnchor()
        var selected = collectionView.selectionIndexPaths.map(\.item).filter { oldFiles.indices.contains($0) }.sorted()
        var focus = collectionViewManager.lastSelectedIndexPath?.item
        if let pending {
            // A previous update may still be waiting for rows beyond the presented
            // prefix. Apply this deletion to the complete intended selection.
            let paths = Set(pending.selection)
            selected = oldFiles.indices.filter { paths.contains(oldFiles[$0].1.path) }
            focus = selected.first { oldFiles[$0].1.path == pending.leadPath }
        }
        if focus.map({ !selected.contains($0) }) ?? true { focus = selected.first }
        if publicVar.isInLargeView {
            if let shown = oldFiles.firstIndex(where: { $0.1.path == largeImageView.file.path }) {
                focus = shown
            } else if shownDeleted {
                closeDeletedLargeImage()
            }
        }

        let outcome = GalleryDeletionSelection(files: oldFiles, selected: selected, focus: focus, removed: removed,
                                              includeVideos: publicVar.isInLargeView && globalVar.useInternalPlayer)
        let replacement = outcome.replacement
        let bounds = mainScrollView.contentView.bounds
        let visible = collectionView.indexPathsForVisibleItems().compactMap { index -> (Int, NSRect)? in
            guard oldFiles.indices.contains(index.item), let frame = collectionView.layoutAttributesForItem(at: index)?.frame,
                  frame.intersects(bounds) else { return nil }
            return (index.item, frame)
        }.sorted {
            let lhs = abs($0.1.midY - bounds.midY), rhs = abs($1.1.midY - bounds.midY)
            return lhs == rhs ? $0.0 < $1.0 : lhs < rhs
        }
        let anchor = visible.first(where: { oldFiles[$0.0].1 === replacement })
            ?? visible.first(where: { !removed.contains($0.0) })
        var anchorFile = anchor.map { oldFiles[$0.0].1 } ?? replacement
        var anchorOffset = (anchor?.1.midY ?? visible.first?.1.midY ?? bounds.midY) - bounds.minY
        if let pending, (!pending.viewportRestored || anchorFile == nil),
           let index = oldFiles.firstIndex(where: { $0.1.path == pending.path }),
           let survivor = oldFiles.indices[index...].first(where: { !removed.contains($0) })
                         ?? oldFiles.indices[..<index].last(where: { !removed.contains($0) }) {
            anchorFile = oldFiles[survivor].1
            anchorOffset = pending.offsetY
        }
        let selectionAfter = outcome.selection

        os_signpost(.begin, log: galleryDeletionLog, name: "Gallery model", signpostID: operation)
        fileDB.lock()
        let needsGeometry = directory.removeGalleryItems(at: removed, from: oldFiles,
                                                        layout: publicVar.profile.layoutType,
                                                        showAll: publicVar.isShowAllTypeFile,
                                                        searchExtensions: publicVar.HandledSearchExtensions)
        fileDB.unlock()

        if needsGeometry { recalcLayout(folder) }
        fileDB.lock()
        let ready = min(directory.layoutCalcPos, directory.files.count)
        directory.lastLayoutCalcPosUsed = ready
        directory.keepScrollPos = ready == directory.files.count
        fileDB.unlock()

        os_signpost(.end, log: galleryDeletionLog, name: "Gallery model", signpostID: operation)
        if publicVar.isInLargeView, let focus, !removed.contains(focus) {
            currLargeImagePos = oldFiles[focus].1.id
        }
        let deletedItems = Set(removed.prefix(while: { $0 < oldPresentedCount }).map { IndexPath(item: $0, section: 0) })
        os_signpost(.begin, log: galleryDeletionLog, name: "Collection update", signpostID: operation)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            if oldPresentedCount - deletedItems.count == ready {
                if !deletedItems.isEmpty { collectionView.deleteItems(at: deletedItems) }
            } else {
                // Metadata loading can expose another row while the filesystem is busy.
                // Use the current in-memory prefix; another directory scan is unnecessary.
                collectionView.reloadData()
            }
            collectionView.collectionViewLayout?.invalidateLayout()
            collectionView.layoutSubtreeIfNeeded()
        }
        os_signpost(.end, log: galleryDeletionLog, name: "Collection update", signpostID: operation)
        os_signpost(.begin, log: galleryDeletionLog, name: "Restore gallery anchor", signpostID: operation)
        if publicVar.isInLargeView, let focus, removed.contains(focus) {
            if let replacement {
                showLargeImageAfterDeletion(replacement)
            } else {
                closeDeletedLargeImage()
            }
        }

        let selection = Set(selectionAfter.filter { $0.id >= 0 && $0.id < ready }.map { IndexPath(item: $0.id, section: 0) })
        collectionView.selectionIndexPaths = selection
        let lead = replacement ?? focus.map { oldFiles[$0].1 }
        let leadIndex = lead.flatMap { $0.id >= 0 ? IndexPath(item: $0.id, section: 0) : nil }
        collectionViewManager.lastSelectedIndexPath = leadIndex.flatMap { selection.contains($0) ? $0 : nil } ?? selection.sorted().first
        pendingGalleryAnchor = nil
        if let anchorFile {
            var viewportRestored = false
            if anchorFile.id >= 0, anchorFile.id < ready,
               let frame = collectionView.layoutAttributesForItem(at: IndexPath(item: anchorFile.id, section: 0))?.frame {
                positionGallery(frame: frame, offsetY: anchorOffset)
                viewportRestored = true
            }
            if !viewportRestored || selection.count < selectionAfter.count {
                pendingGalleryAnchor = GalleryAnchor(folder: folder, path: anchorFile.path, offsetY: anchorOffset,
                                                     selection: selectionAfter.map(\.path), leadPath: lead?.path,
                                                     viewportRestored: viewportRestored, appliedSelection: selection)
            }
        }
        if publicVar.isInLargeView { setWindowTitleOfLargeImage(file: largeImageView.file) }
        else { setWindowTitle() }
        if directory.files.isEmpty {
            coreAreaView.hideInfo()
            setProgress(1)
        }
        os_signpost(.end, log: galleryDeletionLog, name: "Restore gallery anchor", signpostID: operation)
        setLoadThumbPriority(ifNeedVisable: true)
    }
}
