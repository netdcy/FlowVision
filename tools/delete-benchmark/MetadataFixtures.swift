// A small set of real JPEGs for the sort checks. The timing suite uses PNGs.
import Foundation
import CoreGraphics
import ImageIO

let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
for index in 0..<5 {
    let width = 40 + 7 * index
    let context = CGContext(data: nil, width: width, height: 36, bitsPerComponent: 8,
                            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(red: CGFloat(index) / 5, green: 0.5, blue: 0.25, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: 36))
    let url = directory.appendingPathComponent("\(index).jpg")
    let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil)!
    let metadata = CGImageMetadataCreateMutable()
    let date = "2024:08:0\(5 - index) 12:00:00" as CFString
    precondition(CGImageMetadataSetValueMatchingImageProperty(metadata, kCGImagePropertyExifDictionary,
                                                              kCGImagePropertyExifDateTimeOriginal, date))
    precondition(CGImageMetadataSetValueWithPath(metadata, nil, "xmp:Rating" as CFString, (index + 1) as NSNumber))
    CGImageDestinationAddImageAndMetadata(destination, context.makeImage()!, metadata, nil)
    precondition(CGImageDestinationFinalize(destination))
    let source = CGImageSourceCreateWithURL(url as CFURL, nil)!
    let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)! as NSDictionary
    let exif = properties[kCGImagePropertyExifDictionary] as? NSDictionary
    precondition(exif?[kCGImagePropertyExifDateTimeOriginal] as? String == date as String)
    let decoded = CGImageSourceCopyMetadataAtIndex(source, 0, nil)!
    precondition(CGImageMetadataCopyStringValueWithPath(decoded, nil, "xmp:Rating" as CFString) as String? == String(index + 1))
}
