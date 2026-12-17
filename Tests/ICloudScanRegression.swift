// Run with: python3 Tests/run_icloud_scan_regression.py
let fm = FileManager.default
let root = URL(fileURLWithPath: "/private/tmp", isDirectory: true).appendingPathComponent("icloud-regression-\(UUID().uuidString)", isDirectory: true)
try fm.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: root) }
func folder(_ name: String) throws -> URL {
    let url = root.appendingPathComponent(name, isDirectory: true)
    try fm.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
func file(_ directory: URL, _ name: String) throws -> URL {
    let url = directory.appendingPathComponent(name)
    try Data("fixture".utf8).write(to: url)
    return url
}
var checks = 0
func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    precondition(condition(), message)
    checks += 1
}
let local = try folder("A")
let cloud = try folder("A/cloud")
let nestedLocal = try folder("A/local")
let nestedCloud = try folder("A/local/cloud")
let unknown = try folder("A/unknown")
let similarPrefix = try folder("A-other")
let localImage = try file(local, "local.jpg")
let nestedImage = try file(nestedLocal, "nested.jpg")
let cloudImage = try file(cloud, "placeholder.jpg")
let downloadedImage = try file(cloud, "current.jpg")
let deepCloudImage = try file(nestedCloud, "deep.jpg")
let unknownImage = try file(unknown, "unknown.jpg")
let similarImage = try file(similarPrefix, "other.jpg")
let hiddenImage = try file(local, ".hidden.jpg")
let directoryLink = local.appendingPathComponent("cloud-link", isDirectory: true)
try fm.createSymbolicLink(at: directoryLink, withDestinationURL: cloud)
let fileLink = local.appendingPathComponent("cloud-link.jpg")
try fm.createSymbolicLink(at: fileLink, withDestinationURL: cloudImage)
let localLink = local.appendingPathComponent("local-link.jpg")
try fm.createSymbolicLink(at: localLink, withDestinationURL: localImage)
let brokenLink = local.appendingPathComponent("broken.jpg")
try fm.createSymbolicLink(at: brokenLink, withDestinationURL: root.appendingPathComponent("missing"))
let alias = local.appendingPathComponent("cloud-alias.jpg")
try URL.writeBookmarkData(cloud.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil), to: alias)
let localAlias = local.appendingPathComponent("local-alias.jpg")
try URL.writeBookmarkData(localImage.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil), to: localAlias)

// Foundation may resolve the same temporary target as /tmp or /private/tmp.
// Normalize only the fake cloud-state lookup, not production URL behavior.
func fixturePath(_ url: URL) -> String {
    let path = url.path
    return path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : path
}

var states: [String: ICloudScanContext.DirectoryState] = [
    fixturePath(cloud): .ubiquitous, fixturePath(nestedCloud): .ubiquitous,
    fixturePath(unknown): .unknown, fixturePath(similarPrefix): .ubiquitous
]
var directoryReads: [String: Int] = [:]
var fileReads: [String: Int] = [:]
var blockedAliases = Set<String>()
func context() -> ICloudScanContext {
    ICloudScanContext(readDirectoryState: { url in
        directoryReads[fixturePath(url), default: 0] += 1
        return states[fixturePath(url)] ?? .local
    }, fileContentAvailable: { url in
        fileReads[fixturePath(url), default: 0] += 1
        return [fixturePath(downloadedImage), fixturePath(alias), fixturePath(localAlias)].contains(fixturePath(url)) && !blockedAliases.contains(fixturePath(url))
    })
}
let scan = context()
let localValues = try localImage.resourceValues(forKeys: [.isDirectoryKey, .isAliasFileKey, .isSymbolicLinkKey])
for i in 0..<10_000 {
    check(!scan.shouldSkipContentRead(at: local.appendingPathComponent("\(i).jpg"), resourceValues: localValues), "local siblings should use parent state")
}
check(directoryReads[fixturePath(local)] == 1, "10,000 local files must query their parent only once")
check(fileReads.isEmpty, "local siblings must not query per-file cloud state")
check(scan.shouldSkipContentRead(at: cloud), "cloud child must not inherit local parent state")
check(scan.shouldSkipContentRead(at: cloudImage), "cloud placeholder must not be read")
check(!scan.shouldSkipContentRead(at: downloadedImage), "current cloud file remains readable")
check(directoryReads[fixturePath(cloud)] == 1, "cloud directory and its files share one directory query")
check(scan.shouldSkipContentRead(at: deepCloudImage), "nested cloud parent must be checked independently")
check(!scan.shouldSkipContentRead(at: nestedImage), "nested local parent remains readable")
check(scan.shouldSkipContentRead(at: unknown), "unknown directory must not be previewed")
check(scan.shouldSkipContentRead(at: unknownImage), "unknown parent must fall back to per-file check")
check(scan.shouldSkipContentRead(at: unknownImage), "unknown results are reusable within scan")
check(directoryReads[fixturePath(unknown)] == 1, "cache unknown directory results")
check(fileReads[fixturePath(unknownImage)] == 2, "do not cache file download states")
check(scan.shouldSkipContentRead(at: similarImage), "never use prefix matching for parent cache")
// A mixed array models virtual tag results; the same URLs also occur in recursive scans.
let mixed = [downloadedImage, localImage, cloudImage, nestedImage, unknownImage]
check(mixed.map { scan.shouldSkipContentRead(at: $0) } == [false, false, true, false, true], "mixed-source results must use each real parent")
check(scan.shouldSkipContentRead(at: directoryLink), "directory symlink must check cloud target")
check(scan.shouldSkipContentRead(at: fileLink), "file symlink must check target parent")
check(!scan.shouldSkipContentRead(at: localLink), "local symlink remains readable")
check(scan.shouldSkipContentRead(at: brokenLink), "broken symlink is unknown")
check(scan.shouldSkipContentRead(at: alias), "directory alias must check cloud target")
check(!scan.shouldSkipContentRead(at: localAlias), "local alias remains readable")
blockedAliases.insert(fixturePath(localAlias))
check(scan.shouldSkipContentRead(at: localAlias), "undownloaded alias must not be resolved")
blockedAliases.remove(fixturePath(localAlias))
check(scan.shouldSkipContentRead(at: root.appendingPathComponent("missing")), "missing URL must not be read")

// A new scan must discard even a cached negative result from the same URL instance.
states[fixturePath(local)] = .ubiquitous
check(!scan.shouldSkipContentRead(at: localImage), "current scan retains its directory snapshot")
check(context().shouldSkipContentRead(at: localImage), "new scan must see changed directory state")
states[fixturePath(local)] = .local

for differentDirs in [false, true] {
    directoryReads.removeAll()
    fileReads.removeAll()
    let preview = context()
    let selected = findImageURLs(in: local, maxDepth: 5, maxImages: 100, preferDifferentDirs: differentDirs, timeout: 10, cloudScan: preview)
    let paths = Set(selected.map { fixturePath($0) })
    check(paths.contains(fixturePath(localImage)) && paths.contains(fixturePath(nestedImage)), "local previews remain available in both modes")
    check(!paths.contains(fixturePath(cloudImage)) && !paths.contains(fixturePath(downloadedImage)) && !paths.contains(fixturePath(deepCloudImage)), "never enter cloud directories for preview")
    check(!paths.contains(fixturePath(unknownImage)) && !paths.contains(fixturePath(hiddenImage)), "unknown and hidden content stay excluded")
    check(!paths.contains(fixturePath(fileLink)) && !paths.contains(fixturePath(alias)), "cloud link targets stay excluded")
    check(directoryReads[fixturePath(nestedCloud)] == 1, "deep directory must be independently checked once")
    check(findImageURLs(in: cloud, maxDepth: 5, maxImages: 100, preferDifferentDirs: differentDirs, cloudScan: context()).isEmpty, "cloud preview root must be blocked")
    let shallow = findImageURLs(in: local, maxDepth: 1, maxImages: 100, preferDifferentDirs: differentDirs, cloudScan: context())
    check(!shallow.contains(nestedImage), "preserve recursion depth")
    globalVar.thumbnailExcludeList = [nestedLocal.path]
    let excluded = findImageURLs(in: local, maxDepth: 5, maxImages: 100, preferDifferentDirs: differentDirs, cloudScan: context())
    check(!excluded.contains(nestedImage), "preserve preview exclusion list")
    globalVar.thumbnailExcludeList = []
    check(findImageURLs(in: local, maxDepth: 5, maxImages: 1, preferDifferentDirs: differentDirs, cloudScan: context()).count == 1, "preserve result limit")
}

// Exercise real Foundation queries and fallback on the local fixture.
check(ICloudScanContext.readDirectoryState(at: local) == .local, "real local directory")
check(ICloudScanContext.readDirectoryState(at: localImage) == .unknown, "regular file cannot be treated as a parent directory")
check(ICloudScanContext.readDirectoryState(at: root.appendingPathComponent("missing")) == .unknown, "missing parent is unknown")
check(ICloudScanContext.readDirectoryState(at: URL(fileURLWithPath: "/VirtualFinderTagsFolder/Tag")) == .unknown, "virtual folder cannot supply parent policy")
check(ICloudScanContext.fileContentAvailable(at: localImage), "real local file")
check(!ICloudScanContext.fileContentAvailable(at: root.appendingPathComponent("missing")), "missing file is not local content")
VolumeManager.shared.external = true
check(ICloudScanContext.readDirectoryState(at: local) == .local, "preserve external-volume policy")
VolumeManager.shared.external = false
print("PASS: \(checks) checks; parent query counts, mixed sources, cloud/unknown children, scan lifetime, links/aliases, both recursive preview modes, real Foundation fallbacks")
