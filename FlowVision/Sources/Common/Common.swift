//
//  Common.swift
//  FlowVision
//

import Foundation
import Cocoa

// 每次列表构建或目录缩略图搜索单独创建；仅在所属串行扫描中使用，不跨刷新缓存。
// Create one context per serial scan; never retain it in a model or global cache.
final class ICloudScanContext {
    enum DirectoryState {
        case local, ubiquitous, unknown
    }

    private var directoryStates: [URL: DirectoryState] = [:]
    private let readDirectoryState: (URL) -> DirectoryState
    private let fileContentAvailable: (URL) -> Bool

    init(readDirectoryState: @escaping (URL) -> DirectoryState = ICloudScanContext.readDirectoryState,
         fileContentAvailable: @escaping (URL) -> Bool = ICloudScanContext.fileContentAvailable) {
        self.readDirectoryState = readDirectoryState
        self.fileContentAvailable = fileContentAvailable
    }

    func directoryState(at url: URL) -> DirectoryState {
        if let state = directoryStates[url] { return state }
        let state = readDirectoryState(url)
        directoryStates[url] = state
        return state
    }

    func shouldSkipContentRead(at url: URL, resourceValues: URLResourceValues? = nil) -> Bool {
        return shouldSkipContentRead(at: url, resourceValues: resourceValues, visited: [])
    }

    func canReadAlias(at url: URL) -> Bool {
        return fileContentAvailable(url)
    }

    private func shouldSkipContentRead(at url: URL, resourceValues: URLResourceValues?, visited: Set<URL>) -> Bool {
        guard url.isFileURL, !visited.contains(url), visited.count < 16,
              let values = resourceValues ?? (try? url.resourceValues(forKeys: [.isDirectoryKey, .isAliasFileKey, .isSymbolicLinkKey])) else {
            return true
        }
        if values.isSymbolicLink == true || values.isAliasFile == true {
            var visited = visited
            visited.insert(url)
            let target: URL
            if values.isSymbolicLink == true {
                target = url.resolvingSymlinksInPath()
            } else {
                // 解析替身本身也可能读取内容，先检查替身，再检查实际目标。
                guard fileContentAvailable(url),
                      let resolved = try? URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting]) else { return true }
                target = resolved
            }
            return shouldSkipContentRead(at: target, resourceValues: nil, visited: visited)
        }
        guard let isDirectory = values.isDirectory else { return true }
        if isDirectory {
            // 子目录检查自身；不能继承父目录的非云结论。
            return directoryState(at: url) != .local
        }
        if directoryState(at: url.deletingLastPathComponent()) == .local { return false }
        return !fileContentAvailable(url)
    }

    static func readDirectoryState(at url: URL) -> DirectoryState {
        guard url.isFileURL, !url.path.hasPrefix("/VirtualFinderTagsFolder") else { return .unknown }
        // 新建 URL，避免 dirURLCache 中的资源值跨扫描沿用；链接路径按实际目录查询。
        let directoryURL = URL(fileURLWithPath: url.path).resolvingSymlinksInPath()
        let isExternal = VolumeManager.shared.isExternalVolume(directoryURL)
        let keys: Set<URLResourceKey> = isExternal ? [.isDirectoryKey] : [.isDirectoryKey, .isUbiquitousItemKey]
        guard let values = try? directoryURL.resourceValues(forKeys: keys), values.isDirectory == true else { return .unknown }
        // 保留外置卷既有的云属性跳过策略，但按每个真实目录判断。
        if isExternal { return .local }
        let isUbiquitous = values.isUbiquitousItem ?? FileManager.default.isUbiquitousItem(at: directoryURL)
        return isUbiquitous ? .ubiquitous : .local
    }

    static func fileContentAvailable(at url: URL) -> Bool {
        let fileURL = URL(fileURLWithPath: url.path)
        guard let values = try? fileURL.resourceValues(forKeys: [.isDirectoryKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
              let isDirectory = values.isDirectory else { return false }
        let isUbiquitous = values.isUbiquitousItem ?? FileManager.default.isUbiquitousItem(at: fileURL)
        if !isUbiquitous { return true }
        // 云目录即使显示 current，也不能保证内部图片已下载。
        return !isDirectory && values.ubiquitousItemDownloadingStatus == .current
    }
}

@propertyWrapper
struct Atomic<Value> {
    private var value: Value
    private let lock = NSLock()

    init(wrappedValue value: Value) {
        self.value = value
    }

    var wrappedValue: Value {
        get {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            value = newValue
        }
    }
}

class MyTimer{
    var intervalDict = Dictionary<String,DispatchTime>()
    var lock = NSLock()
    func intervalSafe(name: String, second: Double, execute: Bool = true) -> Bool {
        var result = false
        lock.lock()
        if intervalDict[name] != nil {
            let lastTime = intervalDict[name]!.uptimeNanoseconds
            let nowTime = DispatchTime.now().uptimeNanoseconds
            let nanoTime = nowTime - lastTime
            let timeInterval = Double(nanoTime) / 1_000_000_000
            if(timeInterval>=second){
                if execute {
                    intervalDict[name] = DispatchTime.now()
                }
                result = true
            }
        }else{
            if execute {
                intervalDict[name] = DispatchTime.now()
            }else{
                intervalDict[name] = DispatchTime.init(uptimeNanoseconds: 0)
            }
            result = true
        }
        lock.unlock()
        return result
    }
//    func reset(name: String, second: Double) {
//        lock.lock()
//        intervalDict[name] = DispatchTime.now()
//        lock.unlock()
//    }
}

class ExecutionTimer {
    private var startTime: CFAbsoluteTime?
    
    func start() {
        startTime = CFAbsoluteTimeGetCurrent()
    }
    
    func stop() -> TimeInterval? {
        guard let startTime = startTime else {
            log("Timer was not started.")
            return nil
        }
        
        let timeElapsed = CFAbsoluteTimeGetCurrent() - startTime
        self.startTime = nil // Reset start time
        return timeElapsed
    }
}

extension UserDefaults {
//    // 存储 String 类型的 RawRepresentable 枚举
//    func setEnum<T: RawRepresentable>(_ value: T, forKey key: String) where T.RawValue == String {
//        self.set(value.rawValue, forKey: key)
//    }
//    
//    // 读取 String 类型的 RawRepresentable 枚举
//    func enumValue<T: RawRepresentable>(forKey key: String) -> T? where T.RawValue == String {
//        guard let rawValue = self.string(forKey: key) else {
//            return nil
//        }
//        return T(rawValue: rawValue)
//    }
    
//    // 存储 Int 类型的 RawRepresentable 枚举
//    func setEnum<T: RawRepresentable>(_ value: T, forKey key: String) where T.RawValue == Int {
//        self.set(value.rawValue, forKey: key)
//    }
//    
//    // 读取 Int 类型的 RawRepresentable 枚举
//    func enumValue<T: RawRepresentable>(forKey key: String) -> T? where T.RawValue == Int {
//        let rawValue = self.integer(forKey: key)
//        return T(rawValue: rawValue)
//    }
    
    // 存储 Int 类型的 RawRepresentable 枚举
    // Store RawRepresentable enum with Int raw value
    func setEnum<T: RawRepresentable>(_ value: T, forKey key: String) where T.RawValue == Int {
        self.set(value.rawValue, forKey: key)
    }
    
    // 读取 Int 类型的 RawRepresentable 枚举
    // Read RawRepresentable enum with Int raw value
    func enumValue<T: RawRepresentable>(forKey key: String) -> T? where T.RawValue == Int {
        let rawValue = self.object(forKey: key) as? Int
        return rawValue.flatMap { T(rawValue: $0) }
    }
}

// URL(fileURLWithPath:) may change NFC to NFD. Keep the raw path's spelling when encoding it.
func fileURLPreservingUnicode(path: String) -> URL? {
    var components = URLComponents()
    components.scheme = "file"
    components.host = ""
    components.path = path.hasPrefix("/") ? path : FileManager.default.currentDirectoryPath + "/" + path
    return components.url
}

extension URL {
    // Resolve externally supplied paths to the spelling returned by the filesystem, not to NFC/NFD.
    // Unsupported volumes or missing files retain the supplied URL.
    func resolvingActualFilePath() -> URL {
        guard isFileURL,
              let values = try? resourceValues(forKeys: [.canonicalPathKey]),
              let path = values.allValues[.canonicalPathKey] as? String,
              let url = fileURLPreservingUnicode(path: path) else { return self }
        return hasDirectoryPath ? url.appendingPathComponent("", isDirectory: true) : url
    }
}

func getFileSchemeAbsPath(_ path: String) -> String {
    guard !path.isEmpty else { return "" }
    // Only file:// strings are URL-encoded. A raw filename may contain a literal "%20".
    let url = path.hasPrefix("file://") ? URL(string: path) : fileURLPreservingUnicode(path: path)
    return url?.absoluteString ?? ""
}

func getFileSchemeAbsParentFolderPath(_ path: String) -> String {
    let encodedPath = getFileSchemeAbsPath(path)
    guard !encodedPath.isEmpty, let url = URL(string: encodedPath) else { return "" }
    return url.deletingLastPathComponent().absoluteString
}

func attributedStringWithSymbols(_ symbols: [String]) -> NSAttributedString {
    let attributedString = NSMutableAttributedString()
    
    for symbol in symbols {
        if let symbolImage = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            let attachment = NSTextAttachment()
            attachment.image = symbolImage
            
            // 调整图片高度以使其居中
            // Adjust image height to center it
            let imageString = NSAttributedString(attachment: attachment)
            let mutableImageString = NSMutableAttributedString(attributedString: imageString)
            let paragraphStyle = NSMutableParagraphStyle()
            paragraphStyle.alignment = .center
            mutableImageString.addAttribute(.paragraphStyle, value: paragraphStyle, range: NSRange(location: 0, length: imageString.length))
            
            attributedString.append(mutableImageString)
            
            // 添加一些间距
            // Add some spacing
            attributedString.append(NSAttributedString(string: ""))
        }
    }
    
    return attributedString
}

func isCommandKeyPressed() -> Bool {
    if let currentEvent = NSApp.currentEvent {
        return currentEvent.modifierFlags.contains(.command)
    }
    return false
}

func isControlKeyPressed() -> Bool {
    if let currentEvent = NSApp.currentEvent {
        return currentEvent.modifierFlags.contains(.control)
    }
    return false
}

func isShiftKeyPressed() -> Bool {
    if let currentEvent = NSApp.currentEvent {
        return currentEvent.modifierFlags.contains(.shift)
    }
    return false
}

func isOptionKeyPressed() -> Bool {
    if let currentEvent = NSApp.currentEvent {
        return currentEvent.modifierFlags.contains(.option)
    }
    return false
}

func showConfirmation(title: String, message: String, confirmButtonText: String? = nil, cancelButtonText: String? = nil) -> Bool {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = message
    alert.alertStyle = .warning
    alert.addButton(withTitle: confirmButtonText ?? NSLocalizedString("OK", comment: "确定"))
    alert.addButton(withTitle: cancelButtonText ?? NSLocalizedString("Cancel", comment: "取消"))
    alert.icon = NSImage(named: NSImage.cautionName)
    let StoreIsKeyEventEnabled = getMainViewController()?.publicVar.isKeyEventEnabled
    getMainViewController()?.publicVar.isKeyEventEnabled = false
    let response = alert.runModal()
    getMainViewController()?.publicVar.isKeyEventEnabled = StoreIsKeyEventEnabled ?? true
    return response == .alertFirstButtonReturn
}

func showAlert(message: String) {
    let alert = NSAlert()
    alert.messageText = message
    alert.alertStyle = .warning
    alert.addButton(withTitle: NSLocalizedString("OK", comment: "确定"))
    alert.icon = NSImage(named: NSImage.cautionName)
    let StoreIsKeyEventEnabled = getMainViewController()?.publicVar.isKeyEventEnabled
    getMainViewController()?.publicVar.isKeyEventEnabled = false
    alert.runModal()
    getMainViewController()?.publicVar.isKeyEventEnabled = StoreIsKeyEventEnabled ?? true
}

func showInformation(title: String, message: String) {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = message
    alert.alertStyle = .informational
    alert.addButton(withTitle: NSLocalizedString("OK", comment: "确定"))
    alert.icon = NSImage(named: NSImage.infoName)
    let StoreIsKeyEventEnabled = getMainViewController()?.publicVar.isKeyEventEnabled
    getMainViewController()?.publicVar.isKeyEventEnabled = false
    alert.runModal()
    getMainViewController()?.publicVar.isKeyEventEnabled = StoreIsKeyEventEnabled ?? true
}

func showInformationLongDeprecate(title: String, message: String, width: CGFloat = 400) {
    let alert = NSAlert()
    alert.messageText = title
    // alert.informativeText = message
    alert.alertStyle = .informational
    alert.addButton(withTitle: NSLocalizedString("OK", comment: "确定"))
    alert.icon = NSImage(named: NSImage.infoName)
    
    // 设置对话框宽度
    // Set dialog width
    let textField = NSTextView()
    textField.isEditable = false
    textField.backgroundColor = .clear
    textField.isSelectable = true
    textField.textColor = NSColor.headerTextColor
    
    // 创建段落样式并设置行间距
    // Create paragraph style and set line spacing
    let paragraphStyle = NSMutableParagraphStyle()
    // 设置行间距
    // Set line spacing
    paragraphStyle.lineSpacing = 1.2
    
    // 使用富文本设置内容和样式
    // Use rich text to set content and style
    let attributedString = NSAttributedString(
        string: message,
        attributes: [
            .font: NSFont.systemFont(ofSize: 11.5),
            .foregroundColor: NSColor.headerTextColor,
            .paragraphStyle: paragraphStyle
        ]
    )
    textField.textStorage?.setAttributedString(attributedString)
    
    textField.isVerticallyResizable = true
    textField.isHorizontallyResizable = false
    textField.textContainer?.widthTracksTextView = true
    textField.textContainer?.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
    
    // 计算文本高度
    // Calculate text height
    let contentSize = textField.layoutManager?.usedRect(for: textField.textContainer!).size ?? .zero
    // 设置最小50和最大600的高度限制
    // Set minimum 50 and maximum 600 height limit
    let height = min(max(contentSize.height, 50), 600)
    
    textField.frame = NSRect(x: 0, y: 0, width: width, height: height)
    alert.accessoryView = textField
    
    let StoreIsKeyEventEnabled = getMainViewController()?.publicVar.isKeyEventEnabled
    getMainViewController()?.publicVar.isKeyEventEnabled = false
    alert.runModal()
    getMainViewController()?.publicVar.isKeyEventEnabled = StoreIsKeyEventEnabled ?? true
}

func showInformationLong(title: String, message: String, width: CGFloat = 400) {
    let attributedMessage = parseSimpleMarkup(message, fontSize: 11.5)
    showInformationLong(title: title, attributedMessage: attributedMessage, width: width)
}

/// 解析简单标记文本，支持 **加粗**
func parseSimpleMarkup(_ text: String, fontSize: CGFloat) -> NSAttributedString {
    let paragraphStyle = NSMutableParagraphStyle()
    paragraphStyle.lineSpacing = 1.2
    let baseAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: fontSize),
        .foregroundColor: NSColor.headerTextColor,
        .paragraphStyle: paragraphStyle
    ]
    let boldAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.boldSystemFont(ofSize: fontSize),
        .foregroundColor: NSColor.headerTextColor,
        .paragraphStyle: paragraphStyle
    ]
    
    let result = NSMutableAttributedString()
    let scanner = Scanner(string: text)
    scanner.charactersToBeSkipped = nil
    
    while !scanner.isAtEnd {
        if let plain = scanner.scanUpToString("**") {
            result.append(NSAttributedString(string: plain, attributes: baseAttributes))
        }
        if scanner.scanString("**") != nil {
            if let bold = scanner.scanUpToString("**") {
                result.append(NSAttributedString(string: bold, attributes: boldAttributes))
                scanner.scanString("**")
            }
        }
    }
    return result
}

func showInformationLong(title: String, attributedMessage: NSAttributedString, width: CGFloat = 400) {
    let alert = NSAlert()
    alert.messageText = title
    alert.alertStyle = .informational
    alert.addButton(withTitle: NSLocalizedString("OK", comment: "确定"))
    alert.icon = NSImage(named: NSImage.infoName)
    
    // 创建滚动视图
    // Create scroll view
    let scrollView = NSScrollView()
    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = false
    scrollView.autohidesScrollers = true
    // 设置滚动视图背景为透明
    // Set scroll view background to transparent
    scrollView.drawsBackground = false
    
    // 设置文本视图
    // Set up text view
    let textField = NSTextView(frame: NSRect(x: 0, y: 0, width: width - 20, height: 0))
    textField.isEditable = false
    // 设置文本视图背景为透明
    // Set text view background to transparent
    textField.backgroundColor = .clear
    // 确保文本视图不绘制背景
    // Ensure text view doesn't draw background
    textField.drawsBackground = false
    textField.isSelectable = true
    textField.textColor = NSColor.headerTextColor
    
    textField.textStorage?.setAttributedString(attributedMessage)
    
    // 配置文本视图容器
    // Configure text view container
    textField.isVerticallyResizable = true
    textField.isHorizontallyResizable = false
    textField.textContainer?.widthTracksTextView = true
    textField.textContainer?.containerSize = NSSize(width: width - 20, height: CGFloat.greatestFiniteMagnitude)
    textField.layoutManager?.ensureLayout(for: textField.textContainer!)
    
    // 设置滚动视图的大小
    // Set scroll view size
    let contentSize = textField.layoutManager?.usedRect(for: textField.textContainer!).size ?? .zero
    // 添加一点额外的高度来防止不必要的滚动条
    // Add a bit of extra height to prevent unnecessary scrollbar
    // 添加5个点的额外空间
    // Add 5 points of extra space
    let height = min(max(contentSize.height + 5, 50), 300)
    scrollView.frame = NSRect(x: 0, y: 0, width: width, height: height)
    
    // 设置文本视图的frame，同样添加额外空间
    // Set text view frame, also add extra space
    textField.frame = NSRect(x: 0, y: 0, width: width - 20, height: contentSize.height + 5)
    
    // 设置滚动视图
    // Set up scroll view
    scrollView.documentView = textField
    
    // 设置为警告框的附件视图
    // Set as alert accessory view
    alert.accessoryView = scrollView
    
    let StoreIsKeyEventEnabled = getMainViewController()?.publicVar.isKeyEventEnabled
    getMainViewController()?.publicVar.isKeyEventEnabled = false
    alert.runModal()
    getMainViewController()?.publicVar.isKeyEventEnabled = StoreIsKeyEventEnabled ?? true
}

func showInformationCopy(title: String, message: String) {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = message
    alert.alertStyle = .informational
    alert.addButton(withTitle: NSLocalizedString("Copy", comment: "复制"))
    alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "取消"))
    alert.icon = NSImage(named: NSImage.infoName)
    
    let StoreIsKeyEventEnabled = getMainViewController()?.publicVar.isKeyEventEnabled
    getMainViewController()?.publicVar.isKeyEventEnabled = false
    let response = alert.runModal()
    getMainViewController()?.publicVar.isKeyEventEnabled = StoreIsKeyEventEnabled ?? true

    if response == .alertFirstButtonReturn {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(message, forType: .string)
    } else if response == .alertSecondButtonReturn {
        // cancel
    }
}

//// 接受字符串路径的函数
// func isExternalVolume(_ path: String) -> Bool {
//    // 将字符串路径转换为URL
//    guard var url = URL(string: path) else {
//        return false
//    }
//
//    // 如果URL没有scheme，则将其视作文件路径
//    if url.scheme == nil {
//        url = URL(fileURLWithPath: path)
//    }
//
//    // 标准化URL路径
//    let standardizedPath = url.standardized.path
//
//    // 检查路径是否以/Volumes/开头
//    return standardizedPath.hasPrefix("/Volumes/")
// }
//
//// 接受URL路径的函数
// func isExternalVolume(_ url: URL) -> Bool {
//    // 标准化URL路径
//    let standardizedPath = url.standardized.path
//
//    // 检查路径是否以/Volumes/开头
//    return standardizedPath.hasPrefix("/Volumes/")
// }

func getDirectoryPath(_ path: String) -> String {
    if path.hasPrefix("file://") {
        let url = URL(string: path)!
        return url.deletingLastPathComponent().absoluteString
    } else {
        return (path as NSString).deletingLastPathComponent
    }
}


class VolumeManager {
    static let shared = VolumeManager()
    private var externalVolumes: [URL] = []
    private let fileManager = FileManager.default
    private let keys: [URLResourceKey] = [.volumeNameKey, .volumeIsRemovableKey, .volumeIsInternalKey]
    private let lock = NSLock()
    private var timer = MyTimer()
    
    private init() {
        self.updateExternalVolumes()
    }
    
    func updateExternalVolumes() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        
        if !timer.intervalSafe(name: "updateExternalVolumes", second: 1) {
            return false
        }
        
        // log("======updateExternalVolumes=====")
        
        externalVolumes = []
        if let urls = fileManager.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) {
            for url in urls {
                do {
                    let resourceValues = try url.resourceValues(forKeys: Set(keys))
                    if let isInternal = resourceValues.volumeIsInternal {
                        if !isInternal {
                            externalVolumes.append(url)
                        }
                    }else{
                        externalVolumes.append(url)
                    }
                } catch {
                    log("Error retrieving resource values: \(error)")
                }
            }
        } else {
            log("No mounted volumes found.")
        }
        return true
    }
    
    func isExternalVolume(_ path: String) -> Bool {
        let url: URL?
        if path.hasPrefix("/") {
            url = fileURLPreservingUnicode(path: path)
        } else {
            url = URL(string: path)
        }
        // 空值、相对路径、HTTP/SMB URL：返回 false
        guard let url, url.isFileURL, url.path.hasPrefix("/") else { return false }
        return isExternalVolume(url)
    }
    
    func isExternalVolume(_ url: URL) -> Bool {
        let standardizedPath = url.standardized.path
        
        lock.lock()
        let volumes = externalVolumes
        lock.unlock()
        
        for volumeURL in volumes {
            if standardizedPath.hasPrefix(volumeURL.standardized.path) {
                return true
            }
        }
        
        // 更新外置卷列表并再检查一次
        // Update external volume list and check again
        if updateExternalVolumes() {
            lock.lock()
            let updatedVolumes = externalVolumes
            lock.unlock()
            
            for volumeURL in updatedVolumes {
                if standardizedPath.hasPrefix(volumeURL.standardized.path) {
                    return true
                }
            }
        }

        return false
    }
    
    func getExternalVolumes() -> [URL] {
        updateExternalVolumes()
        return externalVolumes
    }
}

func requestAppleEventsPermission() -> Bool {
    let appleEventDescriptor = NSAppleEventDescriptor(bundleIdentifier: "com.apple.finder")
    let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEOpenDocuments), targetDescriptor: appleEventDescriptor, returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    
    var error: NSDictionary?
    
    // 使用NSAppleScript来执行Apple事件
    // Use NSAppleScript to execute Apple events
    let script = NSAppleScript(source: """
        tell application "Finder"
            get name of startup disk
        end tell
    """)
    
    if let script = script {
        let result = script.executeAndReturnError(&error)
        
        if let error = error {
            log("Failed to request automation permission: \(error)", level: .warn)
            // Request automation permission failed
        } else {
            log("Successfully requested automation permission: \(result.stringValue ?? "")")
            // Request automation permission succeeded
            return true
        }
    } else {
        log("Unable to create AppleScript instance", level: .error)
        // Unable to create AppleScript instance
    }
    
    return false
}

class PrintView: NSView {
    var contentToPrint: NSView?

    init(content: NSView) {
        self.contentToPrint = content
        super.init(frame: content.frame)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let contentToPrint = contentToPrint else { return }
        
        // 保存当前图形上下文状态
        // Save current graphics context state
        let graphicsContext = NSGraphicsContext.current?.cgContext
        graphicsContext?.saveGState()
        
        // 判断是否需要翻转
        // Determine if flipping is needed
        if !(contentToPrint is NSImageView) {
            // 翻转和变换坐标系
            // Flip and transform coordinate system
            graphicsContext?.translateBy(x: 0, y: contentToPrint.bounds.height)
            graphicsContext?.scaleBy(x: 1.0, y: -1.0)
        }
        
        // 绘制内容
        // Draw content
        contentToPrint.layer?.render(in: graphicsContext!)
        
        // 恢复图形上下文状态
        // Restore graphics context state
        graphicsContext?.restoreGState()
    }
}

func printContent(_ content: NSView) {
    let printView = PrintView(content: content)
    let printInfo = NSPrintInfo.shared
    printInfo.horizontalPagination = .fit
    printInfo.verticalPagination = .fit

    let printOperation = NSPrintOperation(view: printView, printInfo: printInfo)
    printOperation.printPanel.options.insert(.showsPaperSize)
    printOperation.printPanel.options.insert(.showsOrientation)
    printOperation.printPanel.options.insert(.showsScaling)
    printOperation.run()
}

func captureSnapshotDeprecated(of view: NSView) -> NSView? {
    guard let bitmapRep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
    view.cacheDisplay(in: view.bounds, to: bitmapRep)
    
    let snapshotView = NSImageView(frame: view.bounds)
    snapshotView.image = NSImage(size: view.bounds.size)
    snapshotView.image?.addRepresentation(bitmapRep)
    return snapshotView
}

func captureSnapshotDeprecated2(of view: NSView) -> NSView? {
    // 创建一个新的NSImageView作为快照容器
    // Create a new NSImageView as snapshot container
    let snapshotView = NSImageView(frame: view.bounds)
    
    // 创建一个位图上下文来渲染视图
    // Create a bitmap context to render the view
    let image = NSImage(size: view.bounds.size)
    image.lockFocus()
    
    if let context = NSGraphicsContext.current?.cgContext {
        // 保存上下文状态
        // Save context state
        context.saveGState()
        
        // 判断是否需要翻转坐标系
        // Determine if coordinate system needs to be flipped
        if !(view is NSImageView) {
            context.translateBy(x: 0, y: view.bounds.height)
            context.scaleBy(x: 1.0, y: -1.0)
        }
        
        // 使用layer渲染视图内容
        // Use layer to render view content
        view.layer?.render(in: context)
        
        // 恢复上下文状态
        // Restore context state
        context.restoreGState()
    }
    
    image.unlockFocus()
    
    // 设置快照图像
    // Set snapshot image
    snapshotView.image = image
    
    return snapshotView
}

func captureSnapshot(of view: NSView) -> NSView? {
    guard let window = view.window else { return nil }
    
    // 将视图坐标转换为屏幕坐标
    // Convert view coordinates to screen coordinates
    let rect = view.convert(view.bounds, to: nil)
    var screenRect = window.convertToScreen(rect)

    // 向外取整屏幕边界，并按同一范围显示，允许边缘略大以避免截图错位
    // Capture and display the same enclosing integral area, allowing slightly larger edges
    screenRect = screenRect.integral
    let snapshotFrame = view.convert(window.convertFromScreen(screenRect), from: nil)
    guard !snapshotFrame.isEmpty else { return nil }

    // 所有视图都需要从AppKit屏幕坐标转换为Quartz屏幕坐标，包括上方窗格
    // Convert every view from AppKit to Quartz screen coordinates, including upper panes
    if let screen = NSScreen.screens.first {
        screenRect.origin.y = screen.frame.maxY - screenRect.maxY
    }

    // 获取当前窗口的windowNumber
    // Get current window's windowNumber
    let windowID = window.windowNumber
    
    // 只捕获指定窗口的内容
    // Only capture content of specified window
    // 改为只包含指定窗口
    // Changed to only include specified window
    // 指定窗口ID
    // Specify window ID
    guard let cgImage = CGWindowListCreateImage(
        screenRect,
        .optionIncludingWindow,
        CGWindowID(windowID),
        .bestResolution
    ) else { return nil }
    
    let image = NSImage(cgImage: cgImage, size: snapshotFrame.size)
    
    // 保存图片用于调试
    // Save image for debugging
//        if let tiffData = image.tiffRepresentation,
//           let bitmapImage = NSBitmapImageRep(data: tiffData),
//           let pngData = bitmapImage.representation(using: .png, properties: [:]) {
//            try? pngData.write(to: URL(fileURLWithPath: "/tmp/snapshot.png"))
//        }
    
    let snapshotView = NSImageView(frame: snapshotFrame)
    snapshotView.imageScaling = .scaleNone
    snapshotView.image = image
    return snapshotView
}

func triggerFinderSound() {
    let fileManager = FileManager.default
    
    do {
        // 获取应用支持目录路径
        // Get application support directory path
        let appSupportDirectory = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        
        // 创建应用专用目录
        // Create application-specific directory
        let appDirectory = appSupportDirectory.appendingPathComponent("FlowVision", isDirectory: true)
        if !fileManager.fileExists(atPath: appDirectory.path) {
            try fileManager.createDirectory(at: appDirectory, withIntermediateDirectories: true, attributes: nil)
        }
        
        // 创建临时文件路径
        // Create temporary file path
        let tempFilePath = appDirectory.appendingPathComponent("TempFileForSound.txt")
        
        // 创建临时文件
        // Create temporary file
        if !fileManager.fileExists(atPath: tempFilePath.path) {
            fileManager.createFile(atPath: tempFilePath.path, contents: nil, attributes: nil)
        }
        
        // 使用 AppleScript 移动文件以触发 Finder 提示音
        // Use AppleScript to move file to trigger Finder sound
        let script = """
        tell application "Finder"
            try
                set tempFile to POSIX file "\(tempFilePath.path)" as alias
                -- 移动文件到自身位置以触发提示音
                -- Move file to its own location to trigger sound
                move tempFile to container of tempFile
            end try
        end tell
        """
        
        // 执行 AppleScript
        // Execute AppleScript
        var error: NSDictionary?
        if let scriptObject = NSAppleScript(source: script) {
            scriptObject.executeAndReturnError(&error)
            if let error = error {
                log("AppleScript Error: \(error)")
            }
        }
    } catch {
        log("Error setting up directories: \(error)")
    }
}

func resolveRelativePath(basePath: String, relativePath: String) -> String? {
    // Both arguments are raw filesystem paths, already decoded at the input boundary.
    var base = basePath
    var relative = relativePath
    
    // 处理波浪号(~)表示用户主目录
    // Handle tilde (~) representing user home directory
    if relative.hasPrefix("~") {
        let homeDir = FileManager.default.homeDirectoryForCurrentUser.path
        relative = relative.replacingOccurrences(of: "~", with: homeDir, options: [.anchored])
    }
    
    // 如果相对路径以/开头,则直接返回
    // If relative path starts with /, return directly
    if relative.hasPrefix("/") {
        return relative
    }
    
    // 确保基础路径不以/结尾
    // Ensure base path doesn't end with /
    if base.hasSuffix("/") {
        base = String(base.dropLast())
    }
    
    // 将路径分割成组件
    // Split path into components
    var components = base.split(separator: "/").map(String.init)
    let relativeComponents = relative.split(separator: "/").map(String.init)
    
    // 处理每个相对路径组件
    // Process each relative path component
    for component in relativeComponents {
        switch component {
        case "..":
            if !components.isEmpty {
                components.removeLast()
            } else {
                // 试图超出根目录
                // Attempting to go beyond root directory
                return nil
            }
        case ".", "":
            continue
        default:
            components.append(component)
        }
    }
    
    // 重新组合路径
    // Recombine path
    let resolvedPath = "/" + components.joined(separator: "/")
    
    // 如果原始相对路径以/结尾,则保留
    // If original relative path ends with /, keep it
    let shouldAddSlash = relative.hasSuffix("/")
    return resolvedPath + (shouldAddSlash ? "/" : "")
}

/// RTL时将容器内fixedFrame子视图转为Auto Layout（leading排列），自然支持RTL镜像
/// 非RTL时不执行任何操作
/// Convert fixedFrame subviews to Auto Layout with leading anchors for proper RTL support.
/// No-op when not RTL.
func convertToLeadingLayoutForRTL(_ container: NSView) {
    guard container.userInterfaceLayoutDirection == .rightToLeft else { return }
    guard !container.subviews.isEmpty else { return }

    // 按原始x坐标排序，保持LTR下的逻辑顺序
    // Sort by original x to preserve logical order from LTR
    let sorted = container.subviews.sorted { $0.frame.origin.x < $1.frame.origin.x }

    // 先记录原始frame信息，再切换到Auto Layout
    // Record original frames before switching to Auto Layout
    let frames = sorted.map { $0.frame }
    for subview in sorted {
        subview.translatesAutoresizingMaskIntoConstraints = false
    }

    for (i, subview) in sorted.enumerated() {
        let frame = frames[i]
        subview.widthAnchor.constraint(equalToConstant: frame.width).isActive = true
        subview.heightAnchor.constraint(equalToConstant: frame.height).isActive = true
        subview.centerYAnchor.constraint(equalTo: container.centerYAnchor).isActive = true

        if i == 0 {
            let leadingGap = frame.origin.x
            subview.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: leadingGap).isActive = true
        } else {
            let gap = frame.origin.x - frames[i - 1].maxX
            subview.leadingAnchor.constraint(equalTo: sorted[i - 1].trailingAnchor, constant: gap).isActive = true
        }
    }
}

// 将汉字转换为全拼
// Convert Chinese characters to full pinyin
func chineseToFullPinyin(_ chinese: String) -> String {
    let mutableString = NSMutableString(string: chinese) as CFMutableString
    // 将汉字转换为拼音
    // Convert Chinese characters to pinyin
    if CFStringTransform(mutableString, nil, kCFStringTransformMandarinLatin, false) {
        // 去除声调
        // Remove tone marks
        CFStringTransform(mutableString, nil, kCFStringTransformStripDiacritics, false)
    }
    return mutableString as String
}

// 将汉字转换为拼音首字母
// Convert Chinese characters to pinyin initials
func chineseToPinyinInitials(_ chinese: String) -> String {
    let mutableString = NSMutableString(string: chinese) as CFMutableString
    // 将汉字转换为拼音
    // Convert Chinese characters to pinyin
    if CFStringTransform(mutableString, nil, kCFStringTransformMandarinLatin, false) {
        // 去除声调
        // Remove tone marks
        CFStringTransform(mutableString, nil, kCFStringTransformStripDiacritics, false)
    }
    
    // 获取每个拼音的首字母
    // Get first letter of each pinyin
    let pinyinString = mutableString as String
    let words = pinyinString.components(separatedBy: " ")
    let initials = words.compactMap { $0.first }.map { String($0) }
    
    return initials.joined()
}

// 判断字符是否为汉字
// Determine if character is Chinese
func isChineseCharacter(_ character: Character) -> Bool {
    return character.unicodeScalars.allSatisfy { $0.properties.isIdeographic }
}

// 处理字符串，转换其中的汉字部分
// Process string, convert Chinese character parts
func convertToPinyin(_ input: String, toPinyinFull: Bool) -> String {
    var result = ""
    var currentChineseSegment = ""
    
    for character in input {
        if isChineseCharacter(character) {
            currentChineseSegment.append(character)
        } else {
            // Convert current Chinese segment if exists
            if !currentChineseSegment.isEmpty {
                if toPinyinFull {
                    result += chineseToFullPinyin(currentChineseSegment).replacingOccurrences(of: " ", with: "")
                } else {
                    result += chineseToPinyinInitials(currentChineseSegment)
                }
                currentChineseSegment = ""
            }
            // Append non-Chinese character directly
            result.append(character)
        }
    }
    
    // Handle any remaining Chinese segment
    if !currentChineseSegment.isEmpty {
        if toPinyinFull {
            result += chineseToFullPinyin(currentChineseSegment).replacingOccurrences(of: " ", with: "")
        } else {
            result += chineseToPinyinInitials(currentChineseSegment)
        }
    }
    
    return result
}
