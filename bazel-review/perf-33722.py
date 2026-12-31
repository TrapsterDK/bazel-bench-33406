"""Builds Java libraries with workers, then builds them again after small edits."""

import java_edits
import perf

bench = perf.Benchmark(__doc__)
LIBRARIES = bench.size(80, 6)
edits = java_edits.JavaEdits(bench, LIBRARIES, ["clean", "api1", "api2", "leaf"])


def measure(bazel):
    result = edits.measure(bazel)
    return {**result, "later_started": sum(result[f"{phase}_started"] for phase in ("api1", "api2", "leaf"))}


bench.case(f"{LIBRARIES} java_library targets", measure, "later_started")
bench.finish(edits.counts(), {
    **edits.labels("wall_s", "cpu_s", "peak_mb"),
    "idle_mb": "memory of the server and its workers after the builds, MB",
})
