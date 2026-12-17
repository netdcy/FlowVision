#!/usr/bin/env python3
"""macOS: python3 Tests/run_svg_rendering_regression.py [--benchmark] [additional.svg]

Compile the production SVG loader and compare actual AppKit pixels with the
unwrapped geometry. No app launch or third-party dependencies are required.
"""
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
image = (root / 'FlowVision/Sources/Common/ImageProcess.swift').read_text()
loader = image[image.index('private func svgDataForNativeRendering('):image.index('\nextension NSImage {')]
arguments = sys.argv[1:]
benchmark = '--benchmark' in arguments
if benchmark:
    arguments.remove('--benchmark')
    # Keep the previous always-parse/reopen implementation as a timing baseline.
    legacy_body = loader[loader.index('    guard let document'):loader.index('\nprivate func loadNativeImage')]
    loader += '\nprivate func legacySVGData(_ data: Data) -> Data {\n' + legacy_body
    loader += '''
private func legacyLoad(_ url: URL) -> NSImage? {
    if let data = try? Data(contentsOf: url) {
        let normalized = legacySVGData(data)
        if normalized != data, let image = NSImage(data: normalized) { return image }
    }
    return NSImage(contentsOf: url)
}
'''
with tempfile.TemporaryDirectory(prefix='flowvision-svg-tests-') as directory:
    directory = Path(directory)
    source = directory / 'main.swift'
    source.write_text('import Cocoa\n' + loader + (root / 'Tests/SVGRenderingRegression.swift').read_text()
                      + ((root / 'Tests/SVGLoadingBenchmark.swift').read_text() if benchmark else ''))
    executable = directory / 'svg-rendering-regression'
    subprocess.run(['xcrun', 'swiftc', '-O', '-module-cache-path', str(directory / 'ModuleCache'), str(source), '-o', str(executable)], check=True)
    subprocess.run([str(executable), str(root / 'Tests/Fixtures/illustrator-switch.svg'), *arguments], check=True)
