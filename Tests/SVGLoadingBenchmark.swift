
// Run with: python3 Tests/run_svg_rendering_regression.py --benchmark
// Distinct local files, warm filesystem cache, no application image cache.
// Report the median of three passes with rotated loader order; timings are
// diagnostic, not assertions, and do not represent full collection-view FPS.
let benchmarkRoot = FileManager.default.temporaryDirectory.appendingPathComponent("svg-benchmark-\(UUID())")
try FileManager.default.createDirectory(at: benchmarkRoot, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: benchmarkRoot) }
let simple = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"512\" height=\"512\"><circle cx=\"256\" cy=\"256\" r=\"200\" fill=\"red\"/></svg>"
let shapes = (0..<1500).map { "<rect x=\"\($0 % 500)\" y=\"\(($0 * 7) % 500)\" width=\"10\" height=\"10\"/>" }.joined()
let complex = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"512\" height=\"512\">\(shapes)</svg>"
let loaders: [(String, (URL) -> NSImage?)] = [
    ("native", { NSImage(contentsOf: $0) }),
    ("previous", legacyLoad),
    ("optimized", { loadNativeImage(url: $0) })
]
print("Benchmark: median of 3 passes; warm local files; no image cache")
for (name, svg, count) in [("simple", simple, 500), ("complex", complex, 100), ("illustrator", fixture, 500)] {
    let urls = try (0..<count).map { index -> URL in
        let url = benchmarkRoot.appendingPathComponent("\(name)-\(index).svg")
        try Data(svg.utf8).write(to: url)
        return url
    }
    // Prime framework initialization before timing.
    for (_, load) in loaders { _ = autoreleasepool { load(urls[0])?.size } }
    for rasterize in [false, true] {
        var times = [[Double]](repeating: [], count: loaders.count)
        for pass in 0..<3 {
            for offset in 0..<loaders.count {
                let index = (pass + offset) % loaders.count
                let load = loaders[index].1
                let start = ProcessInfo.processInfo.systemUptime
                for url in urls {
                    autoreleasepool {
                        guard let image = load(url) else { preconditionFailure("Cannot load \(url)") }
                        precondition(image.size.width == 512)
                        if rasterize {
                            var rect = NSRect(x: 0, y: 0, width: 128, height: 128)
                            precondition(image.cgImage(forProposedRect: &rect, context: nil, hints: nil) != nil)
                        }
                    }
                }
                times[index].append((ProcessInfo.processInfo.systemUptime - start) * 1000)
            }
        }
        for index in loaders.indices {
            print("\(name) files=\(count) bytes/file=\(svg.utf8.count) \(rasterize ? "load+raster" : "load+size") \(loaders[index].0): \(String(format: "%.1f", times[index].sorted()[1])) ms")
        }
    }
}
