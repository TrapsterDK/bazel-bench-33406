"""Builds with a remote cache, without its outputs, and with groups in --remote_download_regex."""

import perf
import perf_remote_outputs

bench = perf.Benchmark(__doc__, 20)
perf_remote_outputs.run(bench, {
    "pattern of #32287: ": ([
        r".*(((synced_folder_failure|model_configuration_markers|personal_api_keys)_browser_test"
        r"|run_admin_panel_e2e)/test.outputs(/.*)?"
        r"|build/vulnerability/repository_report[.](grype[.]json|summary(/.*)?))",
    ], True),
    # The regex engine still sees the 40% of the outputs that are below testlogs.
    "two patterns: ": ([
        r".*/testlogs/.*/(coverage\.dat|test\.[^/]*(/.*)?|test_attempts/.*)",
        r".*-real-[^/]*(\.pb|-request\.json|-skips\.txt)",
    ], False),
}, below_testlogs=16)
bench.finish({"samples": "CPU samples in the regex engine for remote outputs",
              "all_samples": "all CPU samples"},
             {key: perf.LABELS[key] for key in ("wall_s", "server_cpu_s")})
