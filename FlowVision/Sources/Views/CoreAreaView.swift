//
//  CoreAreaView.swift
//  FlowVision
//

import Foundation
import Cocoa

class CoreAreaView: NSView {
    
    var infoView: InfoView!
    var cannotBeCleard: Bool = true
    
    private let dropHighlightView = PaneDropHighlightView()

    private var scanProgressView: NSView?
    private var scanProgressLabel: NSTextField?
    var onScanCancel: (() -> Void)?
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonInit()
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }
    
    private func commonInit() {
        infoView = InfoView(frame: .zero)
        infoView.setupView(fontSize: 20, fontWeight: .light, cornerRadius: 6.0, edge: (18,8))
        infoView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(infoView)
        NSLayoutConstraint.activate([
            infoView.centerXAnchor.constraint(equalTo: self.centerXAnchor),
            infoView.centerYAnchor.constraint(equalTo: self.centerYAnchor)
        ])
    }
    
    func showInfo(_ info: String, timeOut: Double = 1.0, duration: Double = INFO_VIEW_DURATION, cannotBeCleard: Bool) {
        infoView.showInfo(text: info, timeOut: timeOut, duration: duration)
        self.cannotBeCleard = cannotBeCleard
    }
    
    func hideInfo(force: Bool = false, duration: Double = INFO_VIEW_DURATION) {
        if !self.cannotBeCleard || force {
            infoView.hide(duration: duration)
        }
    }
    
    // MARK: - Scan Progress Overlay
    
    func showScanProgress(_ message: String) {
        if scanProgressView == nil {
            setupScanProgressView()
        }
        scanProgressLabel?.stringValue = message
        
        guard let overlay = scanProgressView, overlay.isHidden else { return }
        overlay.isHidden = false
        overlay.alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            overlay.animator().alphaValue = 1.0
        }
    }
    
    func hideScanProgress(delayed: Double = 0) {
        guard let overlay = scanProgressView, !overlay.isHidden else { return }
        let hide = { [weak self] in
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.3
                overlay.animator().alphaValue = 0
            }) {
                overlay.isHidden = true
                overlay.removeFromSuperview()
                self?.scanProgressView = nil
                self?.scanProgressLabel = nil
            }
        }
        if delayed > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + delayed) { hide() }
        } else {
            hide()
        }
    }
    
    private func setupScanProgressView() {
        let container = NSView()
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(0.82).cgColor
        container.layer?.cornerRadius = 8
        container.translatesAutoresizingMaskIntoConstraints = false
        
        let label = NSTextField(labelWithString: "")
        label.textColor = .white
        label.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.translatesAutoresizingMaskIntoConstraints = false
        
        let cancelBtn = ClickableLabel(title: NSLocalizedString("Cancel", comment: "取消")) { [weak self] in
            self?.onScanCancel?()
            self?.hideScanProgress()
        }
        cancelBtn.translatesAutoresizingMaskIntoConstraints = false
        
        container.addSubview(label)
        container.addSubview(cancelBtn)
        addSubview(container)
        
        NSLayoutConstraint.activate([
            container.trailingAnchor.constraint(equalTo: self.trailingAnchor, constant: -16),
            container.bottomAnchor.constraint(equalTo: self.bottomAnchor, constant: -16),
            container.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
            
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            label.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            
            cancelBtn.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 12),
            cancelBtn.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -10),
            cancelBtn.topAnchor.constraint(equalTo: container.topAnchor, constant: 8),
            cancelBtn.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),
        ])
        
        container.isHidden = true
        scanProgressView = container
        scanProgressLabel = label
    }
    
    override func awakeFromNib() {
        super.awakeFromNib()
        registerForDraggedTypes([.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
        // Trackpad touches
        allowedTouchTypes.insert(.indirect)
    }
    
    // 进入、悬停和放下使用同一套判断，避免光标允许但实际执行另一种操作。
    private func dropOperation(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let controller = getViewController(self) else { return [] }
        let pasteboard = sender.draggingPasteboard
        let urls = (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        let allowed = sender.draggingSourceOperationMask
        if controller.publicVar.isInLargeView {
            guard !urls.isEmpty else { return [] }
            // 大图模式只是打开文件，不移动来源文件。
            return allowed.contains(.link) ? .link : (allowed.contains(.copy) ? .copy : [])
        }
        if let source = sender.draggingSource as? CustomCollectionView, source === controller.collectionView {
            return []
        }
        guard let destination = dropDestination(controller) else { return [] }
        if pasteboard.canReadObject(forClasses: [NSFilePromiseReceiver.self], options: nil) {
            return allowed.contains(.copy) ? .copy : []
        }
        guard !urls.isEmpty else { return [] }
        let wantsCopy = isOptionKeyPressed() && !isCommandKeyPressed()
        let operation: NSDragOperation = wantsCopy ? .copy : (allowed.contains(.move) ? .move : .copy)
        guard allowed.contains(operation) else { return [] }
        // 同目录移动没有效果；复制仍交给原有的重名处理。
        if operation == .move && urls.allSatisfy({
            $0.deletingLastPathComponent().standardizedFileURL == destination.standardizedFileURL
        }) { return [] }
        return operation
    }

    private func dropDestination(_ controller: ViewController) -> URL? {
        controller.fileDB.lock()
        let folder = controller.fileDB.curFolder
        controller.fileDB.unlock()
        guard let url = URL(string: folder), url.isFileURL else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else { return nil }
        return url
    }

    private func updateDropHighlight(_ sender: NSDraggingInfo) -> NSDragOperation {
        let operation = dropOperation(sender)
        let highlighted = !operation.isEmpty && getViewController(self)?.isInSplitLayout == true
        dropHighlightView.isHidden = !highlighted
        if highlighted {
            dropHighlightView.frame = bounds
            dropHighlightView.autoresizingMask = [.width, .height]
            addSubview(dropHighlightView, positioned: .above, relativeTo: nil)
        }
        return operation
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        return updateDropHighlight(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        return updateDropHighlight(sender)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        dropHighlightView.isHidden = true
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        dropHighlightView.isHidden = true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dropHighlightView.isHidden = true
        let operation = dropOperation(sender)
        guard !operation.isEmpty, let controller = getViewController(self) else { return false }
        let pasteboard = sender.draggingPasteboard
        if controller.publicVar.isInLargeView {
            guard let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else { return false }
            controller.handleDraggedFiles(urls)
            return true
        }
        guard let destination = dropDestination(controller) else { return false }
        if pasteboard.canReadObject(forClasses: [NSFilePromiseReceiver.self], options: nil) {
            return controller.handleFilePromiseDrop(targetURL: destination, pasteboard: pasteboard)
        }
        if operation == .copy {
            // 拖放有自己的操作类型，不能被之前剪贴板中的剪切状态改成移动。
            globalVar.isCutMode = false
            controller.clearCutItemsDimEffect()
            controller.handlePaste(targetURL: destination, pasteboard: pasteboard)
        } else {
            controller.handleMove(targetURL: destination, pasteboard: pasteboard)
        }
        return true
    }

    override func otherMouseDown(with event: NSEvent) {
        // back
        if event.buttonNumber == 3 {
            if let viewController = getViewController(self) {
                if viewController.publicVar.isInLargeView{
                    viewController.previousLargeImage()
                }else{
                    viewController.handleHistoryBack()
                }
            }
        // forward
        } else if event.buttonNumber == 4 {
            if let viewController = getViewController(self) {
                if viewController.publicVar.isInLargeView{
                    viewController.nextLargeImage()
                }else{
                    viewController.handleHistoryForward()
                }
            }
        } else {
            super.otherMouseDown(with: event)
        }
    }
}

// 提示放下文件的目标窗格，不拦截鼠标或拖放命中。
private class PaneDropHighlightView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { return nil }
    override var isOpaque: Bool { return false }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(rect: bounds.insetBy(dx: 2, dy: 2))
        path.lineWidth = 4
        NSColor.controlAccentColor.withAlphaComponent(0.85).setStroke()
        path.stroke()
    }
}
