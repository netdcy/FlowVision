"""Attach the AppKit probe to a disposable source copy made by build.sh."""
from pathlib import Path
import re
import sys


root = Path(sys.argv[1]).resolve()
label = sys.argv[2]
if label not in ("Baseline", "Test") or root.name != f"pr-probe-{label.lower()}-source":
    raise SystemExit("Expected the disposable source directory created by build.sh")
sources = root / "FlowVision/Sources"


def replace_once(path, original, replacement):
    text = path.read_text()
    if text.count(original) != 1:
        raise SystemExit(f"Unexpected {path.name}, expected exactly one {original!r}")
    path.write_text(text.replace(original, replacement))


# These paths are hard-coded in the distributed app, independently of its bundle ID.
support = f"FlowVision {label} Probe"
for file in ("Common.swift", "FinderTag.swift", "Log.swift"):
    replace_once(sources / "Common" / file, 'appendingPathComponent("FlowVision"',
                 f'appendingPathComponent("{support}"')
replace_once(sources / "Common/Log.swift", '".FlowVision.log"', f'".{support}.log"')

app = sources / "AppDelegate.swift"
entry = '        log("Start applicationDidFinishLaunching")'
replace_once(app, entry, entry + '''
        guard let folder = ProcessInfo.processInfo.environment["FV_PROBE_FOLDER"] else { exit(2) }
        return FlowVisionProbe.run(self, folder: URL(fileURLWithPath: folder, isDirectory: true))
''')
with app.open("a") as stream:
    stream.write("\n" + Path(__file__).with_name("Probe.swift").read_text())

operation = sources / "ViewControllerExtension/FileOperation.swift"
if label == "Baseline":
    # Always exercise ordinary Trash on the generated fixture, even if Shift
    # is held or the test bundle lacks Finder permission. Keep the actual I/O.
    replace_once(operation, "let isShiftPressed = isShiftKeyPressed()", "let isShiftPressed = false")
    replace_once(operation, "if isShowPrompt || !ifHasPermission || VolumeManager.shared.isExternalVolume(urls.first!) {",
                 "if isShowPrompt {")
    for stage, statement in [
        ("FinderPermission", "let ifHasPermission = requestAppleEventsPermission()"),
        ("FinderMove", "scriptObject.executeAndReturnError(&error)"),
        ("Index", "EnhancedIndex.handleFilesDeleted(urlsToDelete.map { $0.path })"),
    ]:
        replace_once(operation, statement, f'ProbeStages.mark("{stage}", begin: true)\n'
                     + statement + f'\nProbeStages.mark("{stage}", begin: false)')

# The patched app emits signposts for deletion. Also measure the expensive
# refresh/layout stages shared with the baseline.
for file in ("ViewControllerExtension/FileOperation.swift", "ViewControllerExtension/FileDeletion.swift",
             "ViewControllerExtension/LayoutManagement.swift"):
    path = sources / file
    if path.exists():
        text = re.sub(r'(?m)^([ \t]*)(os_signpost\(\.(begin|end), log: [^,]+, name: "([^"]+)",)',
                      lambda m: f'{m[1]}ProbeStages.mark("{m[4]}", begin: {str(m[3] == "begin").lower()})\n{m[1]}{m[2]}',
                      path.read_text())
        path.write_text(text)

for file, names in {
    "ViewControllerExtension/FileSystem.swift": ["treeTraversal", "switchFolder"],
    "ViewControllerExtension/LayoutManagement.swift": ["recalcLayout", "refreshAll"],
    "Views/Layout.swift": ["prepare"],
}.items():
    path = sources / file
    text = path.read_text()
    for name in names:
        text = re.sub(r'(func ' + name + r'\([^{}]*?\)[^{}\n]*\{)',
                      lambda m: m[0] + f'\n        ProbeStages.mark("{name}", begin: true)\n'
                      + f'        defer {{ ProbeStages.mark("{name}", begin: false) }}', text)
    path.write_text(text)
