// Run with: python3 Tests/run_svg_rendering_regression.py
var checks = 0
func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    precondition(condition(), message)
    checks += 1
}
func pixels(_ image: NSImage) -> [UInt8] {
    let width = 512, height = 512
    var result = [UInt8](repeating: 0, count: width * height * 4)
    guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
        preconditionFailure("Cannot rasterize SVG")
    }
    result.withUnsafeMutableBytes { buffer in
        let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    return result
}
// Render only the fixture's original fallback group, without introducing another CSS target.
func referencePixels(_ svg: String) -> [UInt8] {
    let start = svg.range(of: "<switch>")!.lowerBound
    let end = svg.range(of: "</foreignObject>")!.upperBound
    let reference = svg.replacingCharacters(in: start..<end, with: "")
        .replacingOccurrences(of: "</switch>", with: "")
    return pixels(NSImage(data: Data(reference.utf8))!)
}
func normalizedPixels(_ svg: String) -> [UInt8] {
    let data = svgDataForNativeRendering(Data(svg.utf8))
    return pixels(NSImage(data: data)!)
}

let fixture = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
let expected = referencePixels(fixture)
check(stride(from: 3, to: expected.count, by: 4).filter { expected[$0] > 0 }.count > 60_000,
      "Reference silhouette must contain visible geometry")
for path in CommandLine.arguments.dropFirst() {
    let url = URL(fileURLWithPath: path)
    let loaded = loadNativeImage(url: url)!
    check(loaded.size == NSSize(width: 512, height: 512), "Keep SVG dimensions")
    check(pixels(loaded) == expected, "Illustrator fallback must match reference geometry: \(path)")
    check(!(loaded.representations.first is NSBitmapImageRep), "Keep vector representation for zooming")
}
let fixed = svgDataForNativeRendering(Data(fixture.utf8))
check(svgDataForNativeRendering(fixed) == fixed, "Normalization must be idempotent")
for (name, content) in [
    ("space between tspans", #"<text x="10" y="80" font-size="50"><tspan>A</tspan> <tspan>B</tspan></text>"#),
    ("group opacity", "<style>g { opacity: 0.5 }</style>"),
    ("group translation", "<style>g { transform: translate(20px, 0) }</style>")
] {
    let svg = fixture.replacingOccurrences(of: "<switch>", with: content + "<switch>")
    check(normalizedPixels(svg) == referencePixels(svg), "Preserve \(name)")
}
// A transform on the switch must still apply to the fallback.
let transform = "transform=\"translate(10,0)\""
let transformed = fixture.replacingOccurrences(of: "<switch>", with: "<switch \(transform)>")
let transformedReference = fixture.replacingOccurrences(of: "<g ", with: "<g \(transform) ")
check(normalizedPixels(transformed) == referencePixels(transformedReference), "Keep the switch transform")
for (name, input) in [
    ("ordinary SVG", "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"32\" height=\"32\"><rect width=\"32\" height=\"32\"/></svg>"),
    ("different extension", fixture.replacingOccurrences(of: "requiredExtensions=\"&ns_ai;\"", with: "requiredExtensions=\"urn:other\"")),
    ("conditional fallback", fixture.replacingOccurrences(of: "<g i:extraneous", with: "<g systemLanguage=\"fr\" i:extraneous")),
    ("conditional switch", fixture.replacingOccurrences(of: "<switch>", with: "<switch requiredFeatures=\"urn:unsupported\">")),
    ("extra branch", fixture.replacingOccurrences(of: "</switch>", with: "<g/></switch>")),
    ("foreign namespace", fixture.replacingOccurrences(of: "http://www.w3.org/2000/svg", with: "urn:not-svg"))
] {
    let data = Data(input.utf8)
    check(svgDataForNativeRendering(data) == data, "Preserve \(name) byte-for-byte")
}
// Ensure XML namespace prefixes do not prevent recognition of the wrapper.
let prefixed = fixture.replacingOccurrences(of: "xmlns:x=", with: "xmlns:s=\"http://www.w3.org/2000/svg\" xmlns:x=")
    .replacingOccurrences(of: "<switch>", with: "<s:switch>")
    .replacingOccurrences(of: "</switch>", with: "</s:switch>")
check(normalizedPixels(prefixed) == expected, "Recognize prefixed SVG switch elements")
let localNamespace = fixture
    .replacingOccurrences(of: "<switch>", with: #"<switch xmlns:s="http://www.w3.org/2000/svg">"#)
    .replacingOccurrences(of: "<g ", with: "<s:g ")
    .replacingOccurrences(of: "</g>", with: "</s:g>")
check(normalizedPixels(localNamespace) == expected, "Keep the fallback's locally declared namespace")
for (encoding, name): (String.Encoding, String) in [(.utf16LittleEndian, "UTF-16LE"), (.utf16BigEndian, "UTF-16BE")] {
    let wideFixture = fixture.replacingOccurrences(of: "encoding=\"UTF-8\"", with: "encoding=\"\(name)\"")
    let data = wideFixture.data(using: encoding)!
    let normalized = svgDataForNativeRendering(data)
    check(normalized != data, "Wide-encoded SVG must not skip normalization")
    check(pixels(NSImage(data: normalized)!) == expected, "Keep rendering for wide-encoded SVG")
}
// A transparent image is valid and must remain transparent.
let empty = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"512\" height=\"512\"/>".utf8)
check(svgDataForNativeRendering(empty) == empty, "Preserve intentionally empty SVG")
check(pixels(NSImage(data: empty)!).allSatisfy { $0 == 0 }, "Empty SVG stays transparent")
print("SVG rendering regression: \(checks) checks passed")
