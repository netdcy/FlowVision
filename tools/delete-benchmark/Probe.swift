// Compiled only into the disposable benchmark copies.
enum ProbeStages {
    private static let lock = NSLock()
    private static var running = [String: [Double]]()
    private static var durations = [String: Double]()
    private static var active = false

    static func start() {
        lock.lock(); defer { lock.unlock() }
        active = true
    }

    static func mark(_ name: String, begin: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock(); defer { lock.unlock() }
        guard active else { return }
        if begin {
            running[name, default: []].append(now)
        } else if let start = running[name]?.popLast() {
            durations[name, default: 0] += (now - start) * 1000
        }
    }

    static func snapshot() -> [String: Double] {
        lock.lock(); defer { lock.unlock() }
        return durations
    }
}

private enum FlowVisionProbe {
    static func finish(_ data: [String: Any]) -> Never {
        var result = data
        #if arch(arm64)
        result["architecture"] = "arm64"
        #elseif arch(x86_64)
        result["architecture"] = "x86_64"
        #endif
        let os = ProcessInfo.processInfo.operatingSystemVersion
        result["macos"] = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        let json = try! JSONSerialization.data(withJSONObject: result)
        FileHandle.standardOutput.write(Data("FV_RESULT ".utf8) + json + Data([10]))
        exit(data["error"] == nil ? 0 : 1)
    }

    static func run(_ app: AppDelegate, folder: URL) {
        let env = ProcessInfo.processInfo.environment
        guard folder.lastPathComponent.hasPrefix("fv-probe-"),
              let nonce = UUID(uuidString: String(folder.lastPathComponent.dropFirst(9))),
              let count = Int(env["FV_PROBE_COUNT"] ?? ""), count > 0,
              let batch = Int(env["FV_PROBE_BATCH"] ?? ""), (1...count).contains(batch),
              let wc = app.createNewWindow(folder.absoluteString),
              let vc = wc.window?.contentViewController as? ViewController else {
            finish(["error": "Invalid probe window or fixture"])
        }
        let recursive = env["FV_PROBE_RECURSIVE"] == "1"
        if recursive { vc.publicVar.isRecursiveMode = true }
        let verifyBehavior = env["FV_CHECK_BEHAVIOR"] == "1"
        let requestedSort = SortType(rawValue: Int(env["FV_PROBE_SORT"] ?? "") ?? 0) ?? .pathA
        if verifyBehavior {
            vc.changeSortType(sortType: requestedSort, isSortFolderFirst: vc.publicVar.profile.isSortFolderFirst,
                              isSortUseFullPath: vc.publicVar.profile.isSortUseFullPath, doNotRefresh: true)
        } else {
            vc.publicVar.profile.sortType = requestedSort
        }
        switch env["FV_PROBE_LAYOUT"] {
        case "grid": vc.switchToGridView(doNotRefresh: true)
        case "waterfall": vc.switchToWaterfallView(doNotRefresh: true)
        default: vc.switchToJustifiedView(doNotRefresh: true)
        }
        vc.refreshCollectionView(needLoadThumbPriority: true)
        let now = { ProcessInfo.processInfo.systemUptime }
        let opened = now()
        var requested = false
        var lastTick = 0.0, largestGap = 0.0, start = 0.0, returned = 0.0
        var target: URL?
        var countTime: Double?
        var originals = [URL]()
        var cache = [String: NSImage]()
        var beforeY = 0.0
        var beforeOffset: Double?
        var anchorPath: String?
        var readySince: Double?
        var expectedPaths = [String]()
        var initialOrderOK = false
        var observedSort: Int?
        var primaryValueCount: Int?
        Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { _ in
            let t = now()
            if t - opened > 150 {
                finish(["error": "Timed out", "requested": requested,
                        "displayed": vc.collectionView.numberOfItems(inSection: 0)])
            }
            if requested { largestGap = max(largestGap, t - lastTick) }
            lastTick = t
            let displayed = vc.collectionView.numberOfItems(inSection: 0)
            if !requested {
                guard displayed == count else { readySince = nil; return }
                if readySince == nil { readySince = t; return }
                guard t - readySince! > 0.5 else { return }
                let first = env["FV_PROBE_EDGE"] == "end" ? count - batch :
                    (env["FV_PROBE_EDGE"] == "start" ? 0 : (count - batch) / 2)
                let indices: [Int]
                if env["FV_PROBE_SCATTER"] == "1" && batch > 1 {
                    indices = (0..<batch).map { ($0 * (count - 1)) / (batch - 1) }
                } else { indices = Array(first..<(first + batch)) }
                let selected = Set(indices.map { IndexPath(item: $0, section: 0) })
                vc.collectionView.selectItems(at: selected, scrollPosition: [])
                let focus = indices[indices.count / 2]
                let lead = IndexPath(item: focus, section: 0)
                vc.collectionViewManager.lastSelectedIndexPath = lead
                vc.collectionView.scrollToItems(at: [lead], scrollPosition: .centeredVertically)
                vc.collectionView.layoutSubtreeIfNeeded()
                vc.fileDB.lock()
                guard let directory = vc.fileDB.db[SortKeyDir(vc.fileDB.curFolder)] else {
                    vc.fileDB.unlock(); finish(["error": "Missing model"])
                }
                let ordered = directory.files.map { $0.1 }
                if verifyBehavior {
                    let keys = directory.files.map { $0.0 }
                    observedSort = keys.first?.sortType.rawValue
                    switch requestedSort {
                    case .extA, .extZ: primaryValueCount = Set(keys.map { $0.ext() }).count
                    case .sizeA, .sizeZ: primaryValueCount = Set(keys.map(\.size)).count
                    case .exifDateA, .exifDateZ: primaryValueCount = Set(keys.map(\.exifDate)).count
                    case .exifPixelA, .exifPixelZ: primaryValueCount = Set(keys.map(\.exifPixel)).count
                    case .ratingA, .ratingZ: primaryValueCount = Set(keys.map(\.rating)).count
                    case .tagA, .tagZ: primaryValueCount = Set(keys.map(\.tag)).count
                    default: break
                    }
                    initialOrderOK = keys.allSatisfy { $0.sortType == requestedSort }
                        && zip(keys, keys.dropFirst()).allSatisfy { !($0.1 < $0.0) }
                }
                cache = Dictionary(uniqueKeysWithValues: ordered.compactMap { file in
                    file.image.map { (file.path, $0) }
                })
                vc.fileDB.unlock()
                let urls = ordered.compactMap { URL(string: $0.path) }
                let parents = Set(urls.map { $0.deletingLastPathComponent() })
                guard urls.count == count,
                      urls.allSatisfy({ $0.lastPathComponent.hasPrefix(nonce.uuidString.lowercased() + "-") }),
                      parents.allSatisfy({ parent in
                          var relation = FileManager.URLRelationship.other
                          do {
                              try FileManager.default.getRelationship(&relation, ofDirectoryAt: folder, toItemAt: parent)
                          } catch { return false }
                          return relation == .same || (recursive && relation == .contains)
                      }) else { finish(["error": "Refusing non-fixture selection"]) }
                originals = indices.map { urls[$0] }
                let removed = Set(indices)
                let next = (focus..<count).first { !removed.contains($0) }
                    ?? (0..<focus).reversed().first { !removed.contains($0) }
                target = next.map { urls[$0] }
                if env["FV_PROBE_LARGE"] == "1" { vc.openLargeImageFromIndexPath(lead) }
                let bounds = vc.mainScrollView.contentView.bounds
                if verifyBehavior {
                    expectedPaths = ordered.enumerated().compactMap { removed.contains($0.offset) ? nil : $0.element.path }
                }
                let visible = vc.collectionView.indexPathsForVisibleItems().compactMap { index -> (Int, NSRect)? in
                    guard let frame = vc.collectionView.layoutAttributesForItem(at: index)?.frame,
                          frame.intersects(bounds) else { return nil }
                    return (index.item, frame)
                }.sorted {
                    let lhs = abs($0.1.midY - bounds.midY), rhs = abs($1.1.midY - bounds.midY)
                    return lhs == rhs ? $0.0 < $1.0 : lhs < rhs
                }
                let anchor = visible.first(where: { $0.0 == next }) ?? visible.first(where: { !removed.contains($0.0) })
                if let anchor {
                    anchorPath = ordered[anchor.0].path
                    beforeOffset = anchor.1.midY - bounds.minY
                } else if let next {
                    anchorPath = ordered[next].path
                    beforeOffset = (visible.first?.1.midY ?? bounds.midY) - bounds.minY
                }
                guard Set(vc.publicVar.selectedUrls()) == Set(originals) else {
                    finish(["error": "Selected gallery URLs differ from the intended fixture rows"])
                }
                if env["FV_PROBE_LARGE"] == "1",
                   (!vc.publicVar.isInLargeView || originals.count != 1 || URL(string: vc.largeImageView.file.path) != originals[0]) {
                    finish(["error": "Large view did not open the intended single image"])
                }
                beforeY = vc.mainScrollView.contentView.bounds.origin.y
                requested = true
                ProbeStages.start()
                start = now(); lastTick = start
                vc.handleDelete(isShowPrompt: false)
                returned = now() - start
                return
            }
            guard displayed == count - batch else {
                countTime = nil
                return
            }
            if countTime == nil { countTime = t }
            guard let complete = countTime, t - complete > 0.6 else { return }
            let selected = vc.getSelectedURLs()
            vc.fileDB.lock()
            let remaining = vc.fileDB.db[SortKeyDir(vc.fileDB.curFolder)]!.files
            let cached = remaining.filter { cache[$0.1.path] != nil }
            let retained = cached.filter { $0.1.image === cache[$0.1.path] }.count
            let finalOrderOK = verifyBehavior && remaining.map { $0.1.path } == expectedPaths
            let anchorID = remaining.first(where: { $0.1.path == anchorPath })?.1.id
            vc.fileDB.unlock()
            let anchorShift = anchorID.flatMap { id in
                vc.collectionView.layoutAttributesForItem(at: IndexPath(item: id, section: 0)).map {
                    ($0.frame.midY - vc.mainScrollView.contentView.bounds.minY) - (beforeOffset ?? 0)
                }
            }
            let clip = vc.mainScrollView.contentView
            let anchorError = anchorID.flatMap { id in
                vc.collectionView.layoutAttributesForItem(at: IndexPath(item: id, section: 0)).map { attrs in
                    var expected = clip.bounds
                    expected.origin.y = attrs.frame.midY - (beforeOffset ?? 0)
                    return abs(clip.constrainBoundsRect(expected).origin.y - clip.bounds.minY)
                }
            }
            let anchorOK = displayed == 0 ? anchorPath == nil : anchorError.map { $0 <= 1.0 } ?? false
            let largeOK = env["FV_PROBE_LARGE"] != "1" || (target == nil ? !vc.publicVar.isInLargeView :
                vc.publicVar.isInLargeView && URL(string: vc.largeImageView.file.path) == target)
            finish(["anchor_shift_pt": anchorShift as Any? ?? NSNull(), "large_ok": largeOK,
                    "anchor_error_after_clamp_pt": anchorError as Any? ?? NSNull(), "anchor_ok": anchorOK,
                    "order_before_ok": initialOrderOK, "order_after_ok": finalOrderOK,
                    "observed_sort": observedSort as Any? ?? NSNull(), "behavior_checked": verifyBehavior,
                    "primary_value_count": primaryValueCount as Any? ?? NSNull(),
                    "stages_ms": ProbeStages.snapshot(), "items_ms": (complete - start) * 1000, "return_ms": returned * 1000,
                    "max_tick_gap_ms": largestGap * 1000, "scroll_before": beforeY,
                    "scroll_after": vc.mainScrollView.contentView.bounds.origin.y,
                    "selected_next": target.map { selected == [$0] } ?? selected.isEmpty, "selection_count": selected.count,
                    "cache_before_survivors": cached.count, "cache_retained": retained,
                    "deleted": originals.map { $0.lastPathComponent }])
        }
    }
}
