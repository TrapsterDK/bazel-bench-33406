"""Builds Java libraries with and without sandboxed workers, then builds them again after an edit."""

import java_edits
import perf

WORKERS = 4

bench = perf.Benchmark(__doc__)
LIBRARIES = bench.size(40, 6)
edits = java_edits.JavaEdits(bench, LIBRARIES, ["clean", "api1"])


def sandboxed(bazel):
    # Bazel ignores --worker_sandboxing for multiplex workers, which Javac has by default.
    result = edits.measure(bazel, "--worker_sandboxing", "--noworker_multiplex",
                           f"--worker_max_instances={WORKERS}")
    workers = bazel.output_base / "bazel-workers"
    sandboxes = list(workers.glob("worker-*-Javac/_main"))
    # A file that several sandboxes share has a link in each of them and one in _inputs.
    shared = [path for path in workers.glob("_inputs/*") if path.stat().st_nlink > 2]
    result.update(sandboxes=len(sandboxes), shared=len(shared),
                  shared_mb=sum(path.stat().st_size for path in shared) // 2**20)
    if len(sandboxes) < 2:
        raise SystemExit(f"{bazel.name}: fewer than two sandboxed Javac workers: {result}")
    if bool(shared) != (bazel.name == "fix"):
        raise SystemExit(f"{bazel.name}: wrong number of shared inputs: {result}")
    # Each side copies a JDK, so a lower count means that the counter misses copied files.
    if result["clean_written_mb"] < 50:
        raise SystemExit(f"{bazel.name}: the copies are missing in the bytes written: {result}")
    return result


def unsandboxed(bazel):
    return {**edits.measure(bazel), "sandboxes": 0, "shared": 0, "shared_mb": 0}


bench.case(f"{LIBRARIES} java_library targets, sandboxed singleplex workers", sandboxed, "shared")
bench.case(f"{LIBRARIES} java_library targets, default workers", unsandboxed)
bench.finish({
    **edits.counts(),
    "sandboxes": "sandboxes of Javac workers after the builds",
    "shared": "inputs that several sandboxes share",
    "shared_mb": "size of the shared inputs, MB",
}, {
    **edits.labels("wall_s", "cpu_s", "written_mb", "disk_mb"),
    "idle_mb": "memory of the server and its workers after the builds, MB",
})
