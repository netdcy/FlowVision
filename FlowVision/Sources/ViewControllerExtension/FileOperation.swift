//
//  FileOperation.swift
//  FlowVision
//

import Foundation
import Cocoa
import AVFoundation
import DiskArbitration

extension ViewController {
    
    @discardableResult
    func handleFilePromiseDrop(targetURL: URL, pasteboard: NSPasteboard) -> Bool {
        guard let receivers = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver],
              !receivers.isEmpty else {
            return false
        }
        
        let fileManager = FileManager.default
        let tempRoot = fileManager.temporaryDirectory.appendingPathComponent("FlowVisionPromisedFiles-\(UUID().uuidString)", isDirectory: true)
        do {
            try fileManager.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        } catch {
            log("Failed to create temp folder for promised files: \(error)", level: .error)
            return false
        }
        
        var pendingCount = receivers.count
        var receivedURLs: [URL] = []
        
        for receiver in receivers {
            receiver.receivePromisedFiles(atDestination: tempRoot, options: [:], operationQueue: .main) { [weak self] fileURL, error in
                if let error = error {
                    log("Failed to receive promised file: \(error)", level: .error)
                } else {
                    receivedURLs.append(fileURL)
                }
                
                pendingCount -= 1
                if pendingCount == 0 {
                    defer { try? fileManager.removeItem(at: tempRoot) }
                    
                    guard let self = self, !receivedURLs.isEmpty else {
                        return
                    }
                    
                    let tempPasteboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
                    tempPasteboard.clearContents()
                    tempPasteboard.writeObjects(receivedURLs as [NSURL])
                    self.handlePaste(targetURL: targetURL, pasteboard: tempPasteboard)
                    tempPasteboard.releaseGlobally()
                }
            }
        }
        
        return true
    }
    
    func getUniqueDestinationURL(for url: URL, isInPlace: Bool = false) -> URL {
        var newURL = url
        var counter = 1
        
        while FileManager.default.fileExists(atPath: newURL.path) {
            let baseName = url.deletingPathExtension().lastPathComponent
            let extensionName = url.pathExtension
            var duplicateName = ""
            var newName = "\(baseName)_\(duplicateName)\(counter > 0 ? "\(counter+1)" : "")"
            if isInPlace {
                duplicateName = NSLocalizedString("copy-lowercase", comment: "copy(首字母小写)")
                newName = "\(baseName)_\(duplicateName)\(counter > 1 ? "\(counter)" : "")"
            }
            
            
            newURL = url.deletingLastPathComponent().appendingPathComponent(newName).appendingPathExtension(extensionName)
            counter += 1
        }
        
        return newURL
    }
    
    func handleNewFolder(targetURL: URL? = nil) -> (Bool,URL?) {
        let alert = NSAlert()
        alert.messageText = NSLocalizedString("New Folder", comment: "新建文件夹")
        alert.informativeText = NSLocalizedString("input-new-folder-name", comment: "请输入文件夹名称：")
        alert.alertStyle = .informational
        // 设置系统通知图标
        // Set system notification icon
        alert.icon = NSImage(named: NSImage.infoName)
        
        // 添加一个文本输入框
        // Add a text input field
        let inputTextField = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        if let textFieldCell = inputTextField.cell as? NSTextFieldCell {
            textFieldCell.usesSingleLineMode = true
            textFieldCell.wraps = false
            textFieldCell.isScrollable = true
        }
        alert.accessoryView = inputTextField
        
        alert.addButton(withTitle: NSLocalizedString("OK", comment: "确定"))
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "取消"))
        
        DispatchQueue.main.async {
            alert.window.makeFirstResponder(inputTextField)
        }
        let response = alert.runModal()
        
        if response == .alertFirstButtonReturn {
            let folderName = inputTextField.stringValue
            
            if !folderName.isEmpty {
                fileDB.lock()
                let curFolder = fileDB.curFolder
                fileDB.unlock()
                
                var destinationURL = URL(string: curFolder)
                if targetURL != nil {destinationURL=targetURL}
                guard let destinationURL=destinationURL else {return (false,nil)}
                
                let newFolderURL = destinationURL.appendingPathComponent(folderName)
                
                // 检查是否存在同名文件
                // Check if file with same name exists
                if FileManager.default.fileExists(atPath: newFolderURL.path) {
                    showAlert(message: NSLocalizedString("renaming-conflict", comment: "该名称的文件已存在，请选择其他名称。"))
                }else{
                    // 执行新建操作
                    // Execute create operation
                    do {
                        // 文件更改计数
                        // File change count
                        publicVar.fileChangedCount += 1
                        
                        try FileManager.default.createDirectory(at: newFolderURL, withIntermediateDirectories: true, attributes: nil)
                        log("Successfully created folder: \(newFolderURL.path)")
                        publicVar.filesForLocateAfterChange = [newFolderURL.absoluteString]
                        publicVar.filesForLocateAfterChangeTime = .now()
                        return (true,newFolderURL)
                    } catch {
                        log("Failed to create folder: \(error)", level: .error)
                        // Create folder failed
                    }
                }
            }
        }
        return (false,nil)
    }

    func handleNewTextFile(targetURL: URL? = nil) -> (Bool,URL?) {
        let alert = NSAlert()
        alert.messageText = NSLocalizedString("New Text File", comment: "新建文本文件")
        alert.informativeText = NSLocalizedString("input-new-textfile-name", comment: "请输入文件名称：")
        alert.alertStyle = .informational
        // 设置系统通知图标
        // Set system notification icon
        alert.icon = NSImage(named: NSImage.infoName)
        
        // 添加一个文本输入框
        // Add a text input field
        let inputTextField = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        if let textFieldCell = inputTextField.cell as? NSTextFieldCell {
            textFieldCell.usesSingleLineMode = true
            textFieldCell.wraps = false
            textFieldCell.isScrollable = true
        }
        alert.accessoryView = inputTextField
        
        alert.addButton(withTitle: NSLocalizedString("OK", comment: "确定"))
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "取消"))
        
        DispatchQueue.main.async {
            alert.window.makeFirstResponder(inputTextField)
        }
        let response = alert.runModal()
        
        if response == .alertFirstButtonReturn {
            var fileName = inputTextField.stringValue
            
            if !fileName.isEmpty {
                // 如果用户没有输入扩展名，则加.txt后缀
                // If user didn't enter extension, add .txt suffix
                if !fileName.contains(".") {
                    fileName += ".txt"
                }
                
                fileDB.lock()
                let curFolder = fileDB.curFolder
                fileDB.unlock()
                
                var destinationURL = URL(string: curFolder)
                if targetURL != nil {destinationURL=targetURL}
                guard let destinationURL=destinationURL else {return (false,nil)}
                
                let newFileURL = destinationURL.appendingPathComponent(fileName)
                
                // 检查是否存在同名文件
                // Check if file with same name exists
                if FileManager.default.fileExists(atPath: newFileURL.path) {
                    showAlert(message: NSLocalizedString("renaming-conflict", comment: "该名称的文件已存在，请选择其他名称。"))
                }else{
                    // 执行新建操作
                    // Execute create operation
                    do {
                        // 创建空文本文件
                        // Create empty text file
                        try "".write(to: newFileURL, atomically: true, encoding: .utf8)
                        
                        // 文件更改计数
                        // File change count
                        publicVar.fileChangedCount += 1
                        
                        log("Successfully created text file: \(newFileURL.path)")
                        publicVar.filesForLocateAfterChange = [newFileURL.absoluteString]
                        publicVar.filesForLocateAfterChangeTime = .now()
                        return (true,newFileURL)
                    } catch {
                        log("Failed to create text file: \(error)", level: .error)
                    }
                }
            }
        }
        return (false,nil)
    }
    
    func handleNewFolderWithSelection() {
        var urls = publicVar.selectedUrls()
        if urls.isEmpty {return}
        
        let (ifSuccess,newFolderURL) = handleNewFolder()
        
        if ifSuccess {
            // 备份剪贴板内容
            // Backup pasteboard content
            let backupItems = backupPasteboard()
            
            handleCopy()
            handleMove(targetURL: newFolderURL)
            
            if let newFolderURL = newFolderURL {
                publicVar.filesForLocateAfterChange = [newFolderURL.absoluteString]
                publicVar.filesForLocateAfterChangeTime = .now()
            }
            
            // 还原剪贴板内容
            // Restore pasteboard content
            restorePasteboard(items: backupItems)
        }
        
    }
    
//    // 备份剪贴板内容的函数
//    func backupPasteboard() -> [NSPasteboard.PasteboardType: Any] {
//        let pasteboard = NSPasteboard.general
//        var backupItems = [NSPasteboard.PasteboardType: Any]()
//
//        for type in pasteboard.types ?? [] {
//            if let item = pasteboard.data(forType: type) {
//                backupItems[type] = item
//            }
//        }
//
//        return backupItems
//    }
//
//    // 还原剪贴板内容的函数
//    func restorePasteboard(items: [NSPasteboard.PasteboardType: Any]) {
//        let pasteboard = NSPasteboard.general
//        pasteboard.clearContents()
//
//        for (type, item) in items {
//            if let data = item as? Data {
//                pasteboard.setData(data, forType: type)
//            }
//        }
//    }
    
    // 备份剪贴板内容的函数
    // Function to backup pasteboard content
    func backupPasteboard() -> [[String: Data]] {
        let pasteboard = NSPasteboard.general
        var backupItems = [[String: Data]]()
        
        for item in pasteboard.pasteboardItems ?? [] {
            var backupItem = [String: Data]()
            for type in item.types {
                if let data = item.data(forType: type) {
                    backupItem[type.rawValue] = data
                }
            }
            backupItems.append(backupItem)
        }
        
        return backupItems
    }

    // 还原剪贴板内容的函数
    // Function to restore pasteboard content
    func restorePasteboard(items: [[String: Data]]) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        
        for itemData in items {
            let newItem = NSPasteboardItem()
            for (type, data) in itemData {
                newItem.setData(data, forType: NSPasteboard.PasteboardType(rawValue: type))
            }
            pasteboard.writeObjects([newItem])
        }
    }
    
    func handleCopy() {
        let pasteboard = NSPasteboard.general
        // 清除剪贴板现有内容
        // Clear existing pasteboard content
        pasteboard.clearContents()
        // 将文件URL添加到剪贴板
        // Add file URLs to pasteboard
        pasteboard.writeObjects(publicVar.selectedUrls() as [NSPasteboardWriting])
        // 复制操作重置剪切模式
        // Copy operation resets cut mode
        globalVar.isCutMode = false
        clearCutItemsDimEffect()
    }
    
    func handleCopyToDownload() {
        if publicVar.selectedUrls().isEmpty {return}
        
        // 备份剪贴板内容
        // Backup pasteboard content
        let backupItems = backupPasteboard()
        
        handleCopy()
        handlePaste(targetURL: FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first)
        
        // 还原剪贴板内容
        // Restore pasteboard content
        restorePasteboard(items: backupItems)
    }
    
    private func resolvePasteboardFileURL(from item: NSPasteboardItem) -> URL? {
        guard let rawStr = item.string(forType: .fileURL),
              let rawURL = URL(string: rawStr) else {
            return nil
        }
        return (rawURL as NSURL).filePathURL ?? rawURL
    }

    // 跟随软链接后比较两个路径是否指向同一底层文件系统对象（适用于目录比较，不适用于区分软链接本身）
    // Compare whether two URLs resolve to the same underlying filesystem item after following symlinks (for directories, not symlink identity itself)
    private func isSameFileSystemItem(_ url1: URL, _ url2: URL) -> Bool {
        let resolved1 = url1.resolvingSymlinksInPath().standardizedFileURL
        let resolved2 = url2.resolvingSymlinksInPath().standardizedFileURL
        if let id1 = try? resolved1.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier,
           let id2 = try? resolved2.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier {
            return id1.isEqual(id2)
        }
        return resolved1 == resolved2
    }

    private func isDestination(_ destinationURL: URL, sameAsOrInside sourceURL: URL) -> Bool {
        do {
            guard let type = try sourceURL.resourceValues(forKeys: [.fileResourceTypeKey]).fileResourceType else { return true }
            guard type == .directory else { return false }

            var relationship = FileManager.URLRelationship.other
            try FileManager.default.getRelationship(
                &relationship,
                ofDirectoryAt: sourceURL.resolvingSymlinksInPath(),
                toItemAt: destinationURL.resolvingSymlinksInPath()
            )
            return relationship == .same || relationship == .contains
        } catch CocoaError.fileReadNoSuchFile where !FileManager.default.fileExists(atPath: sourceURL.path) {
            return false // The copy/move loop skips missing sources.
        } catch {
            // 无法确认目录关系时阻止操作，避免误覆盖。
            // Block the operation if the directory relationship cannot be verified.
            return true
        }
    }

    private func removeReplacementTarget(_ target: URL, source: URL, state: FileOperationState) throws {
        if isSameFileSystemItem(source, target) || isDestination(source, sameAsOrInside: target) {
            showAlert(message: NSLocalizedString("cannot-replace-source", comment: "不能替换源项目或包含它的文件夹。") + "\n" + target.path)
            throw CocoaError(.fileWriteFileExists)
        }
        try state.removeItem(at: target)
    }

    func handlePaste(targetURL: URL? = nil, pasteboard: NSPasteboard = NSPasteboard.general) {
        // 如果是剪切模式，执行移动操作而非复制
        // If in cut mode, perform move operation instead of copy
        if globalVar.isCutMode {
            globalVar.isCutMode = false
            clearCutItemsDimEffect()
            handleMove(targetURL: targetURL, pasteboard: pasteboard)
            return
        }
        
        guard let items = pasteboard.pasteboardItems else { return }
        
        fileDB.lock()
        let curFolder = fileDB.curFolder
        fileDB.unlock()
        var destinationURL: URL? = nil
        if let targetURL = targetURL {
            destinationURL = targetURL
        } else {
            destinationURL = URL(string: curFolder)
        }
        guard let destinationURL = destinationURL else { return }
        
        // 检查待复制的文件/文件夹列表
        // Check list of files/folders to copy
        for item in items {
            guard let fileURL = resolvePasteboardFileURL(from: item) else { continue }
            
            // 检查是否包含目标目录自身或者它的父目录
            // Check if includes destination directory itself or its parent directory
            if isDestination(destinationURL, sameAsOrInside: fileURL) {
                showAlert(message: NSLocalizedString("cannot-copy-to-self", comment: "不能将文件/文件夹复制到自身或其子目录中。"))
                return
            }
        }

        // 检查来源是否有同名文件
        // Check if source has files with same name
        var ifAutoRenameWhenDifferentSource = false
        var fileNames = Set<String>()
        var hasDuplicates = false
        for item in items {
            guard let fileURL = resolvePasteboardFileURL(from: item) else { continue }
            let fileName = fileURL.lastPathComponent
            if fileNames.contains(fileName) {
                hasDuplicates = true
                break
            }
            fileNames.insert(fileName)
        }
        
        // 如果有同名文件,弹窗询问是否继续
        // If there are files with same name, show dialog asking whether to continue
        if hasDuplicates {
            let alert = NSAlert()
            alert.messageText = NSLocalizedString("has-same-name-files", comment: "存在同名项目")
            alert.informativeText = NSLocalizedString("has-same-name-files-info", comment: "所选项目中有名称相同的文件或文件夹。是否自动重命名？\n\n例如，来自不同文件夹的三个 abc.jpg，在目标文件夹中可能会被命名为 abc.jpg、abc_2.jpg 和 abc_3.jpg。如果这些名称已被占用，编号会继续顺延。\n\n请确认命名方式符合预期后再继续。")
            alert.alertStyle = .warning
            // 设置系统提示图标
            // Set system notification icon
            alert.icon = NSImage(named: NSImage.infoName)
            alert.addButton(withTitle: NSLocalizedString("Auto Rename", comment: "自动重命名"))
            alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "取消"))
            
            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                ifAutoRenameWhenDifferentSource = true
            } else {
                return
            }
        }

        // 记录操作到日志
        // Record operation to log
        var sourceFiles = items.compactMap { item -> String? in
            guard let fileURL = resolvePasteboardFileURL(from: item) else { return nil }
            return fileURL.lastPathComponent
        }
        
        let sourceFilesStr: String
        if sourceFiles.count > 3 {
            sourceFilesStr = sourceFiles[0...2].joined(separator: ", ") + "..."
        } else {
            sourceFilesStr = sourceFiles.joined(separator: ", ")
        }
        
        let operationLog = "[Paste] \(sourceFilesStr) -> \(destinationURL.lastPathComponent)"
        globalVar.operationLogs.append(operationLog)
        
        // 在文件操作期间抑制文件系统监控触发的刷新，操作完成后主动刷新
        // Suppress FS watcher refreshes during file operations, refresh explicitly after completion
        publicVar.isInFileOperation = true
        // 记录成功粘贴的目标路径，用于刷新后选中
        // Record successfully pasted destination paths for selection after refresh
        var successfulDestURLs: [String] = []
        let sharedMergeState = FileOperationState()
        defer {
            sharedMergeState.updateIndex()
            publicVar.isInFileOperation = false
            if !successfulDestURLs.isEmpty {
                FileOperationSound.transfer.play()
                publicVar.filesForLocateAfterChange = successfulDestURLs
                publicVar.filesForLocateAfterChangeTime = .now()
                var ifRefresh = true
                if publicVar.isRecursiveMode || curFolder.hasPrefix("file:///VirtualFinderTagsFolder") {
                    fileDB.lock()
                    ifRefresh = fileDB.db[SortKeyDir(fileDB.curFolder)]?.files.count ?? 0 <= RESET_VIEW_FILE_NUM_THRESHOLD
                    fileDB.unlock()
                }
                if !destinationURL.absoluteString.hasPrefix(curFolder)
                    && successfulDestURLs.allSatisfy({ urlStr in
                        if let url = URL(string: urlStr) {
                            var isDir: ObjCBool = false
                            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
                            return !isDir.boolValue
                        }
                        return false
                    }) {
                    ifRefresh = false
                }
                if ifRefresh {
                    scheduledRefresh()
                }
            }
        }
        
        var shouldReplaceAll = false
        var shouldMergeAll = false
        var shouldSkipAll = false
        var shouldAutoRenameAll = false
        
        for item in items {
            guard let fileURL = resolvePasteboardFileURL(from: item) else { continue }
            guard FileManager.default.fileExists(atPath: fileURL.path) else {
                log("Failed to paste \(fileURL): source does not exist", level: .error)
                continue
            }
            var destURL = destinationURL.appendingPathComponent(fileURL.lastPathComponent)

            if ifAutoRenameWhenDifferentSource {
                destURL = getUniqueDestinationURL(for: destURL, isInPlace: false)
            }
            
            // 如果是在同一目录复制粘贴，则修改名称
            // If copying/pasting in same directory, modify name
            let isInSameFolder = isSameFileSystemItem(fileURL.deletingLastPathComponent(), destinationURL)
            if isInSameFolder {
                destURL = getUniqueDestinationURL(for: destURL, isInPlace: true)
            }
            
            if FileManager.default.fileExists(atPath: destURL.path) {
                // 检测源和目标是否都是文件夹
                // Check if both source and destination are folders
                var srcIsDir: ObjCBool = false
                FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &srcIsDir)
                var dstIsDir: ObjCBool = false
                FileManager.default.fileExists(atPath: destURL.path, isDirectory: &dstIsDir)
                let bothAreFolders = srcIsDir.boolValue && dstIsDir.boolValue
                
                if shouldReplaceAll {
                    do {
                        try removeReplacementTarget(destURL, source: fileURL, state: sharedMergeState)
                        try sharedMergeState.copyItem(at: fileURL, to: destURL)
                        successfulDestURLs.append(destURL.absoluteString)
                        publicVar.fileChangedCount += 1
                    } catch {
                        log("Failed to paste \(fileURL): \(error)", level: .error)
                    }
                } else if shouldMergeAll && bothAreFolders {
                    if mergeFolderByCopy(from: fileURL, to: destURL, state: sharedMergeState) {
                        successfulDestURLs.append(destURL.absoluteString)
                        publicVar.fileChangedCount += 1
                    }
                    if sharedMergeState.cancelled {
                        return
                    }
                } else if shouldSkipAll {
                    continue
                } else if shouldAutoRenameAll {
                    destURL = getUniqueDestinationURL(for: destURL, isInPlace: false)
                    do {
                        try sharedMergeState.copyItem(at: fileURL, to: destURL)
                        successfulDestURLs.append(destURL.absoluteString)
                        publicVar.fileChangedCount += 1
                    } catch {
                        log("Failed to paste \(fileURL): \(error)", level: .error)
                    }
                } else {
                    let userChoice = showReplaceDialog(for: destURL, sourceURL: fileURL, isSingle: items.count == 1, isMove: false)
                    guard userChoice == .cancel || userChoice == .skipAll || FileManager.default.fileExists(atPath: fileURL.path) else {
                        log("Failed to paste \(fileURL): source does not exist", level: .error)
                        continue
                    }
                    switch userChoice {
                    case .replace:
                        do {
                            try removeReplacementTarget(destURL, source: fileURL, state: sharedMergeState)
                            try sharedMergeState.copyItem(at: fileURL, to: destURL)
                            successfulDestURLs.append(destURL.absoluteString)
                            publicVar.fileChangedCount += 1
                        } catch {
                            log("Failed to paste \(fileURL): \(error)", level: .error)
                        }
                    case .replaceAll:
                        shouldReplaceAll = true
                        do {
                            try removeReplacementTarget(destURL, source: fileURL, state: sharedMergeState)
                            try sharedMergeState.copyItem(at: fileURL, to: destURL)
                            successfulDestURLs.append(destURL.absoluteString)
                            publicVar.fileChangedCount += 1
                        } catch {
                            log("Failed to paste \(fileURL): \(error)", level: .error)
                        }
                    case .merge:
                        if mergeFolderByCopy(from: fileURL, to: destURL, state: sharedMergeState) {
                            successfulDestURLs.append(destURL.absoluteString)
                            publicVar.fileChangedCount += 1
                        }
                        if sharedMergeState.cancelled {
                            return
                        }
                    case .mergeAll:
                        shouldMergeAll = true
                        if mergeFolderByCopy(from: fileURL, to: destURL, state: sharedMergeState) {
                            successfulDestURLs.append(destURL.absoluteString)
                            publicVar.fileChangedCount += 1
                        }
                        if sharedMergeState.cancelled {
                            return
                        }
                    case .autoRename:
                        destURL = getUniqueDestinationURL(for: destURL, isInPlace: false)
                        do {
                            try sharedMergeState.copyItem(at: fileURL, to: destURL)
                            successfulDestURLs.append(destURL.absoluteString)
                            publicVar.fileChangedCount += 1
                        } catch {
                            log("Failed to paste \(fileURL): \(error)", level: .error)
                        }
                    case .autoRenameAll:
                        shouldAutoRenameAll = true
                        destURL = getUniqueDestinationURL(for: destURL, isInPlace: false)
                        do {
                            try sharedMergeState.copyItem(at: fileURL, to: destURL)
                            successfulDestURLs.append(destURL.absoluteString)
                            publicVar.fileChangedCount += 1
                        } catch {
                            log("Failed to paste \(fileURL): \(error)", level: .error)
                        }
                    case .skip:
                        continue
                    case .skipAll:
                        shouldSkipAll = true
                        continue
                    case .cancel:
                        return
                    }
                }
            } else {
                do {
                    try sharedMergeState.copyItem(at: fileURL, to: destURL)
                    successfulDestURLs.append(destURL.absoluteString)
                    publicVar.fileChangedCount += 1
                } catch {
                    log("Failed to paste \(fileURL): \(error)", level: .error)
                }
            }
        }
    }
    
    func handleMoveToDownload() {
        if publicVar.selectedUrls().isEmpty {return}
        
        // 备份剪贴板内容
        // Backup pasteboard content
        let backupItems = backupPasteboard()
        
        handleCopy()
        handleMove(targetURL: FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first)
        
        // 还原剪贴板内容
        // Restore pasteboard content
        restorePasteboard(items: backupItems)
    }

    func handleMove(targetURL: URL? = nil, pasteboard: NSPasteboard = NSPasteboard.general) {
        
        // 重置剪切模式，防止直接调用handleMove后isCutMode残留为true
        // Reset cut mode to prevent isCutMode remaining true after direct handleMove calls
        globalVar.isCutMode = false
        clearCutItemsDimEffect()
        
        // 按住Option则为复制
        // Hold Option to copy
        if isOptionKeyPressed() && !isCommandKeyPressed() {
            handlePaste(targetURL: targetURL, pasteboard: pasteboard)
            return
        }
        
        guard let items = pasteboard.pasteboardItems else { return }
        
        fileDB.lock()
        let curFolder = fileDB.curFolder
        fileDB.unlock()
        var destinationURL: URL? = nil
        if let targetURL = targetURL {
            destinationURL = targetURL
        } else {
            destinationURL = URL(string: curFolder)
        }
        guard let destinationURL = destinationURL else { return }
        
        // 检查待移动的文件/文件夹列表
        // Check list of files/folders to move
        for item in items {
            guard let fileURL = resolvePasteboardFileURL(from: item) else { continue }
            
            // 检查是否包含目标目录自身或者它的父目录
            // Check if includes destination directory itself or its parent directory
            if isDestination(destinationURL, sameAsOrInside: fileURL) {
                showAlert(message: NSLocalizedString("cannot-move-to-self", comment: "不能将文件/文件夹移动到自身或其子目录中。"))
                return
            }
        }

        // 检查来源是否有同名文件
        // Check if source has files with same name
        var ifAutoRenameWhenDifferentSource = false
        var fileNames = Set<String>()
        var hasDuplicates = false
        for item in items {
            guard let fileURL = resolvePasteboardFileURL(from: item) else { continue }
            let fileName = fileURL.lastPathComponent
            if fileNames.contains(fileName) {
                hasDuplicates = true
                break
            }
            fileNames.insert(fileName)
        }
        
        // 如果有同名文件,弹窗询问是否继续
        // If there are files with same name, show dialog asking whether to continue
        if hasDuplicates {
            let alert = NSAlert()
            alert.messageText = NSLocalizedString("has-same-name-files", comment: "存在同名项目")
            alert.informativeText = NSLocalizedString("has-same-name-files-info", comment: "所选项目中有名称相同的文件或文件夹。是否自动重命名？\n\n例如，来自不同文件夹的三个 abc.jpg，在目标文件夹中可能会被命名为 abc.jpg、abc_2.jpg 和 abc_3.jpg。如果这些名称已被占用，编号会继续顺延。\n\n请确认命名方式符合预期后再继续。")
            alert.alertStyle = .warning
            // 设置系统提示图标
            // Set system notification icon
            alert.icon = NSImage(named: NSImage.infoName)
            alert.addButton(withTitle: NSLocalizedString("Auto Rename", comment: "自动重命名"))
            alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "取消"))
            
            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                ifAutoRenameWhenDifferentSource = true
            } else {
                return
            }
        }
        
        // 记录操作到日志
        // Record operation to log
        var sourceFiles = items.compactMap { item -> String? in
            guard let fileURL = resolvePasteboardFileURL(from: item) else { return nil }
            return fileURL.lastPathComponent
        }
        
        let sourceFilesStr: String
        if sourceFiles.count > 3 {
            sourceFilesStr = sourceFiles[0...2].joined(separator: ", ") + "..."
        } else {
            sourceFilesStr = sourceFiles.joined(separator: ", ")
        }
        
        let operationLog = "[Move] \(sourceFilesStr) -> \(destinationURL.lastPathComponent)"
        globalVar.operationLogs.append(operationLog)
        
        // 在文件操作期间抑制文件系统监控触发的刷新，操作完成后主动刷新
        // Suppress FS watcher refreshes during file operations, refresh explicitly after completion
        publicVar.isInFileOperation = true
        // 记录成功粘贴的目标路径，用于刷新后选中
        // Record successfully pasted destination paths for selection after refresh
        var successfulDestURLs: [String] = []
        let sharedMergeState = FileOperationState()
        defer {
            sharedMergeState.updateIndex()
            publicVar.isInFileOperation = false
            if !successfulDestURLs.isEmpty {
                FileOperationSound.transfer.play()
                publicVar.filesForLocateAfterChange = successfulDestURLs
                publicVar.filesForLocateAfterChangeTime = .now()
                // 移动完成后清空通用剪贴板，防止再次粘贴时操作已不存在的源文件
                // Clear general pasteboard after move to prevent pasting non-existent source files
                if pasteboard === NSPasteboard.general {
                    pasteboard.clearContents()
                }
                var ifRefresh = true
                if publicVar.isRecursiveMode || curFolder.hasPrefix("file:///VirtualFinderTagsFolder") {
                    fileDB.lock()
                    ifRefresh = fileDB.db[SortKeyDir(fileDB.curFolder)]?.files.count ?? 0 <= RESET_VIEW_FILE_NUM_THRESHOLD
                    fileDB.unlock()
                }
                if ifRefresh {
                    scheduledRefresh()
                }
            }
        }
        
        var shouldReplaceAll = false
        var shouldMergeAll = false
        var shouldSkipAll = false
        var shouldAutoRenameAll = false
        
        for item in items {
            guard let fileURL = resolvePasteboardFileURL(from: item) else { continue }
            guard FileManager.default.fileExists(atPath: fileURL.path) else {
                log("Failed to move \(fileURL): source does not exist", level: .error)
                continue
            }
            var destURL = destinationURL.appendingPathComponent(fileURL.lastPathComponent)
            
            // 如果是在同一目录移动，则不作动作
            // If moving in same directory, do nothing
            let isInSameFolder = isSameFileSystemItem(fileURL.deletingLastPathComponent(), destinationURL)
            if isInSameFolder {
                continue
            }

            if ifAutoRenameWhenDifferentSource {
                destURL = getUniqueDestinationURL(for: destURL, isInPlace: false)
            }

            if FileManager.default.fileExists(atPath: destURL.path) {
                // 检测源和目标是否都是文件夹
                // Check if both source and destination are folders
                var srcIsDir: ObjCBool = false
                FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &srcIsDir)
                var dstIsDir: ObjCBool = false
                FileManager.default.fileExists(atPath: destURL.path, isDirectory: &dstIsDir)
                let bothAreFolders = srcIsDir.boolValue && dstIsDir.boolValue
                
                if shouldReplaceAll {
                    do {
                        try removeReplacementTarget(destURL, source: fileURL, state: sharedMergeState)
                        try sharedMergeState.moveItem(at: fileURL, to: destURL)
                        successfulDestURLs.append(destURL.absoluteString)
                        publicVar.fileChangedCount += 1
                    } catch {
                        log("Failed to move \(fileURL): \(error)", level: .error)
                    }
                } else if shouldMergeAll && bothAreFolders {
                    if mergeFolderByMove(from: fileURL, to: destURL, state: sharedMergeState) {
                        successfulDestURLs.append(destURL.absoluteString)
                        publicVar.fileChangedCount += 1
                    }
                    if sharedMergeState.cancelled {
                        return
                    }
                } else if shouldSkipAll {
                    continue
                } else if shouldAutoRenameAll {
                    destURL = getUniqueDestinationURL(for: destURL, isInPlace: false)
                    do {
                        try sharedMergeState.moveItem(at: fileURL, to: destURL)
                        successfulDestURLs.append(destURL.absoluteString)
                        publicVar.fileChangedCount += 1
                    } catch {
                        log("Failed to move \(fileURL): \(error)", level: .error)
                    }
                } else {
                    let userChoice = showReplaceDialog(for: destURL, sourceURL: fileURL, isSingle: items.count == 1, isMove: true)
                    guard userChoice == .cancel || userChoice == .skipAll || FileManager.default.fileExists(atPath: fileURL.path) else {
                        log("Failed to move \(fileURL): source does not exist", level: .error)
                        continue
                    }
                    switch userChoice {
                    case .replace:
                        do {
                            try removeReplacementTarget(destURL, source: fileURL, state: sharedMergeState)
                            try sharedMergeState.moveItem(at: fileURL, to: destURL)
                            successfulDestURLs.append(destURL.absoluteString)
                            publicVar.fileChangedCount += 1
                        } catch {
                            log("Failed to move \(fileURL): \(error)", level: .error)
                        }
                    case .replaceAll:
                        shouldReplaceAll = true
                        do {
                            try removeReplacementTarget(destURL, source: fileURL, state: sharedMergeState)
                            try sharedMergeState.moveItem(at: fileURL, to: destURL)
                            successfulDestURLs.append(destURL.absoluteString)
                            publicVar.fileChangedCount += 1
                        } catch {
                            log("Failed to move \(fileURL): \(error)", level: .error)
                        }
                    case .merge:
                        if mergeFolderByMove(from: fileURL, to: destURL, state: sharedMergeState) {
                            successfulDestURLs.append(destURL.absoluteString)
                            publicVar.fileChangedCount += 1
                        }
                        if sharedMergeState.cancelled {
                            return
                        }
                    case .mergeAll:
                        shouldMergeAll = true
                        if mergeFolderByMove(from: fileURL, to: destURL, state: sharedMergeState) {
                            successfulDestURLs.append(destURL.absoluteString)
                            publicVar.fileChangedCount += 1
                        }
                        if sharedMergeState.cancelled {
                            return
                        }
                    case .autoRename:
                        destURL = getUniqueDestinationURL(for: destURL, isInPlace: false)
                        do {
                            try sharedMergeState.moveItem(at: fileURL, to: destURL)
                            successfulDestURLs.append(destURL.absoluteString)
                            publicVar.fileChangedCount += 1
                        } catch {
                            log("Failed to move \(fileURL): \(error)", level: .error)
                        }
                    case .autoRenameAll:
                        shouldAutoRenameAll = true
                        destURL = getUniqueDestinationURL(for: destURL, isInPlace: false)
                        do {
                            try sharedMergeState.moveItem(at: fileURL, to: destURL)
                            successfulDestURLs.append(destURL.absoluteString)
                            publicVar.fileChangedCount += 1
                        } catch {
                            log("Failed to move \(fileURL): \(error)", level: .error)
                        }
                    case .skip:
                        continue
                    case .skipAll:
                        shouldSkipAll = true
                        continue
                    case .cancel:
                        return
                    }
                }
            } else {
                do {
                    try sharedMergeState.moveItem(at: fileURL, to: destURL)
                    successfulDestURLs.append(destURL.absoluteString)
                    publicVar.fileChangedCount += 1
                } catch {
                    log("Failed to move \(fileURL): \(error)", level: .error)
                }
            }
        }
    }
    
    func handleDelete(fileUrls: [URL] = [], isShowPrompt: Bool = true) -> Bool {
        var urls = fileUrls
        if urls.count == 0 {
            urls = publicVar.selectedUrls()
        }
        guard urls.count != 0 else {return false}
        
        fileDB.lock()
        let curFolder = fileDB.curFolder
        fileDB.unlock()
        
        let ifHasPermission = requestAppleEventsPermission()
        let isShiftPressed = isShiftKeyPressed()
        let hasExternalVolume = urls.contains { VolumeManager.shared.isExternalVolume($0) }
        
        let alert = NSAlert()
        alert.messageText = NSLocalizedString("Delete", comment: "删除")
        if isShiftPressed {
            alert.informativeText = NSLocalizedString("ask-to-delete-shift", comment: "你确定要将这些文件永久删除吗？此操作无法撤销。")
        }else if hasExternalVolume {
            alert.informativeText = NSLocalizedString("ask-to-delete-external", comment: "此目录不支持移动到废纸篓。将立即删除这些项目，此操作无法撤销。")
        }else{
            if ifHasPermission{
                alert.informativeText = NSLocalizedString("ask-to-delete", comment: "你确定要将这些文件移动到废纸篓吗？")
            }else{
                alert.informativeText = NSLocalizedString("ask-to-delete-nopermission", comment: "你确定要将所选项目移动到废纸篓吗？\n\nFlowVision 尚未获得控制 Finder 所需的“自动化”权限。如果继续，FlowVision 只能调用 macOS 的系统 API 来移动这些项目。该 API 不会保留项目的原位置信息。\n\n因此，在废纸篓中右键点按这些项目时，菜单中不会出现“放回原处”选项。")
            }
        }
        alert.alertStyle = .warning
        alert.addButton(withTitle: NSLocalizedString("Delete", comment: "删除"))
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "取消"))
        // 设置系统警告图标
        // Set system warning icon
        alert.icon = NSImage(named: NSImage.cautionName)

        var response: NSApplication.ModalResponse = .alertFirstButtonReturn
        if isShowPrompt || isShiftPressed || !ifHasPermission || hasExternalVolume {
            response = alert.runModal()
        }

        // 在文件操作期间抑制文件系统监控触发的刷新，操作完成后主动刷新
        // Suppress FS watcher refreshes during file operations, refresh explicitly after completion
        publicVar.isInFileOperation = true
        defer {
            publicVar.isInFileOperation = false
        }

        if response == .alertFirstButtonReturn {
            // 用户确认删除
            // User confirmed deletion
            let fileManager = FileManager.default
            var urlsToDelete = [URL]()
            
            for url in urls {
                if fileManager.fileExists(atPath: url.path) {
                    urlsToDelete.append(url)
                } else {
                    log("File does not exist: \(url.path)")
                }
            }
            
            // 记录操作到日志
            // Record operation to log
            var sourceFiles = urlsToDelete.map { url -> String in
                return url.lastPathComponent
            }
            
            let sourceFilesStr: String
            if sourceFiles.count > 3 {
                sourceFilesStr = sourceFiles[0...2].joined(separator: ", ") + "..."
            } else {
                sourceFilesStr = sourceFiles.joined(separator: ", ")
            }
            
            let operationLog = "[Delete] \(sourceFilesStr)"
            globalVar.operationLogs.append(operationLog)
            
            if !urlsToDelete.isEmpty {
                // 永久删除
                // Permanently delete
                if isShiftPressed {
                    for url in urlsToDelete {
                        try? fileManager.removeItem(at: url)
                    }
                // 删除到回收站
                // Delete to trash
                } else {
                    var appleScriptURLs = ""
                    for url in urlsToDelete {
                        let escapedPath = url.path
                            .replacingOccurrences(of: "\\", with: "\\\\")
                            .replacingOccurrences(of: "\"", with: "\\\"")
                            //.replacingOccurrences(of: "\n", with: "\\n")
                            //.replacingOccurrences(of: "\r", with: "\\r")
                        appleScriptURLs += "\"\(escapedPath)\" as POSIX file, "
                    }
                    
                    // Remove the trailing comma and space
                    if appleScriptURLs.hasSuffix(", ") {
                        appleScriptURLs = String(appleScriptURLs.dropLast(2))
                    }
                    
                    let script = """
                            tell application "Finder"
                                move { \(appleScriptURLs) } to trash
                            end tell
                            """
                    
                    var error: NSDictionary?
                    if let scriptObject = NSAppleScript(source: script) {
                        scriptObject.executeAndReturnError(&error)
                        if let error = error, let errorCode = error[NSAppleScript.errorNumber] as? Int, errorCode == -1743 {
                            // AppleScript 无权限，回退到同步的 FileManager.trashItem
                            var trashError: Error?
                            var didTrashItem = false
                            for url in urlsToDelete {
                                do {
                                    try fileManager.trashItem(at: url, resultingItemURL: nil)
                                    didTrashItem = true
                                } catch {
                                    trashError = error
                                }
                            }
                            if didTrashItem {
                                FileOperationSound.trash.play()
                            }
                            if let error = trashError {
                                log("Failed to delete: \(error)", level: .error)
                            } else {
                                log("File moved to trash")
                            }
                        } else if let error = error {
                            log("Failed to delete: \(error)", level: .error)
                        } else {
                            log("File moved to trash")
                        }
                    }
                }
                
                EnhancedIndex.handleFilesDeleted(urlsToDelete.map { $0.path })

                if urlsToDelete.count == urls.count,
                   removeDeletedFilesFromCurrentFolder(urlsToDelete, folder: curFolder) {
                    publicVar.fileChangedCount = 0
                    refreshCollectionView(dryRun: true, needStopAutoScroll: false, needLoadThumbPriority: true)
                    return true
                }

                // 文件更改计数
                // File change count
                publicVar.fileChangedCount += 1

                // 手动刷新
                // Manually refresh
                var ifRefresh = true
                if publicVar.isRecursiveMode || curFolder.hasPrefix("file:///VirtualFinderTagsFolder") {
                    fileDB.lock()
                    ifRefresh = fileDB.db[SortKeyDir(fileDB.curFolder)]?.files.count ?? 0 <= RESET_VIEW_FILE_NUM_THRESHOLD
                    fileDB.unlock()
                }
                if ifRefresh {
                    scheduledRefresh()
                }
                
            } else {
                log("File to delete does not exist")
            }
            return true
        } else {
            // 用户取消操作
            // User cancelled operation
            log("Delete operation cancelled")
            return false
        }
    }
    
    private func removeDeletedFilesFromCurrentFolder(_ urls: [URL], folder: String) -> Bool {
        // 只在整批文件都确认已删除时更新列表，保留无法访问或仍存在的条目。
        // Only update the list when every path is confirmed missing, including the link itself.
        for url in urls {
            var info = stat()
            guard lstat(url.path, &info) != 0 && errno == ENOENT else { return false }
        }

        let paths = Set(urls.map(\.absoluteString))
        fileDB.lock()
        defer { fileDB.unlock() }
        guard fileDB.curFolder == folder, let dir = fileDB.db[SortKeyDir(folder)] else { return false }

        // 使用原排序键，删除文件夹或列表不匹配时沿用原刷新逻辑。
        // Use the original sort keys. Fall back for folders or an incomplete match.
        let removed = dir.files.filter { paths.contains($0.1.path) && !$0.1.isDir }
        guard removed.count == paths.count else { return false }

        for (key, file) in removed {
            dir.files.removeValue(forKey: key)
            if file.isAlias { continue }
            if file.type == .image { dir.imageCount -= 1 }
            if file.type == .video { dir.videoCount -= 1 }
            if publicVar.isShowAllTypeFile || file.type == .image || file.type == .video {
                dir.searchCount -= 1
            }
        }
        dir.fileCount -= removed.count
        dirURLCache.removeAll { paths.contains($0.absoluteString) }
        return true
    }

    enum ReplaceDialogUserChoice {
        case replace
        case replaceAll
        case merge
        case mergeAll
        case skip
        case skipAll
        case autoRename
        case autoRenameAll
        case cancel
    }

    func showReplaceDialog(for url: URL, sourceURL: URL? = nil, isSingle: Bool, isMove: Bool) -> ReplaceDialogUserChoice {
        var srcIsDir: ObjCBool = false
        let sourceIsFolder = sourceURL != nil && FileManager.default.fileExists(atPath: sourceURL!.path, isDirectory: &srcIsDir) && srcIsDir.boolValue
        var dstIsDir: ObjCBool = false
        let destIsFolder = FileManager.default.fileExists(atPath: url.path, isDirectory: &dstIsDir) && dstIsDir.boolValue
        let canMerge = sourceIsFolder && destIsFolder
        
        let alert = NSAlert()
        alert.messageText = String(format: NSLocalizedString("has-exist-in-dest", comment: "目标文件夹中已存在名为xx的文件。"), url.lastPathComponent)
        if isMove {
            alert.informativeText = NSLocalizedString("do-you-want-replace(move)", comment: "你要用正在移动的文件替换它吗？")
        }else{
            alert.informativeText = NSLocalizedString("do-you-want-replace(paste)", comment: "你要用正在粘贴的文件替换它吗？")
        }
        alert.alertStyle = .warning
        alert.icon = NSImage(named: NSImage.infoName)
        
        // Button order: Replace, [Merge if both folders], Auto Rename, [Skip if multiple], Cancel
        alert.addButton(withTitle: NSLocalizedString("Replace", comment: "替换"))
        if canMerge {
            alert.addButton(withTitle: NSLocalizedString("Merge", comment: "合并"))
        }
        alert.addButton(withTitle: NSLocalizedString("Auto Rename", comment: "自动重命名"))
        if !isSingle {
            alert.addButton(withTitle: NSLocalizedString("Skip", comment: "跳过"))
        }
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "取消"))
        
        let applyToAllCheckbox = NSButton(checkboxWithTitle: NSLocalizedString("Apply to all", comment: "应用到全部"), target: nil, action: nil)
        if !isSingle {
            alert.accessoryView = applyToAllCheckbox
        }
        
        let response = alert.runModal()
        let applyToAll = applyToAllCheckbox.state == .on
        
        if canMerge {
            // Buttons: Replace(1000), Merge(1001), AutoRename(1002), Skip?(1003), Cancel(1003 or 1004)
            switch response {
            case .alertFirstButtonReturn:
                return applyToAll ? .replaceAll : .replace
            case .alertSecondButtonReturn:
                return applyToAll ? .mergeAll : .merge
            case .alertThirdButtonReturn:
                return applyToAll ? .autoRenameAll : .autoRename
            case NSApplication.ModalResponse(rawValue: 1003):
                if !isSingle { return applyToAll ? .skipAll : .skip }
                return .cancel
            case NSApplication.ModalResponse(rawValue: 1004):
                return .cancel
            default:
                return .cancel
            }
        } else {
            switch response {
            case .alertFirstButtonReturn:
                return applyToAll ? .replaceAll : .replace
            case .alertSecondButtonReturn:
                return applyToAll ? .autoRenameAll : .autoRename
            case .alertThirdButtonReturn:
                return applyToAll ? .skipAll : .skip
            case NSApplication.ModalResponse(rawValue: 1003):
                return .cancel
            default:
                return .cancel
            }
        }
    }
    
    /// Share conflict choices and record actual file operations across recursive merges.
    final class FileOperationState {
        var shouldReplaceAll = false
        var shouldSkipAll = false
        var shouldAutoRenameAll = false
        var cancelled = false

        private var copies: [(sourcePath: String, destPath: String)] = []
        private var moves: [(oldPath: String, newPath: String)] = []
        private var deletedPaths = Set<String>()

        func copyItem(at source: URL, to dest: URL) throws {
            try FileManager.default.copyItem(at: source, to: dest)
            copies.append((source.path, dest.path))
            deletedPaths.remove(dest.path)
        }

        func moveItem(at source: URL, to dest: URL) throws {
            try FileManager.default.moveItem(at: source, to: dest)
            moves.append((source.path, dest.path))
            deletedPaths.remove(dest.path)
        }

        func removeItem(at url: URL) throws {
            let deletedPath = url.resolvingActualFilePath().path
            try FileManager.default.removeItem(at: url)
            deletedPaths.insert(deletedPath)
        }

        func updateIndex() {
            if !copies.isEmpty { EnhancedIndex.handleFilesCopied(copies) }
            if !moves.isEmpty { EnhancedIndex.handleFilesMoved(moves) }
            // Migrate children before removing empty source folders and failed replacements.
            if !deletedPaths.isEmpty { EnhancedIndex.handleFilesDeleted(Array(deletedPaths)) }
        }
    }
    
    @discardableResult
    func mergeFolderByCopy(from sourceURL: URL, to destURL: URL, state: FileOperationState) -> Bool {
        let fm = FileManager.default
        
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: sourceURL.path, isDirectory: &isDir), isDir.boolValue else {
            return false
        }
        
        if !fm.fileExists(atPath: destURL.path) {
            do {
                try state.copyItem(at: sourceURL, to: destURL)
                return true
            } catch {
                log("Merge copy failed (create dest): \(error)", level: .error)
                return false
            }
        }
        
        guard let contents = try? fm.contentsOfDirectory(at: sourceURL, includingPropertiesForKeys: [.isDirectoryKey], options: []) else {
            return false
        }
        
        let actualDestURL = destURL.resolvingActualFilePath()
        var allSuccess = true
        for itemURL in contents {
            if state.cancelled { return false }
            
            var destItemURL = actualDestURL.appendingPathComponent(itemURL.lastPathComponent)
            
            var srcIsDir: ObjCBool = false
            fm.fileExists(atPath: itemURL.path, isDirectory: &srcIsDir)
            var dstIsDir: ObjCBool = false
            let destExists = fm.fileExists(atPath: destItemURL.path, isDirectory: &dstIsDir)
            
            if srcIsDir.boolValue && destExists && dstIsDir.boolValue {
                if !mergeFolderByCopy(from: itemURL, to: destItemURL, state: state) {
                    allSuccess = false
                }
            } else if destExists {
                if itemURL.lastPathComponent == ".DS_Store" {
                    do {
                        try removeReplacementTarget(destItemURL, source: itemURL, state: state)
                        try state.copyItem(at: itemURL, to: destItemURL)
                    } catch {
                        log("Merge copy failed (.DS_Store): \(error)", level: .error)
                    }
                    continue
                }
                if state.shouldReplaceAll {
                    do {
                        try removeReplacementTarget(destItemURL, source: itemURL, state: state)
                        try state.copyItem(at: itemURL, to: destItemURL)
                    } catch {
                        log("Merge copy failed (\(itemURL.lastPathComponent)): \(error)", level: .error)
                        allSuccess = false
                    }
                } else if state.shouldSkipAll {
                    continue
                } else if state.shouldAutoRenameAll {
                    destItemURL = getUniqueDestinationURL(for: destItemURL, isInPlace: false)
                    do {
                        try state.copyItem(at: itemURL, to: destItemURL)
                    } catch {
                        log("Merge copy failed (\(itemURL.lastPathComponent)): \(error)", level: .error)
                        allSuccess = false
                    }
                } else {
                    let choice = showReplaceDialog(for: destItemURL, sourceURL: itemURL, isSingle: false, isMove: false)
                    switch choice {
                    case .replace:
                        do {
                            try removeReplacementTarget(destItemURL, source: itemURL, state: state)
                            try state.copyItem(at: itemURL, to: destItemURL)
                        } catch {
                            log("Merge copy failed (\(itemURL.lastPathComponent)): \(error)", level: .error)
                            allSuccess = false
                        }
                    case .replaceAll:
                        state.shouldReplaceAll = true
                        do {
                            try removeReplacementTarget(destItemURL, source: itemURL, state: state)
                            try state.copyItem(at: itemURL, to: destItemURL)
                        } catch {
                            log("Merge copy failed (\(itemURL.lastPathComponent)): \(error)", level: .error)
                            allSuccess = false
                        }
                    case .merge, .mergeAll:
                        if srcIsDir.boolValue {
                            if !mergeFolderByCopy(from: itemURL, to: destItemURL, state: state) {
                                allSuccess = false
                            }
                        } else {
                            do {
                                try removeReplacementTarget(destItemURL, source: itemURL, state: state)
                                try state.copyItem(at: itemURL, to: destItemURL)
                            } catch {
                                log("Merge copy failed (\(itemURL.lastPathComponent)): \(error)", level: .error)
                                allSuccess = false
                            }
                        }
                    case .autoRename:
                        destItemURL = getUniqueDestinationURL(for: destItemURL, isInPlace: false)
                        do {
                            try state.copyItem(at: itemURL, to: destItemURL)
                        } catch {
                            log("Merge copy failed (\(itemURL.lastPathComponent)): \(error)", level: .error)
                            allSuccess = false
                        }
                    case .autoRenameAll:
                        state.shouldAutoRenameAll = true
                        destItemURL = getUniqueDestinationURL(for: destItemURL, isInPlace: false)
                        do {
                            try state.copyItem(at: itemURL, to: destItemURL)
                        } catch {
                            log("Merge copy failed (\(itemURL.lastPathComponent)): \(error)", level: .error)
                            allSuccess = false
                        }
                    case .skip:
                        continue
                    case .skipAll:
                        state.shouldSkipAll = true
                        continue
                    case .cancel:
                        state.cancelled = true
                        return false
                    }
                }
            } else {
                do {
                    try state.copyItem(at: itemURL, to: destItemURL)
                } catch {
                    log("Merge copy failed (\(itemURL.lastPathComponent)): \(error)", level: .error)
                    allSuccess = false
                }
            }
        }
        return allSuccess
    }
    
    @discardableResult
    func mergeFolderByMove(from sourceURL: URL, to destURL: URL, state: FileOperationState) -> Bool {
        let fm = FileManager.default
        
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: sourceURL.path, isDirectory: &isDir), isDir.boolValue else {
            return false
        }
        
        if !fm.fileExists(atPath: destURL.path) {
            do {
                try state.moveItem(at: sourceURL, to: destURL)
                return true
            } catch {
                log("Merge move failed (create dest): \(error)", level: .error)
                return false
            }
        }
        
        guard let contents = try? fm.contentsOfDirectory(at: sourceURL, includingPropertiesForKeys: [.isDirectoryKey], options: []) else {
            return false
        }
        
        let actualDestURL = destURL.resolvingActualFilePath()
        var allSuccess = true
        for itemURL in contents {
            if state.cancelled { return false }
            
            var destItemURL = actualDestURL.appendingPathComponent(itemURL.lastPathComponent)
            
            var srcIsDir: ObjCBool = false
            fm.fileExists(atPath: itemURL.path, isDirectory: &srcIsDir)
            var dstIsDir: ObjCBool = false
            let destExists = fm.fileExists(atPath: destItemURL.path, isDirectory: &dstIsDir)
            
            if srcIsDir.boolValue && destExists && dstIsDir.boolValue {
                if !mergeFolderByMove(from: itemURL, to: destItemURL, state: state) {
                    allSuccess = false
                }
            } else if destExists {
                if itemURL.lastPathComponent == ".DS_Store" {
                    do {
                        try removeReplacementTarget(destItemURL, source: itemURL, state: state)
                        try state.moveItem(at: itemURL, to: destItemURL)
                    } catch {
                        log("Merge move failed (.DS_Store): \(error)", level: .error)
                    }
                    continue
                }
                if state.shouldReplaceAll {
                    do {
                        try removeReplacementTarget(destItemURL, source: itemURL, state: state)
                        try state.moveItem(at: itemURL, to: destItemURL)
                    } catch {
                        log("Merge move failed (\(itemURL.lastPathComponent)): \(error)", level: .error)
                        allSuccess = false
                    }
                } else if state.shouldSkipAll {
                    continue
                } else if state.shouldAutoRenameAll {
                    destItemURL = getUniqueDestinationURL(for: destItemURL, isInPlace: false)
                    do {
                        try state.moveItem(at: itemURL, to: destItemURL)
                    } catch {
                        log("Merge move failed (\(itemURL.lastPathComponent)): \(error)", level: .error)
                        allSuccess = false
                    }
                } else {
                    let choice = showReplaceDialog(for: destItemURL, sourceURL: itemURL, isSingle: false, isMove: true)
                    switch choice {
                    case .replace:
                        do {
                            try removeReplacementTarget(destItemURL, source: itemURL, state: state)
                            try state.moveItem(at: itemURL, to: destItemURL)
                        } catch {
                            log("Merge move failed (\(itemURL.lastPathComponent)): \(error)", level: .error)
                            allSuccess = false
                        }
                    case .replaceAll:
                        state.shouldReplaceAll = true
                        do {
                            try removeReplacementTarget(destItemURL, source: itemURL, state: state)
                            try state.moveItem(at: itemURL, to: destItemURL)
                        } catch {
                            log("Merge move failed (\(itemURL.lastPathComponent)): \(error)", level: .error)
                            allSuccess = false
                        }
                    case .merge, .mergeAll:
                        if srcIsDir.boolValue {
                            if !mergeFolderByMove(from: itemURL, to: destItemURL, state: state) {
                                allSuccess = false
                            }
                        } else {
                            do {
                                try removeReplacementTarget(destItemURL, source: itemURL, state: state)
                                try state.moveItem(at: itemURL, to: destItemURL)
                            } catch {
                                log("Merge move failed (\(itemURL.lastPathComponent)): \(error)", level: .error)
                                allSuccess = false
                            }
                        }
                    case .autoRename:
                        destItemURL = getUniqueDestinationURL(for: destItemURL, isInPlace: false)
                        do {
                            try state.moveItem(at: itemURL, to: destItemURL)
                        } catch {
                            log("Merge move failed (\(itemURL.lastPathComponent)): \(error)", level: .error)
                            allSuccess = false
                        }
                    case .autoRenameAll:
                        state.shouldAutoRenameAll = true
                        destItemURL = getUniqueDestinationURL(for: destItemURL, isInPlace: false)
                        do {
                            try state.moveItem(at: itemURL, to: destItemURL)
                        } catch {
                            log("Merge move failed (\(itemURL.lastPathComponent)): \(error)", level: .error)
                            allSuccess = false
                        }
                    case .skip:
                        continue
                    case .skipAll:
                        state.shouldSkipAll = true
                        continue
                    case .cancel:
                        state.cancelled = true
                        return false
                    }
                }
            } else {
                do {
                    try state.moveItem(at: itemURL, to: destItemURL)
                } catch {
                    log("Merge move failed (\(itemURL.lastPathComponent)): \(error)", level: .error)
                    allSuccess = false
                }
            }
        }
        
        // Remove source directory if it's now empty or all items were moved
        if let remaining = try? fm.contentsOfDirectory(at: sourceURL, includingPropertiesForKeys: nil, options: []),
           remaining.isEmpty {
            try? state.removeItem(at: sourceURL)
        }
        
        return allSuccess
    }
    
    func handleRename(urls: [URL]) -> Bool {
        if urls.isEmpty { return false }

        fileDB.lock()
        let curFolder = fileDB.curFolder
        fileDB.unlock()
        
        // 创建一个警告对话框
        // Create an alert dialog
        let alert = NSAlert()
        alert.messageText = NSLocalizedString("Rename", comment: "重命名")
        alert.informativeText = NSLocalizedString("New name for", comment: "请输入新的名称用于") + " \(urls[0].lastPathComponent):"
        alert.alertStyle = .informational
        alert.addButton(withTitle: NSLocalizedString("OK", comment: "确定"))
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "取消"))
        // 设置系统通知图标
        // Set system notification icon
        alert.icon = NSImage(named: NSImage.infoName)
        
        // 添加一个文本输入框到警告对话框中
        // Add a text input field to the alert dialog
        let inputTextField = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        inputTextField.stringValue = urls[0].lastPathComponent
        if let textFieldCell = inputTextField.cell as? NSTextFieldCell {
            textFieldCell.usesSingleLineMode = true
            textFieldCell.wraps = false
            textFieldCell.isScrollable = true
        }
        alert.accessoryView = inputTextField
        
        // 显示对话框
        // Show dialog
        DispatchQueue.main.async {
            // 判断是否是文件夹
            // Check if it's a folder
            var isDirectory: ObjCBool = false
            FileManager.default.fileExists(atPath: urls[0].path, isDirectory: &isDirectory)
            
            alert.window.makeFirstResponder(inputTextField)
            if isDirectory.boolValue {
                // 如果是文件夹，选中全部内容
                // If it's a folder, select all content
                inputTextField.selectText(nil)
            } else {
                // 如果是文件，选中文件名不包含扩展名的部分
                // If it's a file, select the filename part without extension
                let fileName = urls[0].deletingPathExtension().lastPathComponent
                inputTextField.currentEditor()?.selectedRange = NSRange(location: 0, length: fileName.utf16.count)
            }
        }
        let response = alert.runModal()

        // 在文件操作期间抑制文件系统监控触发的刷新，操作完成后主动刷新
        // Suppress FS watcher refreshes during file operations, refresh explicitly after completion
        publicVar.isInFileOperation = true
        defer {
            publicVar.isInFileOperation = false
        }
        
        // 根据用户的选择处理结果
        // Process result based on user's choice
        // OK按钮
        // OK button
        if response == .alertFirstButtonReturn {
            let newBaseName = inputTextField.stringValue
            
            if newBaseName != "" {

                // 记录操作到日志
                // Log operation to log
                let sourceFiles = urls.map { url -> String in
                    return url.lastPathComponent
                }
                
                let sourceFilesStr: String
                if sourceFiles.count > 3 {
                    sourceFilesStr = sourceFiles[0...2].joined(separator: ", ") + "..."
                } else {
                    sourceFilesStr = sourceFiles.joined(separator: ", ")
                }
                
                let operationLog = "[Rename] \(sourceFilesStr) -> \(newBaseName)"
                globalVar.operationLogs.append(operationLog)

                var allSuccess = true
                
                // 第一步：生成最终目标名字列表
                // Step 1: Generate final target name list
                var finalNames: [(originalUrl: URL, finalUrl: URL)] = []
                var nameIndex = 1

                // 用磁盘上的实际路径判断目标是否会在临时重命名阶段腾出。
                lazy var sourcePaths = Set(urls.map { $0.resolvingActualFilePath().path })
                func hasRenameConflict(_ target: URL) -> Bool {
                    FileManager.default.fileExists(atPath: target.path) &&
                        !sourcePaths.contains(target.resolvingActualFilePath().path)
                }
                
                for originalUrl in urls {
                    var newName = newBaseName
                    // 批量重命名
                    // Batch rename
                    if urls.count > 1 {
                        var newUrl: URL
                        var collision = false
                        repeat {
                            // 如果有扩展名，在扩展名前添加序号
                            // If there's an extension, add index before extension
                            if let ext = originalUrl.pathExtension.isEmpty ? nil : originalUrl.pathExtension {
                                let nameWithoutExt = (newBaseName as NSString).deletingPathExtension
                                newName = "\(nameWithoutExt)_\(nameIndex).\(ext)"
                            } else {
                                newName = "\(newBaseName)_\(nameIndex)"
                            }
                            newUrl = originalUrl.deletingLastPathComponent().appendingPathComponent(newName)
                            nameIndex += 1
                            
                            if hasRenameConflict(newUrl) {
                                collision = true
                                
                                let alert = NSAlert()
                                alert.messageText = NSLocalizedString("File Already Exists", comment: "文件已存在")
                                alert.informativeText = NSLocalizedString("file-exists-continue-batch-rename", comment: "批量重命名的序号与已有文件重名，是否继续?")
                                alert.alertStyle = .warning
                                alert.addButton(withTitle: NSLocalizedString("Continue", comment: "继续"))
                                alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "取消"))
                                
                                if alert.runModal() == .alertSecondButtonReturn {
                                    return false
                                }
                            }else{
                                collision = false
                            }
                        } while collision
                    }else{
                        // 单个重命名
                        // Single rename
                        let newUrl = originalUrl.deletingLastPathComponent().appendingPathComponent(newName)
                        if originalUrl.path == newUrl.path {
                            // 名称完全未变，无需操作
                            // Name unchanged, nothing to do
                            return false
                        }
                        if hasRenameConflict(newUrl) {
                            showAlert(message: NSLocalizedString("renaming-conflict", comment: "该名称的文件已存在，请选择其他名称。"))
                            allSuccess = false
                            return false
                        }
                    }
                    
                    let finalUrl = originalUrl.deletingLastPathComponent().appendingPathComponent(newName)
                    finalNames.append((originalUrl: originalUrl, finalUrl: finalUrl))
                }
                
                // 第二步：将所有文件改成临时文件名
                // Step 2: Rename all files to temporary names
                // Replay both rename phases in order so overlapping paths keep their tags.
                let state = FileOperationState()
                var tempNames: [(tempUrl: URL, finalUrl: URL, originalUrl: URL)] = []
                for item in finalNames {
                    let tempName = "temp_rename_\(UUID().uuidString)"
                    let tempUrl = item.originalUrl.deletingLastPathComponent().appendingPathComponent(tempName)
                    
                    do {
                        try state.moveItem(at: item.originalUrl, to: tempUrl)
                        tempNames.append((tempUrl: tempUrl, finalUrl: item.finalUrl, originalUrl: item.originalUrl))
                    } catch {
                        // 如果临时重命名失败，回滚之前的临时重命名
                        // If temporary rename fails, rollback previous temporary renames
                        for prevTemp in tempNames {
                            try? state.moveItem(at: prevTemp.tempUrl, to: prevTemp.originalUrl)
                        }
                        log("Failed to create temp name: \(error)", level: .error)
                        allSuccess = false
                        break
                    }
                }
                
                // 第三步：将临时文件名改成最终文件名
                // Step 3: Rename temporary files to final names
                if allSuccess {
                    for item in tempNames {
                        do {
                            // 文件更改计数
                            // File change count
                            publicVar.fileChangedCount += 1
                            
                            try state.moveItem(at: item.tempUrl, to: item.finalUrl)
                            log("File renamed to \(item.finalUrl.lastPathComponent)")
                        } catch {
                            log("Failed to rename file: \(error)", level: .error)
                            allSuccess = false
                            // 这里不需要回滚，因为用户可以通过临时文件找回
                            // No need to rollback here, as user can recover through temporary files
                            break
                        }
                    }
                }
                
                state.updateIndex()

                // 手动刷新
                // Manually refresh
                var ifRefresh = true
                if publicVar.isRecursiveMode || curFolder.hasPrefix("file:///VirtualFinderTagsFolder") {
                    fileDB.lock()
                    ifRefresh = fileDB.db[SortKeyDir(fileDB.curFolder)]?.files.count ?? 0 <= RESET_VIEW_FILE_NUM_THRESHOLD
                    fileDB.unlock()
                    
                }
                if ifRefresh {
                    scheduledRefresh()
                }
                
                return allSuccess
            }
        }
        return false
    }
    
    func applyCutItemsDimEffect() {
        for vc in getAllViewControllers() {
            for item in vc.collectionView.visibleItems() {
                if let item = item as? CustomCollectionViewItem {
                    item.updateCutDimEffect()
                }
            }
            updateOutlineViewCutDimEffect(vc.outlineView)
        }
    }
    
    func clearCutItemsDimEffect() {
        let hadCutItems = !globalVar.cutItemPaths.isEmpty
        globalVar.cutItemPaths.removeAll()
        if hadCutItems {
            for vc in getAllViewControllers() {
                for item in vc.collectionView.visibleItems() {
                    if let item = item as? CustomCollectionViewItem {
                        item.updateCutDimEffect()
                    }
                }
                updateOutlineViewCutDimEffect(vc.outlineView)
            }
        }
    }
    
    private func updateOutlineViewCutDimEffect(_ outlineView: CustomOutlineView) {
        let visibleRange = outlineView.rows(in: outlineView.visibleRect)
        for row in visibleRange.location..<(visibleRange.location + visibleRange.length) {
            guard let rowView = outlineView.rowView(atRow: row, makeIfNecessary: false) else { continue }
            if let treeNode = outlineView.item(atRow: row) as? TreeNode {
                let isCut = globalVar.cutItemPaths.contains(treeNode.fullPath)
                let targetAlpha: CGFloat
                if isCut {
                    targetAlpha = 0.4
                } else if treeNode.isHidden {
                    targetAlpha = 0.5
                } else {
                    targetAlpha = 1.0
                }
                for col in 0..<outlineView.numberOfColumns {
                    if let cellView = rowView.view(atColumn: col) as? NSView {
                        cellView.alphaValue = targetAlpha
                    }
                }
            }
        }
    }
}
