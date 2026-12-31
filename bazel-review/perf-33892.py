"""Builds Java libraries with and without sandboxed workers, then builds them again after an edit."""

import java_edits
import perf

bench = perf.Benchmark(__doc__)
LIBRARIES = bench.size(40, 6)
edits = java_edits.JavaEdits(bench, LIBRARIES, ["clean", "api1"])


def sandboxed(bazel):
    result = edits.measure(bazel, "--worker_sandboxing", "--worker_max_instances=4")
    workers = bazel.output_base / "bazel-workers"
    if not any(workers.glob("*Javac*")):
        raise SystemExit("there are no sandboxed Javac workers")
    inputs = workers / "_inputs"
    shared = sum(path.is_file() for path in inputs.rglob("*")) if inputs.exists() else 0
    return {**result, "shared": shared}


def unsandboxed(bazel):
    return {**edits.measure(bazel), "shared": 0}


bench.case(f"{LIBRARIES} java_library targets, sandboxed workers", sandboxed, "shared")
bench.case(f"{LIBRARIES} java_library targets, default workers", unsandboxed)
bench.finish({**edits.counts(), "shared": "shared input copies after the builds"}, {
    **edits.labels("wall_s", "cpu_s", "written_mb", "disk_mb"),
    "idle_mb": "memory of the server and its workers after the builds, MB",
})
