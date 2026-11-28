import AppKit
import os.signpost

let deleteLog = OSLog(subsystem: Bundle.main.bundleIdentifier ?? "FlowVision", category: "Deletion")

struct FileDeletion {
    enum Mode {
        case trash, permanently
    }

    struct Identity: Equatable {
        let device: dev_t
        let inode: ino_t
        let generation: UInt32
        let kind: mode_t
        let birthSeconds: Int
        let birthNanoseconds: Int

        init(_ url: URL) throws {
            var info = stat()
            // Do not follow the final symlink: deletion concerns that directory entry.
            guard lstat(url.path, &info) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            device = info.st_dev
            inode = info.st_ino
            generation = info.st_gen
            kind = info.st_mode & S_IFMT
            birthSeconds = info.st_birthtimespec.tv_sec
            birthNanoseconds = info.st_birthtimespec.tv_nsec
        }
    }

    struct SelectionSnapshot {
        private let identities: [URL: Result<Identity, Error>]

        init(_ urls: [URL]) {
            var identities = [URL: Result<Identity, Error>]()
            for url in urls { identities[url] = Result { try Identity(url) } }
            self.identities = identities
        }

        func verifiedIdentity(at url: URL) throws -> Identity {
            guard let snapshot = identities[url] else { throw CocoaError(.userCancelled) }
            let expected = try snapshot.get()
            guard try Identity(url) == expected else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(ESTALE),
                              userInfo: [NSLocalizedDescriptionKey: NSLocalizedString("delete-target-changed", comment: "")])
            }
            return expected
        }
    }

    struct Outcome {
        let succeeded: Set<URL>
        let removedDescendants: Set<URL>
        var removedURLs: Set<URL> { succeeded.union(removedDescendants) }
        let removedIndexPaths: Set<String>
        let failed: [URL]
        let error: Error?
    }

    typealias Recycle = ([URL], @escaping ([URL: URL], Error?) -> Void) -> Void
    let recycle: Recycle
    let removeItem: (URL, Identity, inout Set<URL>) throws -> Void
    let volumeRoots: () -> Set<String>?

    static let system = FileDeletion(
        recycle: { urls, finish in NSWorkspace.shared.recycle(urls, completionHandler: finish) },
        removeItem: { url, identity, removed in
            if identity.kind == S_IFDIR {
                try removeDirectory(url, recording: &removed)
            } else {
                // A file operation must never become a recursive removal if a
                // directory is placed at the name after the identity check.
                guard unlink(url.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            }
        },
        volumeRoots: {
            FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: []).map {
                Set($0.map { $0.path }).union(["/"])
            }
        }
    )

    // The caller's index update runs here before completion is presented on the main queue.
    private static let queue = DispatchQueue(label: "netdcy.FlowVision.delete.files", qos: .userInitiated)

    // Do not delay binding a new request to its files behind another window's recursive deletion.
    private static let identityQueue = DispatchQueue(label: "netdcy.FlowVision.delete.identities", qos: .userInitiated,
                                                     attributes: .concurrent)

    static func prepareSelection(_ urls: [URL], completion: @escaping (SelectionSnapshot) -> Void) {
        identityQueue.async {
            let selection = SelectionSnapshot(urls)
            DispatchQueue.main.async { completion(selection) }
        }
    }

    // A recursive removal can stop after deleting some entries. Darwin reports
    // each successful unlink/rmdir, including those preceding a permission error.
    private static func removeDirectory(_ url: URL, recording removed: inout Set<URL>) throws {
        guard let state = removefile_state_alloc() else { throw POSIXError(.ENOMEM) }
        defer { removefile_state_free(state) }
        let callback: removefile_callback_t = { state, path, context in
            guard let path, let context else { return Int32(REMOVEFILE_STOP) }
            var entry: UnsafeMutablePointer<FTSENT>?
            removefile_state_get(state, UInt32(REMOVEFILE_STATE_FTSENT), &entry)
            let directory = entry?.pointee.fts_info == UInt16(FTS_DP)
            let removedURL = URL(fileURLWithFileSystemRepresentation: path, isDirectory: directory, relativeTo: nil)
            context.assumingMemoryBound(to: Set<URL>.self).pointee.insert(removedURL)
            return Int32(REMOVEFILE_PROCEED)
        }
        try withUnsafeMutablePointer(to: &removed) { context in
            guard removefile_state_set(state, UInt32(REMOVEFILE_STATE_STATUS_CONTEXT), context) == 0,
                  removefile_state_set(state, UInt32(REMOVEFILE_STATE_STATUS_CALLBACK),
                                       unsafeBitCast(callback, to: UnsafeRawPointer.self)) == 0,
                  removefile(url.path, state, removefile_flags_t(REMOVEFILE_RECURSIVE)) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
    }

    // Confirmation and file I/O can still be pending in another window. Keep
    // independent selections, excluding either direction of a folder overlap.
    static func availableItems(_ urls: [URL], pending: Set<String>) -> [URL] {
        var reservedAncestors = Set<String>()
        for path in pending {
            var parent = (path as NSString).deletingLastPathComponent
            while !parent.isEmpty && reservedAncestors.insert(parent).inserted {
                if parent == "/" { break }
                parent = (parent as NSString).deletingLastPathComponent
            }
        }
        var seen = Set<String>()
        return urls.filter { url in
            let path = url.path
            guard url.isFileURL, seen.insert(path).inserted else { return false }
            if pending.isEmpty { return true }
            guard !reservedAncestors.contains(path) else { return false }
            var ancestor = path
            while !ancestor.isEmpty {
                if pending.contains(ancestor) { return false }
                if ancestor == "/" { break }
                ancestor = (ancestor as NSString).deletingLastPathComponent
            }
            return true
        }
    }

    // Recursive galleries can select both a folder and items inside it. Move the folder
    // as a single unit so putting it back also restores its original contents.
    private static func topLevelItems(_ urls: [URL]) -> [URL] {
        guard urls.count > 1 else { return urls }
        let paths = Set(urls.map { $0.path })
        var coveredParents = [String: Bool]()
        return urls.filter { url in
            if url.path == "/" { return true }
            let parent = (url.path as NSString).deletingLastPathComponent
            if let covered = coveredParents[parent] { return !covered }
            var ancestor = parent
            while !ancestor.isEmpty && !paths.contains(ancestor) && ancestor != "/" {
                ancestor = (ancestor as NSString).deletingLastPathComponent
            }
            let covered = paths.contains(ancestor)
            coveredParents[parent] = covered
            return !covered
        }
    }

    private static func allowedTargets(_ items: [URL], roots: Set<String>, mode: Mode,
                                       trashSelection: SelectionSnapshot?, firstError: inout Error?) -> [URL] {
        func permits(_ path: String, among roots: Set<String>) -> Bool {
            !roots.contains(path) && (mode != .permanently || !roots.contains(where: { $0.hasPrefix(path + "/") }))
        }
        func canonicalDirectory(_ path: String) -> String? {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            return try? url.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath
        }
        // The mount list supplies the name of each mountpoint. Resolve only
        // its parent (usually /Volumes), without querying the mounted volume.
        var physicalParents: [String: String] = [:]
        func mountEntryPath(_ path: String) -> String {
            guard path != "/" else { return path }
            let entry = path as NSString
            let parent = entry.deletingLastPathComponent
            let physical = physicalParents[parent] ?? canonicalDirectory(parent) ?? parent
            physicalParents[parent] = physical
            return (physical as NSString).appendingPathComponent(entry.lastPathComponent)
        }
        lazy var canonicalRoots = Set(roots.map(mountEntryPath))
        return items.filter { url in
            guard url.isFileURL, permits(url.path, among: roots) else { return false }
            let identity: Identity?
            if let trashSelection {
                do {
                    identity = try trashSelection.verifiedIdentity(at: url)
                } catch {
                    firstError = firstError ?? error
                    return false
                }
            } else {
                identity = try? Identity(url)
            }
            guard identity?.kind == S_IFDIR else { return true }
            guard let path = canonicalDirectory(url.path) else { return false }
            return permits(path, among: canonicalRoots)
        }
    }

    func perform(_ urls: [URL], mode: Mode, selection: SelectionSnapshot? = nil, indexPath: ((URL) -> String)? = nil,
                 trace: OSSignpostID, completion: @escaping (Outcome) -> Void) {
        Self.queue.async {
            os_signpost(.begin, log: deleteLog, name: "Delete.Preflight", signpostID: trace)
            let roots = volumeRoots()
            let items = Self.topLevelItems(urls)
            var preflightError: Error?
            let targets = roots.map {
                Self.allowedTargets(items, roots: $0, mode: mode, trashSelection: mode == .trash ? selection : nil,
                                    firstError: &preflightError)
            } ?? []
            if targets.count < items.count, preflightError == nil { preflightError = CocoaError(.fileWriteNoPermission) }
            os_signpost(.end, log: deleteLog, name: "Delete.Preflight", signpostID: trace)
            os_signpost(.begin, log: deleteLog, name: "Delete.FileIO", signpostID: trace)
            func finish(_ confirmed: Set<URL>, _ error: Error?, descendants: Set<URL> = [], indexPaths: Set<String> = []) {
                os_signpost(.end, log: deleteLog, name: "Delete.FileIO", signpostID: trace,
                            "moved=%{public}d", confirmed.count)
                completion(Outcome(succeeded: confirmed, removedDescendants: descendants, removedIndexPaths: indexPaths,
                                   failed: items.filter { !confirmed.contains($0) }, error: error ?? preflightError))
            }
            guard !targets.isEmpty else { return finish([], nil) }
            switch mode {
            case .trash:
                // Capture the index spelling while the selected entry still exists. Resolving an
                // ancestor link after Finder replies could address a different directory.
                var boundPaths: [URL: String] = [:]
                if let indexPath {
                    for url in targets { boundPaths[url] = indexPath(url) }
                }
                recycle(targets) { moved, error in
                    // Finder can report both an error and successfully recycled items.
                    let confirmed = Set(targets).intersection(moved.keys)
                    let indexPaths: Set<String> = boundPaths.isEmpty ? [] : Set(confirmed.compactMap { boundPaths[$0] })
                    finish(confirmed, error, indexPaths: indexPaths)
                }
            case .permanently:
                var confirmed = Set<URL>()
                var firstError: Error?
                var partial = Set<URL>()
                var indexPaths = Set<String>()
                for url in targets {
                    var removed = Set<URL>()
                    var boundPath: String?
                    do {
                        guard let selection else { throw CocoaError(.userCancelled) }
                        let expected = try selection.verifiedIdentity(at: url)
                        boundPath = indexPath?(url)
                        try removeItem(url, expected, &removed)
                        confirmed.insert(url)
                        if let boundPath { indexPaths.insert(boundPath) }
                    } catch {
                        partial.formUnion(removed)
                        if let boundPath {
                            let originalRoot = url.pathComponents
                            let physicalRoot = (boundPath as NSString).pathComponents
                            for entry in removed {
                                // Darwin can report the physical path even when the requested folder used a link.
                                let components = entry.pathComponents
                                if components.starts(with: physicalRoot) {
                                    indexPaths.insert(entry.path)
                                } else if components.starts(with: originalRoot) {
                                    let suffix = components.dropFirst(originalRoot.count)
                                    indexPaths.insert(NSString.path(withComponents: physicalRoot + suffix))
                                }
                            }
                        }
                        firstError = firstError ?? error
                    }
                }
                finish(confirmed, firstError, descendants: partial, indexPaths: indexPaths)
            }
        }
    }
}
