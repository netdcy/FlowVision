# Local deletion regression tests

Run these on macOS with Xcode, Python 3.9 or newer and a logged-in desktop session. The AppKit probe opens a real gallery, waits for its items to load, selects fixture photos and invokes the application's ordinary Move to Trash handler. The runner creates uniquely named PNGs on the local volume, restores the files from the user's Trash, compares SHA-256 digests and checks Finder tags on the metadata fixtures. It retains the fixture on failure.

## Build the two probes

From the repository root, run:

```sh
tools/delete-benchmark/build.sh baseline
tools/delete-benchmark/build.sh test
```

The script builds the upstream 1.7.6 sources (commit `d16f20e`) and the current checkout in separate Release build directories. The first build downloads the project dependencies. Each test app has its own bundle identifier, preferences, support directory and Finder-tag index. Neither build needs installing. Build products and dependency caches live under `tools/delete-benchmark/.build/` by default. Set `FV_BENCH_DIR` to use a different build directory.

## Reproduce single-photo and group deletion

```sh
probes="${FV_BENCH_DIR:-tools/delete-benchmark/.build}/delete-probes"
for batch in 1 10; do
    python3 tools/delete-benchmark/run.py "$probes/FlowVision Baseline.app" 10000 "$batch"
    python3 tools/delete-benchmark/run.py "$probes/FlowVision Test.app" 10000 "$batch"
done
```

Each command prints its fixture path followed by a JSON result. `items_ms` measures time from entering the confirmed handler to the first observation of the expected item count that remains stable. Polling is every 20 ms. `return_ms` measures time until control returns to the caller. `selected_next` checks the selected survivor in gallery order, `anchor_error_after_clamp_pt` measures its reachable vertical offset (or that of a visible survivor), and `cache_retained` counts surviving cached thumbnail objects that are still the same objects.

Use a temporary folder on the same local volume as the user's Trash. Restoring a generated file requires the test process to be able to access that file in the Trash. The baseline also uses Finder automation. Complete any first-run macOS permission dialog before recording timings.

## Run the regression suite

```sh
python3 tools/delete-benchmark/matrix.py behavior
python3 tools/delete-benchmark/matrix.py timing --repeats 3
```

The behavior suite checks all 21 sort modes in Grid, Justified and Waterfall layouts, contiguous and scattered selections, folder edges, large-image and recursive views. Its final mixed-case path fixture uses a case-insensitive volume. The timing suite runs both probes serially on folders of 100, 1,000, 5,000 and 10,000 photos with batches of 1, 10 and 100. It alternates build order between repetitions. With an earlier release, loss of selection or scroll position is recorded in the timing output. The patched build must preserve its selection and thumbnail cache. The behavior suite also asserts the anchor position and remaining sort order.

The file-operation contract tests use a temporary directory and check partial success, overlapping requests, changed file identities and recursive deletion. They can run without opening the gallery:

```sh
testdir=$(mktemp -d)
xcrun swiftc FlowVision/Sources/ViewControllerExtension/FileDeletion.swift \
    tools/delete-benchmark/DeletionContractTests.swift -o "$testdir/deletion-contracts"
"$testdir/deletion-contracts"
```
