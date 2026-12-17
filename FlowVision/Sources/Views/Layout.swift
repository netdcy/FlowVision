//
//  Layout.swift
//  FlowVision
//

import Foundation
import Cocoa

// 这个布局有问题，拖动选中触发区域不一致
// This layout has issues, drag selection trigger area is inconsistent
class LeftAlignedCollectionViewFlowLayout: NSCollectionViewFlowLayout {
    override func prepare() {
        super.prepare()
        
        self.sectionInset = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        self.minimumInteritemSpacing = 10
        self.minimumLineSpacing = 10
    }
    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        let attributes = super.layoutAttributesForElements(in: rect)
        
        var leftMargin = sectionInset.left
        var maxY: CGFloat = -1.0
        
        for layoutAttribute in attributes {
            if layoutAttribute.frame.origin.y >= maxY {
                leftMargin = sectionInset.left
            }

            layoutAttribute.frame.origin.x = leftMargin
            
            leftMargin += layoutAttribute.frame.width + minimumInteritemSpacing
            maxY = max(layoutAttribute.frame.maxY, maxY)
        }
        
        return attributes
    }
}

// 尾部追加时保留缓存；reload、布局参数变化、数量减少仍完整重算。
// AppKit may defer insertion invalidation until the next prepare().
class CachedCollectionViewLayout: NSCollectionViewLayout {
    private var rebuildCache = true
    private var pendingAppendEnd: Int?
    private var cachedParameters: [CGFloat] = []

    func willAppendItems(until count: Int) {
        pendingAppendEnd = count
    }

    func resetLayoutCache() {
        pendingAppendEnd = nil
        rebuildCache = true
    }

    override func invalidateLayout() {
        if pendingAppendEnd == nil { rebuildCache = true }
        super.invalidateLayout()
    }

    override func invalidateLayout(with context: NSCollectionViewLayoutInvalidationContext) {
        if pendingAppendEnd == nil { rebuildCache = true }
        super.invalidateLayout(with: context)
    }

    func shouldRebuildCache(itemCount: Int, cachedCount: Int, parameters: [CGFloat]) -> Bool {
        if let end = pendingAppendEnd, itemCount >= end { pendingAppendEnd = nil }
        let rebuild = rebuildCache || parameters != cachedParameters || itemCount < cachedCount
        cachedParameters = parameters
        rebuildCache = false
        return rebuild
    }
}

// 用前缀最大底边、后缀最小顶边二分缩小候选范围，再做原来的相交判断。
// This also handles unequal item heights and overlapping items without missing tall images.
private struct LayoutVisibleIndex {
    private var attributes: [NSCollectionViewLayoutAttributes] = []
    private var maxY: [CGFloat] = []
    private var minY: [CGFloat] = []

    mutating func append(_ attribute: NSCollectionViewLayoutAttributes) {
        attributes.append(attribute)
        maxY.append(max(maxY.last ?? -.infinity, attribute.frame.maxY))
        minY.append(attribute.frame.minY)
        var i = minY.count - 2
        // 通常只更新当前行；瀑布流每列的 Y 递增时无需回溯。
        while i >= 0 && minY[i] > attribute.frame.minY {
            minY[i] = attribute.frame.minY
            i -= 1
        }
    }

    func attributes(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        guard !rect.isEmpty else { return [] }
        var low = 0
        var high = attributes.count
        while low < high {
            let mid = (low + high) / 2
            if maxY[mid] < rect.minY { low = mid + 1 } else { high = mid }
        }
        let start = low
        high = attributes.count
        while low < high {
            let mid = (low + high) / 2
            if minY[mid] <= rect.maxY { low = mid + 1 } else { high = mid }
        }
        return attributes[start..<low].filter { $0.frame.intersects(rect) }
    }
}

class CustomFlowLayout: CachedCollectionViewLayout {
    private var cache: [NSCollectionViewLayoutAttributes] = []
    private var contentHeight: CGFloat = 0
    private var xOffset: CGFloat = 0
    private var yOffset: CGFloat = 0
    private var rowHeight: CGFloat = 0
    private var visibleIndex = LayoutVisibleIndex()
    private var contentWidth: CGFloat {
        guard let collectionView = collectionView else { return 0 }
        return getViewController(collectionView)?.mainScrollView.contentSize.width ?? collectionView.bounds.width
    }

    // var cellPadding: CGFloat = 5
    var itemSpacing: CGFloat = 0
    var lineSpacing: CGFloat = 0

    override func prepare() {
        super.prepare()
        guard let collectionView = collectionView else { return }
        guard let viewController = getViewController(collectionView) else { return }
        guard let delegate = collectionView.delegate as? NSCollectionViewDelegateFlowLayout else { return }

        let layoutWidth = viewController.mainScrollView.bounds.width - viewController.publicVar.profile.ThumbnailScrollbarWidth
        let cellPadding = viewController.publicVar.profile.ThumbnailCellPadding
        let borderThickness = viewController.publicVar.profile.ThumbnailBorderThickness
        let lineSpaceAdjust = viewController.publicVar.profile.ThumbnailLineSpaceAdjust
        let itemCount = collectionView.numberOfItems(inSection: 0)
        if shouldRebuildCache(itemCount: itemCount, cachedCount: cache.count,
                              parameters: [layoutWidth, cellPadding, borderThickness, lineSpaceAdjust, itemSpacing, lineSpacing, collectionView.userInterfaceLayoutDirection == .rightToLeft ? 1 : 0]) {
            cache.removeAll(keepingCapacity: true)
            contentHeight = 0
            xOffset = cellPadding
            yOffset = cellPadding
            rowHeight = 0
            visibleIndex = LayoutVisibleIndex()
        }
        let startItem = cache.count

        for item in startItem ..< itemCount {
            let indexPath = IndexPath(item: item, section: 0)
            let itemSize = delegate.collectionView!(collectionView, layout: self, sizeForItemAt: indexPath)
            
            let width = itemSize.width + 2 * cellPadding
            let height = itemSize.height + 2 * cellPadding

            if xOffset + width > layoutWidth - cellPadding {
                xOffset = cellPadding
                yOffset += rowHeight + lineSpacing + lineSpaceAdjust
                rowHeight = 0
            }

            let frame = CGRect(x: xOffset, y: yOffset, width: width, height: height)
            let insetFrame = frame.insetBy(dx: cellPadding, dy: cellPadding)
            let attributes = NSCollectionViewLayoutAttributes(forItemWith: indexPath)
            attributes.frame = insetFrame
            cache.append(attributes)
            visibleIndex.append(attributes)

            contentHeight = max(contentHeight, frame.maxY + cellPadding)
            rowHeight = max(rowHeight, height)
            xOffset += width + itemSpacing
        }

        // RTL: 镜像翻转所有item的x坐标
        // RTL: mirror flip x coordinates for all items
        if collectionView.userInterfaceLayoutDirection == .rightToLeft {
            for attributes in cache[startItem...] {
                attributes.frame.origin.x = layoutWidth - attributes.frame.origin.x - attributes.frame.width
            }
        }
    }

    override var collectionViewContentSize: NSSize {
        guard let collectionView = collectionView else { return NSSize(width: 100, height: 100)}
        guard let viewController = getViewController(collectionView) else { return NSSize(width: 100, height: 100)}
        let cellPadding = viewController.publicVar.profile.ThumbnailCellPadding
        return NSSize(width: contentWidth, height: contentHeight)
    }

    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        return visibleIndex.attributes(in: rect)
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        guard indexPath.item < cache.count else { return nil }
        return cache[indexPath.item]
    }
}

class CustomGridLayout: CachedCollectionViewLayout {
    private var cache: [NSCollectionViewLayoutAttributes] = []
    private var contentHeight: CGFloat = 0
    private var xOffset: CGFloat = 0
    private var yOffset: CGFloat = 0
    private var rowHeight: CGFloat = 0
    private var visibleIndex = LayoutVisibleIndex()
    private var contentWidth: CGFloat {
        guard let collectionView = collectionView else { return 0 }
        return getViewController(collectionView)?.mainScrollView.contentSize.width ?? collectionView.bounds.width
    }

    // var cellPadding: CGFloat = 5
    var itemSpacing: CGFloat = 0
    var lineSpacing: CGFloat = 0

    override func prepare() {
        super.prepare()
        guard let collectionView = collectionView else { return }
        guard let viewController = getViewController(collectionView) else { return }
        guard let delegate = collectionView.delegate as? NSCollectionViewDelegateFlowLayout else { return }

        let layoutWidth = viewController.mainScrollView.bounds.width
        let filenamePadding = viewController.publicVar.profile.ThumbnailFilenamePadding
        let cellPadding = viewController.publicVar.profile.ThumbnailCellPadding
        let borderThickness = viewController.publicVar.profile.ThumbnailBorderThickness
        let numberOfColumns = viewController.publicVar.waterfallLayout.numberOfColumns + 1
        let scrollbarWidth = viewController.publicVar.profile.ThumbnailScrollbarWidth
        let totalWidth = layoutWidth - scrollbarWidth - 2 * cellPadding
        
        let itemCount = collectionView.numberOfItems(inSection: 0)
        if shouldRebuildCache(itemCount: itemCount, cachedCount: cache.count,
                              parameters: [layoutWidth, cellPadding, borderThickness, filenamePadding, CGFloat(numberOfColumns), scrollbarWidth, itemSpacing, lineSpacing, collectionView.userInterfaceLayoutDirection == .rightToLeft ? 1 : 0]) {
            cache.removeAll(keepingCapacity: true)
            contentHeight = 0
            xOffset = cellPadding
            yOffset = cellPadding
            rowHeight = 0
            visibleIndex = LayoutVisibleIndex()
        }
        let startItem = cache.count

        // 使用固定尺寸计算位置
        // Use fixed size to calculate position
        let positionWidth = floor(totalWidth / CGFloat(numberOfColumns))
        let positionHeight: CGFloat = positionWidth + filenamePadding
        let rowOffset = (totalWidth - positionWidth * CGFloat(numberOfColumns)) / 2
        let isRTL = collectionView.userInterfaceLayoutDirection == .rightToLeft

        for item in startItem ..< itemCount {
            let indexPath = IndexPath(item: item, section: 0)
            let itemSize = delegate.collectionView!(collectionView, layout: self, sizeForItemAt: indexPath)
            
            if item > 0 && item % numberOfColumns == 0 {
                xOffset = cellPadding
                yOffset += rowHeight + lineSpacing
                rowHeight = 0
            }

            // 计算网格单元格的宽度和实际内容的宽度差
            // Calculate difference between grid cell width and actual content width
            let itemWidth = itemSize.width
            let itemHeight = itemSize.height
            let horizontalOffset = (positionWidth - itemWidth) / 2
            let verticalOffset = (positionHeight - itemHeight) / 2

            // 创建居中的frame
            // Create centered frame
            let frame = CGRect(x: xOffset + rowOffset + horizontalOffset, y: yOffset + verticalOffset, width: itemWidth, height: itemHeight - filenamePadding)
            var insetFrame = frame.insetBy(dx: 0, dy: 0)
            if !isRTL { insetFrame.origin.x.round() }
            insetFrame.origin.y.round()
            let attributes = NSCollectionViewLayoutAttributes(forItemWith: indexPath)
            attributes.frame = insetFrame
            cache.append(attributes)
            visibleIndex.append(attributes)

            contentHeight = max(contentHeight, yOffset + positionHeight + cellPadding)
            // 使用固定高度计算行高
            // Use fixed height to calculate row height
            rowHeight = max(rowHeight, positionHeight)
            // 使用固定宽度计算下一个位置
            // Use fixed width to calculate next position
            xOffset += positionWidth + itemSpacing
        }

        // RTL: 镜像翻转所有item的x坐标
        // RTL: mirror flip x coordinates for all items
        if isRTL {
            let mirrorWidth = layoutWidth - scrollbarWidth
            for attributes in cache[startItem...] {
                attributes.frame.origin.x = round(mirrorWidth - attributes.frame.origin.x - attributes.frame.width)
            }
        }
    }

    override var collectionViewContentSize: NSSize {
        guard let collectionView = collectionView else { return NSSize(width: 100, height: 100)}
        guard let viewController = getViewController(collectionView) else { return NSSize(width: 100, height: 100)}
        let cellPadding = viewController.publicVar.profile.ThumbnailCellPadding
        return NSSize(width: contentWidth, height: contentHeight)
    }

    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        return visibleIndex.attributes(in: rect)
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        guard indexPath.item < cache.count else { return nil }
        return cache[indexPath.item]
    }
}

class WaterfallLayout: CachedCollectionViewLayout {
    private var cache: [NSCollectionViewLayoutAttributes] = []
    private var contentHeight: CGFloat = 0
    private var columnOffsets: [CGFloat] = []
    private var visibleColumns: [LayoutVisibleIndex] = []
    private var contentWidth: CGFloat {
        guard let collectionView = collectionView else { return 0 }
        return getViewController(collectionView)?.mainScrollView.contentSize.width ?? collectionView.bounds.width
    }

    var numberOfColumns = 5
    // var cellPadding: CGFloat = 5

    override func prepare() {
        super.prepare()
        guard let collectionView = collectionView else { return }
        guard let viewController = getViewController(collectionView) else { return }
        guard let delegate = collectionView.delegate as? NSCollectionViewDelegateFlowLayout else { return }

        let cellPadding = viewController.publicVar.profile.ThumbnailCellPadding
        let borderThickness = viewController.publicVar.profile.ThumbnailBorderThickness
        let lineSpaceAdjust = viewController.publicVar.profile.ThumbnailLineSpaceAdjust
        let totalWidth = viewController.mainScrollView.bounds.width
        let scrollbarWidth = viewController.publicVar.profile.ThumbnailScrollbarWidth
        let columnWidth = max(2*cellPadding + 1, floor((totalWidth - scrollbarWidth - 2*cellPadding) / CGFloat(numberOfColumns)))
        let columnOffset = max(0, (totalWidth - scrollbarWidth - 2*cellPadding - columnWidth * CGFloat(numberOfColumns)) / 2)
        let isRTL = collectionView.userInterfaceLayoutDirection == .rightToLeft
        var xOffset: [CGFloat] = []
        for column in 0 ..< numberOfColumns {
            xOffset.append(cellPadding + columnOffset + CGFloat(column) * columnWidth)
        }
        let itemCount = collectionView.numberOfItems(inSection: 0)
        if shouldRebuildCache(itemCount: itemCount, cachedCount: cache.count,
                              parameters: [totalWidth, cellPadding, borderThickness, lineSpaceAdjust, scrollbarWidth, CGFloat(numberOfColumns), collectionView.userInterfaceLayoutDirection == .rightToLeft ? 1 : 0]) {
            cache.removeAll(keepingCapacity: true)
            contentHeight = 0
            columnOffsets = .init(repeating: cellPadding, count: numberOfColumns)
            visibleColumns = .init(repeating: LayoutVisibleIndex(), count: numberOfColumns)
        }
        let startItem = cache.count
        
        for item in startItem ..< itemCount {
            let indexPath = IndexPath(item: item, section: 0)
            let itemSize = delegate.collectionView!(collectionView, layout: self, sizeForItemAt: indexPath)
            let width = columnWidth - (cellPadding * 2)
            let height = round(itemSize.height * (width / itemSize.width) + (cellPadding * 2))
            
            // 找到所有列中高度最小的列
            // Find the column with minimum height among all columns
            let minYOffset = columnOffsets.min() ?? 0
            let column = columnOffsets.firstIndex(of: minYOffset) ?? 0
            
            let frame = CGRect(x: xOffset[column], y: columnOffsets[column], width: columnWidth, height: height)
            var insetFrame = frame.insetBy(dx: cellPadding, dy: cellPadding)
            if !isRTL { insetFrame.origin.x.round() }
            insetFrame.origin.y.round()
            let attributes = NSCollectionViewLayoutAttributes(forItemWith: indexPath)
            attributes.frame = insetFrame
            cache.append(attributes)
            visibleColumns[column].append(attributes)

            contentHeight = max(contentHeight, frame.maxY + cellPadding)
            columnOffsets[column] = columnOffsets[column] + height + lineSpaceAdjust
        }

        // RTL: 镜像翻转所有item的x坐标
        // RTL: mirror flip x coordinates for all items
        if isRTL {
            let mirrorWidth = totalWidth - scrollbarWidth
            for attributes in cache[startItem...] {
                attributes.frame.origin.x = round(mirrorWidth - attributes.frame.origin.x - attributes.frame.width)
            }
        }
    }

    override var collectionViewContentSize: NSSize {
        guard let collectionView = collectionView else { return NSSize(width: 100, height: 100)}
        guard let viewController = getViewController(collectionView) else { return NSSize(width: 100, height: 100)}
        let cellPadding = viewController.publicVar.profile.ThumbnailCellPadding
        return NSSize(width: contentWidth, height: contentHeight)
    }

    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        return visibleColumns.flatMap { $0.attributes(in: rect) }
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        guard indexPath.item < cache.count else { return nil }
        return cache[indexPath.item]
    }
}

