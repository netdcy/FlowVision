"""Run serial A/B comparisons to avoid contention from simultaneous UI instances."""
import argparse
from dataclasses import dataclass
import itertools
import os
from pathlib import Path
import subprocess
import sys


TIMING_CASES = tuple(itertools.product((100, 1000, 5000, 10000), (1, 10, 100)))
BUILD_DIR = Path(os.environ.get("FV_BENCH_DIR", Path(__file__).resolve().parent / ".build")).resolve()
BASELINE_ID = "local.flowvision.deletebaseline"
TEST_ID = "local.flowvision.deletetest"


@dataclass(frozen=True)
class Case:
    count: int
    batch: int
    layout: str = "grid"
    sort: int = 0
    edge: str = "middle"
    scatter: bool = False
    large: bool = False
    recursive: bool = False
    case_alias: bool = False

    def options(self):
        args = ["--layout", self.layout, "--sort", str(self.sort), "--edge", self.edge]
        return args + ["--" + flag.replace("_", "-") for flag in ("scatter", "large", "recursive", "case_alias") if getattr(self, flag)]


def behavior_cases():
    """Yield gallery scenarios and whether their fixtures include varied metadata."""
    layouts = ("grid", "justified", "waterfall")
    edges = ("start", "middle", "end")
    for sort in range(21):
        for index, layout in enumerate(layouts):
            yield Case(100, 10, sort=sort, layout=layout, edge=edges[(sort + index) % len(edges)]), True
    for layout in layouts:
        yield Case(100, 10, scatter=True, layout=layout), False
        yield Case(100, 1, large=True, layout=layout), False
    for case in (
        Case(5001, 10, edge="end"), Case(100, 1, edge="start"),
        Case(100, 100, edge="start"), Case(1, 1, large=True),
        Case(1000, 10, recursive=True, layout="waterfall"), Case(10000, 10, recursive=True, layout="justified"),
        Case(300, 10, case_alias=True),
    ):
        yield case, False


def result_error(row, *, behavior=False, metadata=False):
    if row.get("error"):
        return row["error"]
    if (not row.get("matches_requested") or row.get("damaged_survivors") != 0
            or row.get("tag_mismatches", 0) != 0 or row.get("missing_count") != row["batch"]
            or row.get("verified_restored") != row["batch"]):
        return "File verification failed"
    candidate = row["build"].removesuffix(".probe") == TEST_ID
    cached = row.get("cache_before_survivors")
    if candidate and row.get("selection_count") != int(row["count"] > row["batch"]):
        return "Unexpected number of selected fixture images"
    if candidate and (not row.get("selected_next") or not row.get("large_ok") or cached is None
                      or row.get("cache_retained") != cached):
        return "Selection, large view or thumbnail cache verification failed"
    if behavior:
        if not candidate or not all(row.get(key) for key in ("behavior_checked", "order_before_ok", "order_after_ok", "anchor_ok")):
            return "Order or scroll verification failed"
        if row["count"] > row["batch"] and cached == 0:
            return "No cached surviving thumbnail was available to verify"
        if metadata and row["primary_value_count"] is not None and row["primary_value_count"] < 2:
            return f"Fixture has no variation for sort {row['sort']}"
        if row.get("observed_sort") != row["sort"]:
            return f"Requested sort {row['sort']}, observed {row.get('observed_sort')}"
    return None


def run(args, variant, case, metadata=False):
    here = Path(__file__).resolve().parent
    product = args.products or BUILD_DIR / "delete-probes"
    cmd = [sys.executable, str(here / "run.py"), str(product / f"FlowVision {variant}.app"),
           str(case.count), str(case.batch), *case.options()]
    if metadata:
        cmd.append("--metadata")
    if args.parent:
        cmd += ["--parent", str(args.parent)]
    if args.suite != "behavior":
        subprocess.run(cmd, check=True)
        return
    print("Checking", case, flush=True)
    subprocess.run(cmd, env={**os.environ, "FV_CHECK_BEHAVIOR": "1"}, check=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("suite", choices=["timing", "behavior"])
    parser.add_argument("--variant", choices=["Baseline", "Test"], help="Time one build when reusing measurements of the other")
    parser.add_argument("--repeats", type=int, default=3)
    parser.add_argument("--parent", type=Path)
    parser.add_argument("--products", type=Path, help="Directory containing the instrumented builds")
    args = parser.parse_args()
    if args.suite == "timing":
        for repeat in range(args.repeats):
            for size, batch in TIMING_CASES:
                variants = ["Baseline", "Test"] if repeat % 2 == 0 else ["Test", "Baseline"]
                for variant in ([args.variant] if args.variant else variants):
                    run(args, variant, Case(size, batch))
    else:
        for case, metadata in behavior_cases():
            run(args, "Test", case, metadata)


if __name__ == "__main__":
    main()
