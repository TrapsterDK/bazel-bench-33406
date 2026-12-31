"""Alternates variants of rules_cc and measures how long Bazel analyses a project.

usage: cc-analysis-bench.py WORK ROUNDS MAX_SECONDS TARGET...

WORK holds one folder per variant: ws-NAME (the project; $BENCH_SUBDIR is the module in it)
and rules_cc-NAME. "base" and "same" are identical copies, so their difference is the noise.

Per round and variant, on a new server: one `build --nobuild` (cold), then one with another
--define, which throws the analysis away and repeats it on the warm server (warm).

Targets that fail analysis on "base" are left out for every variant. A variant that fails on
other targets, or with another message, ends the script with an error.
"""

import json
import os
import random
import re
import statistics
import subprocess
import sys
import time

VARIANTS = ["base", "same", "args", "plain"]
PHASES = ["cold", "warm"]
METRICS = {
    "wall": "wallTimeInMs",
    "cpu": "cpuTimeInMs",
    "analysis": "analysisPhaseTimeInMs",
}
MIN_ROUNDS = 10
# More failures on base than this mean that the project does not fit this rules_cc.
MAX_EXCLUDED = 5

work, rounds, max_seconds = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
targets = sys.argv[4:]


def bazel(variant, command, *args, may_fail=False):
    process = subprocess.run(
        [
            "bazel",
            "--nohome_rc",
            f"--output_base={work}/ob-{variant}",
            "--host_jvm_args=-Xmx8g",
            command,
            *args,
        ],
        cwd=os.path.join(work, f"ws-{variant}", os.environ.get("BENCH_SUBDIR", "")),
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
    )
    if process.returncode and not may_fail:
        sys.exit(f"ERROR: {command} on {variant}: exit {process.returncode}\n{process.stdout[-6000:]}")
    return process.stdout


def common(variant):
    return [
        "--noannounce_rc",
        "--color=no",
        "--curses=no",
        "--lockfile_mode=update",
        f"--override_module=rules_cc={work}/rules_cc-{variant}",
    ]


def failures(variant):
    """The targets that fail analysis, and the errors."""
    output = bazel(
        variant, "build", "--nobuild", "--keep_going", *common(variant), "--", *targets, may_fail=True
    )
    labels = set(re.findall(r"errors encountered while analyzing target '(?:@@)?(//[^']+)'", output))
    if not labels and "Build did NOT complete successfully" in output:
        sys.exit(f"ERROR: {variant} fails, but not in the analysis of a target\n{output[-6000:]}")
    errors = {
        line.replace(f"-{variant}/", "/")
        for line in output.splitlines()
        if line.startswith("Error")
    }
    return labels, errors


def count_toolchains():
    """How many toolchain configurations the measured targets need. Only for the record."""
    found = bazel("base", "query", *common("base"), '//... except attr("tags", "[\\[ ]manual[,\\]]", //...)')
    labels = [l for l in found.splitlines() if l.startswith("//") and f"-{l}" not in targets]
    query = f"{work}/toolchains.query"
    with open(query, "w") as out:
        quoted = " ".join(f'"{label}"' for label in labels)
        out.write(f'kind("cc_toolchain_config rule", deps(set({quoted})))')
    output = bazel("base", "cquery", *common("base"), f"--query_file={query}", may_fail=True)
    configured = {l for l in output.splitlines() if re.search(r" \([0-9a-f]+\)$", l)}
    print(f"configured cc_toolchain_config targets: {len(configured)}", flush=True)
    if not configured:
        print(output[-3000:])


def analyse(variant, define, *extra):
    events = f"{work}/bep-{variant}.json"
    bazel(
        variant,
        "build",
        "--nobuild",
        *common(variant),
        f"--define=round={define}",
        f"--build_event_json_file={events}",
        *extra,
        "--",
        *targets,
    )
    with open(events) as lines:
        for line in lines:
            event = json.loads(line)
            if "buildMetrics" in event:
                timing = event["buildMetrics"]["timingMetrics"]
                return {name: int(timing[key]) / 1000 for name, key in METRICS.items()}
    sys.exit("ERROR: no buildMetrics event")


def interval(differences):
    """95% bootstrap interval of the median."""
    generator = random.Random(1)
    medians = sorted(
        statistics.median(generator.choices(differences, k=len(differences))) for _ in range(10000)
    )
    return medians[250], medians[9749]


start = time.monotonic()
failed = {}
for variant in VARIANTS:
    # Not measured: also fetches everything and writes the lock file.
    failed[variant] = failures(variant)
    bazel(variant, "shutdown")
base_labels, base_errors = failed["base"]
for label in sorted(base_labels):
    print(f"left out, fails analysis on base: {label}")
for error in sorted(base_errors):
    print(f"  {error[:300]}")
for variant in VARIANTS:
    if failed[variant] != failed["base"]:
        labels, errors = failed[variant]
        print(f"targets: {sorted(labels ^ base_labels)}")
        for error in sorted(errors ^ base_errors):
            print(f"  {error[:2000]}")
        sys.exit(f"RESULT {variant}: fails analysis differently from base")
if len(base_labels) > MAX_EXCLUDED:
    sys.exit(f"ERROR: {len(base_labels)} targets fail on base, more than {MAX_EXCLUDED}")
print("every variant fails on the same targets with the same messages", flush=True)
targets += [f"-{label}" for label in sorted(base_labels)]

count_toolchains()
bazel("base", "shutdown")
for variant in VARIANTS:
    # From here on any failure is an error.
    analyse(variant, "warmup")
    bazel(variant, "shutdown")
print(f"fetched after {time.monotonic() - start:.0f} s", flush=True)

samples = {(v, p, m): [] for v in VARIANTS for p in PHASES for m in METRICS}
done = 0
for number in range(rounds):
    if time.monotonic() - start > max_seconds:
        print(f"stopped after {done} rounds: out of time")
        break
    # Every variant takes every position, with different neighbours before it.
    order = VARIANTS[number % 4 :] + VARIANTS[: number % 4]
    if number // 4 % 2:
        order.reverse()
    for variant in order:
        for phase in PHASES:
            timing = analyse(variant, f"{number}-{phase}")
            for metric, value in timing.items():
                samples[variant, phase, metric].append(value)
            print(f"round {number + 1} {variant} {phase} {timing}", flush=True)
        bazel(variant, "shutdown")
    done += 1

if done < MIN_ROUNDS:
    sys.exit(f"ERROR: only {done} rounds, {MIN_ROUNDS} are needed")

clear = {}
print(f"\n{done} rounds, seconds. saved = base minus variant in the same round.")
print("phase metric   variant  median (range)            median saved [95% interval]    faster in")
for phase in PHASES:
    for metric in METRICS:
        base = samples["base", phase, metric]
        noise = None
        for variant in VARIANTS:
            values = samples[variant, phase, metric]
            text = f"{phase:5} {metric:8} {variant:8} {statistics.median(values):7.2f} ({min(values):.2f} to {max(values):.2f})"
            if variant != "base":
                saved = [b - v for b, v in zip(base, values)]
                median = statistics.median(saved)
                low, high = interval(saved)
                wins = sum(s > 0 for s in saved)
                text += f"  {median:+.2f} s = {100 * median / statistics.median(base):+.1f}% [{low:+.2f}, {high:+.2f}]  {wins}/{done}"
                if variant == "same":
                    # Two identical copies: any difference between them is noise.
                    noise = max(abs(low), abs(high))
                else:
                    clear[variant, phase, metric] = low > noise
                    text += "  CLEAR" if low > noise else "  within noise"
            print(text)

print()
for variant in ["args", "plain"]:
    phases = [p for p in PHASES if clear[variant, p, "wall"] and clear[variant, p, "cpu"]]
    verdict = f"clear gain in wall and CPU time ({', '.join(phases)})" if phases else "NO clear gain"
    print(f"RESULT {variant}: {verdict}")

# Where the time goes, without the noise of the rest of Bazel. Not part of the result.
for variant in VARIANTS:
    for run in range(3):
        profile = f"{work}/profile-{variant}-{run}"
        analyse(variant, f"profile-{run}", f"--starlark_cpu_profile={profile}")
        bazel(variant, "shutdown")
        top = subprocess.run(
            ["go", "tool", "pprof", "-top", "-cum", "-unit=ms", "-nodefraction=0", "-nodecount=100000", profile],
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
        )
        for line in top.stdout.splitlines():
            if "Total samples" in line or line.split()[-1:] and line.split()[-1] in (
                "convert_toolchain",
                "configure_features",
                "_tokenize",
                "_format_string",
            ):
                print(f"profile {variant} {run}: {line.strip()}", flush=True)
        if top.returncode:
            print(f"profile {variant} {run}: {top.stdout[-500:]}")
