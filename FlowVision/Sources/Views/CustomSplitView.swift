//
//  CustomSplitView.swift
//  FlowVision
//

import Foundation
import Cocoa

class CustomSplitView: NSSplitView {

    private var middleMouseInitialLocation: NSPoint?
    private var didFlipForRTL = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()

        // RTL布局时交换实际分栏顺序，使目录树显示在右侧
        // Flip arranged subview order under RTL so the sidebar appears on the right
        if !didFlipForRTL && userInterfaceLayoutDirection == .rightToLeft && arrangedSubviews.count == 2 {
            didFlipForRTL = true
            let contentView = arrangedSubviews[1]
            removeArrangedSubview(contentView)
            insertArrangedSubview(contentView, at: 0)
        }
    }
    
    override var dividerThickness: CGFloat {
        guard getViewController(self)?.publicVar.profile.isDirTreeHidden == false else { return 0 }
        return super.dividerThickness
    }
    
    override func otherMouseDown(with event: NSEvent) {
        // 检查是否按下了鼠标中键
        // Check if middle mouse button is pressed
        if event.buttonNumber == 2 {
            middleMouseInitialLocation = event.locationInWindow
        } else {
            super.otherMouseDown(with: event)
        }
    }
    
    override func otherMouseDragged(with event: NSEvent) {
        if event.buttonNumber == 2, let middleMouseInitialLocation = middleMouseInitialLocation {
            let newLocation = event.locationInWindow
            let deltaX = newLocation.x - middleMouseInitialLocation.x
            let deltaY = newLocation.y - middleMouseInitialLocation.y
            
            if let window = self.window {
                var frame = window.frame
                frame.origin.x += deltaX
                frame.origin.y += deltaY
                window.setFrame(frame, display: true)
            }
            globalVar.isInMiddleMouseDrag = true
        } else {
            super.otherMouseDragged(with: event)
        }
    }
    
    override func otherMouseUp(with event: NSEvent) {
        if event.buttonNumber == 2 {
            middleMouseInitialLocation = nil
            globalVar.isInMiddleMouseDrag = false
        } else {
            super.otherMouseUp(with: event)
        }
    }
}
