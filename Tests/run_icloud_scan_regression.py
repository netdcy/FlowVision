#!/usr/bin/env python3
"""macOS: python3 Tests/run_icloud_scan_regression.py

Compile the production scan policy and folder-preview search without launching AppKit.
Cloud states are injected; fixtures, directory enumeration, symlinks and aliases are real.
No iCloud account, network access or downloads are required.
"""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
common = (root / 'FlowVision/Sources/Common/Common.swift').read_text()
image = (root / 'FlowVision/Sources/Common/ImageProcess.swift').read_text()
policy = common[common.index('final class ICloudScanContext {'):common.index('\n@propertyWrapper')]
search = image[image.index('func findImageURLs('):image.index('\nfunc ', image.index('func findImageURLs(') + 5)]
video_probe = image[image.index('func isNotFalseTsVideoFile('):image.index('\nfunc getFileInfo(')]
stubs = '''import Foundation
final class VolumeManager {
    static let shared = VolumeManager()
    var external = false
    func isExternalVolume(_ url: URL) -> Bool { external }
}
struct PreviewSettings {
    var HandledFolderThumbExtensions: Set<String> = ["jpg", "ts"]
    var thumbnailExcludeList: [String] = []
    var randomFolderThumb = false
}
var globalVar = PreviewSettings()
enum TestLogLevel { case warn }
func log(_ message: String, level: TestLogLevel) {}
'''
with tempfile.TemporaryDirectory(prefix='flowvision-icloud-tests-') as directory:
    directory = Path(directory)
    source = directory / 'main.swift'
    source.write_text(stubs + policy + video_probe + search + (root / 'Tests/ICloudScanRegression.swift').read_text())
    executable = directory / 'icloud-scan-regression'
    subprocess.run(['xcrun', 'swiftc', '-module-cache-path', str(directory / 'ModuleCache'), str(source), '-o', str(executable)], check=True)
    subprocess.run([str(executable)], check=True)
