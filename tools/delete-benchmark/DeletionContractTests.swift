import Foundation
import os.signpost

// Build alongside FileDeletion.swift. Real filesystem checks use a private temporary directory.
@main
struct DeletionContractTests {
    static func main() throws {
        let fm = FileManager.default
        let fixture = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: fixture, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: fixture) }
        let local = fixture.appendingPathComponent("local", isDirectory: true)
        let folder = URL(fileURLWithPath: "/fixture/folder", isDirectory: true)
        let photo = local.appendingPathComponent("photo.jpg")
        let denied = local.appendingPathComponent("denied.jpg")
        let nestedPhoto = folder.appendingPathComponent("photo.jpg")
        let unrelated = local.appendingPathComponent("unrelated.jpg")
        let root = URL(fileURLWithPath: "/fixture/mount", isDirectory: true)
        let group = [photo, folder, nestedPhoto, unrelated, unrelated]
        // Two windows submit overlapping groups. Releasing the newer reservation
        // must leave the older one in force until its own completion.
        var pending = Set([photo.path, nestedPhoto.path])
        let independent = FileDeletion.availableItems(group, pending: pending)
        precondition(independent == [unrelated])
        let owned = Set(independent.map(\.path))
        pending.formUnion(owned)
        precondition(FileDeletion.availableItems(group, pending: pending).isEmpty)
        pending.subtract(owned)
        precondition(FileDeletion.availableItems(group, pending: pending) == [unrelated])
        precondition(FileDeletion.availableItems(group, pending: [folder.path]) == [photo, unrelated])
        precondition(FileDeletion.availableItems(group, pending: []) == [photo, folder, nestedPhoto, unrelated])
        let permission = CocoaError(.fileWriteNoPermission)
        var calls = [String]()
        let backend = FileDeletion(
            recycle: { urls, finish in
                precondition(!Thread.isMainThread)
                calls += urls.map { "recycle " + $0.path }
                let accepted = urls.filter { $0 != denied }
                var moved = Dictionary(uniqueKeysWithValues: accepted.map { ($0, local.appendingPathComponent("trash/" + $0.lastPathComponent)) })
                // An unexpected URL in the dictionary must never affect the model.
                moved[unrelated] = unrelated
                finish(moved, urls.contains(denied) ? permission : nil)
            },
            removeItem: { url, _, _ in
                precondition(!Thread.isMainThread)
                calls.append("remove " + url.path)
                if url == denied { throw permission }
            },
            volumeRoots: { [root.path] }
        )

        func run(_ urls: [URL], _ mode: FileDeletion.Mode, using service: FileDeletion? = nil,
                 confirmed selection: FileDeletion.SelectionSnapshot? = nil, indexPath: ((URL) -> String)? = nil) -> FileDeletion.Outcome {
            let done = DispatchSemaphore(value: 0)
            var outcome: FileDeletion.Outcome?
            let snapshot = selection ?? (mode == .permanently ? .init(urls) : nil)
            (service ?? backend).perform(urls, mode: mode, selection: snapshot, indexPath: indexPath,
                                         trace: OSSignpostID(log: deleteLog)) { result in
                precondition(!Thread.isMainThread)
                outcome = result
                done.signal()
            }
            precondition(done.wait(timeout: .now() + 5) == .success)
            return outcome!
        }

        try fm.createDirectory(at: local, withIntermediateDirectories: true)
        try Data([1]).write(to: photo)
        try Data([2]).write(to: denied)

        let partial = run([photo, denied, root], .trash)
        precondition(partial.succeeded == [photo])
        precondition(partial.removedIndexPaths.isEmpty)
        precondition(partial.failed == [denied, root] && partial.error != nil)
        precondition(calls == ["recycle " + photo.path, "recycle " + denied.path])

        calls.removeAll()
        let failure = run([denied], .trash)
        precondition(failure.succeeded.isEmpty && failure.failed == [denied])
        precondition(calls == ["recycle " + denied.path])

        calls.removeAll()
        let explicit = run([photo, denied, root], .permanently)
        precondition(explicit.succeeded == [photo] && explicit.failed == [denied, root])
        precondition(calls == ["remove " + photo.path, "remove " + denied.path])

        calls.removeAll()
        let nested = run([nestedPhoto, folder], .trash)
        precondition(nested.succeeded == [folder] && nested.failed.isEmpty)
        precondition(calls == ["recycle " + folder.path])
        calls.removeAll()
        let parentOfMount = root.deletingLastPathComponent()
        let protected = run([parentOfMount], .permanently)
        precondition(protected.succeeded.isEmpty && protected.failed == [parentOfMount] && calls.isEmpty)

        // Inject an ordinary temporary directory as the mount. None of these
        // checks touches a real volume root, even if the preflight regresses.
        let museum = local.appendingPathComponent("Museum", isDirectory: true)
        let nestedMount = museum.appendingPathComponent("Catalog/Volume", isDirectory: true)
        try fm.createDirectory(at: nestedMount, withIntermediateDirectories: true)
        let route = local.appendingPathComponent("Shortcut")
        try fm.createSymbolicLink(at: route, withDestinationURL: museum)
        let viaParent = route.appendingPathComponent("Catalog", isDirectory: true)
        let viaMount = viaParent.appendingPathComponent("Volume", isDirectory: true)
        let mountBackend = FileDeletion(recycle: backend.recycle, removeItem: backend.removeItem,
                                        volumeRoots: { [nestedMount.path] })
        for mode in [FileDeletion.Mode.trash, .permanently] {
            let result = run([viaMount], mode, using: mountBackend)
            precondition(result.succeeded.isEmpty && result.failed == [viaMount] && calls.isEmpty)
        }
        let containingMount = run([viaParent], .permanently, using: mountBackend)
        precondition(containingMount.failed == [viaParent] && calls.isEmpty)
        // A selected symlink, as opposed to a symlink in the parent path, is
        // its own removable entry even if its target contains a mount.
        precondition(run([route], .permanently, using: mountBackend).succeeded == [route])
        precondition(calls == ["remove " + route.path])

        // The standalone test process may not enumerate mounts in an app sandbox.
        let filesystem = FileDeletion(recycle: FileDeletion.system.recycle, removeItem: FileDeletion.system.removeItem,
                                      volumeRoots: { ["/"] })
        // A replacement at the same path must survive confirmation, even if it has the same bytes.
        let captured = FileDeletion.SelectionSnapshot([photo])
        let renamed = local.appendingPathComponent("renamed.jpg")
        try fm.moveItem(at: photo, to: renamed)
        try Data([1]).write(to: photo)
        let replaced = run([photo], .permanently, using: filesystem, confirmed: captured)
        precondition(replaced.failed == [photo] && replaced.removedURLs.isEmpty)
        precondition(fm.fileExists(atPath: photo.path) && fm.fileExists(atPath: renamed.path))

        // A normal Trash confirmation also refers to the entry seen before the sheet.
        // An unchanged sibling should still be recycled in the same batch.
        calls.removeAll()
        let trashSelection = FileDeletion.SelectionSnapshot([photo, renamed])
        let previouslyShown = local.appendingPathComponent("previously-shown.jpg")
        try fm.moveItem(at: photo, to: previouslyShown)
        try Data([8]).write(to: photo)
        let trashAfterChange = run([photo, renamed], .trash, confirmed: trashSelection)
        precondition(trashAfterChange.succeeded == [renamed] && trashAfterChange.failed == [photo])
        precondition(trashAfterChange.error != nil && calls == ["recycle " + renamed.path])
        let kept = try Data(contentsOf: photo)
        precondition(kept == Data([8]))
        calls.removeAll()

        // A name absent at capture must not become eligible if a new file appears there.
        let missing = local.appendingPathComponent("initially-missing.jpg")
        let unavailable = FileDeletion.SelectionSnapshot([missing])
        try Data([4]).write(to: missing)
        let trashCreatedLater = run([missing], .trash, confirmed: unavailable)
        precondition(trashCreatedLater.removedURLs.isEmpty && trashCreatedLater.failed == [missing] && calls.isEmpty)
        let createdLater = run([missing], .permanently, using: filesystem, confirmed: unavailable)
        precondition(createdLater.failed == [missing] && createdLater.removedURLs.isEmpty)
        precondition(fm.fileExists(atPath: missing.path))
        let disappears = FileDeletion.SelectionSnapshot([missing])
        try fm.removeItem(at: missing)
        let gone = run([missing], .permanently, using: filesystem, confirmed: disappears)
        precondition(gone.failed == [missing] && gone.removedURLs.isEmpty)

        // Removing the selected link never addresses its target.
        let link = local.appendingPathComponent("picture-link")
        try fm.createSymbolicLink(at: link, withDestinationURL: photo)
        let unlinked = run([link], .permanently, using: filesystem)
        precondition(unlinked.succeeded == [link] && fm.fileExists(atPath: photo.path))

        // Exercise the final syscall directly at the check/use boundary.
        let formerFile = local.appendingPathComponent("former-file")
        try Data([2]).write(to: formerFile)
        let fileIdentity = try FileDeletion.Identity(formerFile)
        try fm.removeItem(at: formerFile)
        let child = formerFile.appendingPathComponent("keep.jpg")
        try fm.createDirectory(at: formerFile, withIntermediateDirectories: false)
        try Data([5]).write(to: child)
        var removed = Set<URL>()
        do {
            try filesystem.removeItem(formerFile, fileIdentity, &removed)
            preconditionFailure("A file operation removed a replacement directory")
        } catch {
            let kept = try Data(contentsOf: child)
            precondition(kept == Data([5]) && removed.isEmpty)
        }

        // Another process can redirect a parent link after the filesystem operation but before
        // Finder reports success. The gallery gets its original URL; the index gets the bound key.
        let firstAlbum = local.appendingPathComponent("First", isDirectory: true)
        let secondAlbum = local.appendingPathComponent("Second", isDirectory: true)
        let active = local.appendingPathComponent("Active", isDirectory: true)
        for album in [firstAlbum, secondAlbum] {
            let gallery = album.appendingPathComponent("Gallery", isDirectory: true)
            try fm.createDirectory(at: gallery, withIntermediateDirectories: true)
            try Data([9]).write(to: gallery.appendingPathComponent("keep.jpg"))
        }
        try fm.createSymbolicLink(at: active, withDestinationURL: firstAlbum)
        let alternateCase = active.appendingPathComponent("gallery", isDirectory: true)
        let requested = fm.fileExists(atPath: alternateCase.path) ? alternateCase : active.appendingPathComponent("Gallery", isDirectory: true)
        func canonical(_ url: URL) -> String { try! url.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath! }
        let originalKey = canonical(firstAlbum.appendingPathComponent("Gallery"))
        let surviving = secondAlbum.appendingPathComponent("Gallery")
        let redirecting = FileDeletion(recycle: { targets, finish in
            precondition(targets == [requested, denied])
            let moved = local.appendingPathComponent("recycled")
            try! fm.moveItem(at: requested, to: moved)
            try! fm.removeItem(at: active)
            try! fm.createSymbolicLink(at: active, withDestinationURL: secondAlbum)
            finish([requested: moved], permission)
        }, removeItem: filesystem.removeItem, volumeRoots: { ["/"] })
        let redirected = run([requested, denied], .trash, using: redirecting, indexPath: canonical)
        precondition(redirected.succeeded == [requested] && redirected.failed == [denied])
        precondition(redirected.removedIndexPaths == [originalKey] && canonical(surviving) != originalKey)
        let survivorBytes = try Data(contentsOf: surviving.appendingPathComponent("keep.jpg"))
        precondition(survivorBytes == Data([9]))

        // A partial recursive removal must report only successful children under the bound root.
        let directory = active.appendingPathComponent("partial", isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let directoryKey = canonical(secondAlbum.appendingPathComponent("partial"))
        // A leading combining mark joins the slash in a Swift Character, but remains
        // part of the next filename component on disk.
        let children = (0..<8).map { directory.appendingPathComponent("\u{0301}photo-\($0).jpg") }
        var observedPartial = false
        for locked in children {
            for file in children { try Data([3]).write(to: file) }
            try fm.setAttributes([.immutable: true], ofItemAtPath: locked.path)
            let failure = run([directory], .permanently, using: filesystem, indexPath: canonical)
            try fm.setAttributes([.immutable: false], ofItemAtPath: locked.path)
            let absent = Set(children.filter { !fm.fileExists(atPath: $0.path) })
            precondition(failure.succeeded.isEmpty && failure.failed == [directory] && failure.error != nil)
            precondition(Set(failure.removedDescendants.map(\.lastPathComponent)) == Set(absent.map(\.lastPathComponent)))
            precondition(failure.removedIndexPaths == Set(absent.map { directoryKey + "/" + $0.lastPathComponent }))
            precondition(!absent.contains(locked))
            if !absent.isEmpty { observedPartial = true; break }
        }
        precondition(observedPartial)
        let complete = run([directory], .permanently, using: filesystem, indexPath: canonical)
        precondition(complete.succeeded == [directory] && complete.removedDescendants.isEmpty)
        precondition(complete.removedIndexPaths == [directoryKey])
        print("Passed deletion contracts, including replaced files, redirected index paths, and partial permanent directory removal.")
    }
}
