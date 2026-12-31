"""Builds with a remote cache, without its outputs, and with alternatives in --remote_download_regex."""

import perf
import perf_remote_outputs

bench = perf.Benchmark(__doc__, 20)
perf_remote_outputs.run(bench, {"": ([r".*/testlogs/.*|.*\.coverage_sources\.txt"], True)})
bench.finish({"samples": "CPU samples in the regex engine for remote outputs",
              "all_samples": "all CPU samples"},
             {key: perf.LABELS[key] for key in ("wall_s", "server_cpu_s")})
