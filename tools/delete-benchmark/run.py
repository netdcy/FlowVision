"""Run a real AppKit deletion against freshly generated, uniquely named PNGs."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import struct
import subprocess
import tempfile
import uuid
import zlib
from matrix import BASELINE_ID, TEST_ID, result_error

p = argparse.ArgumentParser()
p.add_argument("app", type=Path)
p.add_argument("count", type=int)
p.add_argument("batch", type=int)
p.add_argument("--keep", action="store_true", help="Keep this generated fixture, including any restored files")
p.add_argument("--parent", type=Path, default=Path(tempfile.gettempdir()))
p.add_argument("--metadata", action="store_true", help="Add JPEGs with EXIF dates, XMP ratings and Finder tags")
p.add_argument("--layout", choices=["grid", "justified", "waterfall"], default="grid")
p.add_argument("--sort", type=int, default=0)
p.add_argument("--edge", choices=["start", "middle", "end"], default="middle")
p.add_argument("--large", action="store_true")
p.add_argument("--scatter", action="store_true")
p.add_argument("--recursive", action="store_true")
p.add_argument("--case-alias", action="store_true", help="Create Photos and open it as photos on a case-insensitive volume")
args = p.parse_args()
if not 1 <= args.batch <= args.count <= 10000:
    p.error("Expected 1 <= batch <= count <= 10000")
info = plistlib.loads((args.app / "Contents/Info.plist").read_bytes())
identity = info["CFBundleIdentifier"]
if identity not in (BASELINE_ID + ".probe", TEST_ID + ".probe"):
    raise SystemExit("Expected an instrumented FlowVision comparison build")
exe = args.app / "Contents/MacOS" / info["CFBundleExecutable"]
nonce = str(uuid.uuid4())
parent_folder = args.parent.resolve()
if args.case_alias:
    case_fixture = Path(tempfile.mkdtemp(prefix="fv-case-", dir=parent_folder))
    parent_folder = case_fixture / "Photos"
    parent_folder.mkdir()
    if not (case_fixture / "photos").is_dir() or not (case_fixture / "photos").samefile(parent_folder):
        parent_folder.rmdir()
        case_fixture.rmdir()
        raise SystemExit("--case-alias needs a case-insensitive fixture volume; choose one with --parent")
root = parent_folder / ("fv-probe-" + nonce)
root.mkdir()
open_folder = case_fixture / "photos" / root.name if args.case_alias else root
print(f"Fixture: {root}", flush=True)

def chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))

def png(i):
    w, h = 32 + i % 17, 24 + i % 23
    rgb = bytes((i % 256, (i >> 8) % 256, 117))
    pixels = (b"\0" + rgb * w) * h
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(pixels)) + chunk(b"IEND", b""))

samples = []
if args.metadata:
    with tempfile.TemporaryDirectory() as temporary:
        script = Path(__file__).with_name("MetadataFixtures.swift")
        subprocess.run(["swift", str(script), temporary], check=True)
        samples = [path.read_bytes() for path in sorted(Path(temporary).glob("*.jpg"))]
        assert len(samples) == 5
tagged = {"Yellow": [], "Red": []}
manifest = {}
for i in range(args.count):
    parent = root
    if args.recursive:
        parent = root / str(i % 8)
        parent.mkdir(exist_ok=True)
    jpeg = args.metadata and i % 2 == 1
    ext = "jpg" if jpeg else "png"
    path = parent / f"{nonce}-{i:05d}.{ext}"
    data = samples[i % len(samples)] if jpeg else png(i)
    if args.metadata and i < 25:
        tagged["Yellow" if i % 2 else "Red"].append(path)
    path.write_bytes(data)
    manifest[path] = hashlib.sha256(data).digest()

for label, paths in tagged.items():
    if paths:
        attr = plistlib.dumps([label], fmt=plistlib.FMT_BINARY).hex()
        subprocess.run(["xattr", "-wx", "com.apple.metadata:_kMDItemUserTags", attr, *map(str, paths)], check=True)

env = dict(os.environ, FV_PROBE_FOLDER=str(open_folder), FV_PROBE_COUNT=str(args.count),
           FV_PROBE_BATCH=str(args.batch), FV_PROBE_LAYOUT=args.layout,
           FV_PROBE_SORT=str(args.sort), FV_PROBE_EDGE=args.edge,
           FV_PROBE_LARGE=str(int(args.large)), FV_PROBE_SCATTER=str(int(args.scatter)),
           FV_PROBE_RECURSIVE=str(int(args.recursive)))
try:
    app = subprocess.run([str(exe.resolve())], env=env, stdout=subprocess.PIPE,
                         stderr=subprocess.STDOUT, timeout=180)
    lines = app.stdout.decode(errors="replace").splitlines()
    report = next((json.loads(line[10:]) for line in lines if line.startswith("FV_RESULT ")),
                  {"error": f"Application exited {app.returncode}", "output_tail": lines[-8:]})
    if app.returncode and not report.get("error"):
        report["error"] = f"Application exited {app.returncode}"
except subprocess.TimeoutExpired:
    report = {"error": "Process timeout (inspect modal dialogs)"}

missing = [path for path in manifest if not path.exists()]
restored = 0
trash = Path.home() / ".Trash"
for path in missing:
    candidate = trash / path.name
    if candidate.is_file() and hashlib.sha256(candidate.read_bytes()).digest() == manifest[path]:
        # A hard link fails atomically if something recreated the source path.
        # Local fixtures live on the same data volume as the user Trash.
        os.link(candidate, path)
        candidate.unlink()
        restored += 1
wrong = [p for p, expected in manifest.items() if p.exists() and hashlib.sha256(p.read_bytes()).digest() != expected]
tag_mismatches = []
for label, paths in tagged.items():
    for path in paths:
        attribute = subprocess.run(["xattr", "-px", "com.apple.metadata:_kMDItemUserTags", str(path)],
                                   capture_output=True, text=True)
        if attribute.returncode or plistlib.loads(bytes.fromhex(attribute.stdout)) != [label]:
            tag_mismatches.append(path.name)
actual = {p.name for p in missing}
report.update(scatter=args.scatter, large=args.large, edge=args.edge, count=args.count, batch=args.batch, layout=args.layout, sort=args.sort, recursive=args.recursive, metadata=args.metadata, case_alias=args.case_alias,
              xcode=info.get("DTXcode"), xcode_build=info.get("DTXcodeBuild"),
              build=identity, missing_count=len(missing), verified_restored=restored,
              damaged_survivors=len(wrong), tag_mismatches=len(tag_mismatches), matches_requested="deleted" in report and actual == set(report.pop("deleted")))
error = result_error(report, behavior=env.get("FV_CHECK_BEHAVIOR") == "1", metadata=args.metadata)
if not args.keep and not error:
    for path in manifest:
        path.unlink()
    for parent in {path.parent for path in manifest} - {root}:
        if not any(parent.iterdir()):
            parent.rmdir()
    if not any(root.iterdir()):
        root.rmdir()
        if args.case_alias:
            parent_folder.rmdir()
            case_fixture.rmdir()
else:
    report["retained_fixture"] = str(root)
print(json.dumps(report, ensure_ascii=False), flush=True)
if error:
    raise SystemExit(error)
