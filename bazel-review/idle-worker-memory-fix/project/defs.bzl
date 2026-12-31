load(":sizes.bzl", "LARGE_MB")

def _worker_requests_impl(ctx):
    outs = []
    for mnemonic in ctx.attr.mnemonics:
        for i in range(ctx.attr.count):
            name = "%s_%s_%d" % (ctx.label.name, mnemonic, i)
            out = ctx.actions.declare_file(name)
            params = ctx.actions.declare_file(name + ".params")
            ctx.actions.write(params, out.path)
            ctx.actions.run(
                outputs = [out],
                inputs = [params],
                executable = ctx.executable.worker,
                arguments = [
                    str(ctx.attr.memory_mb),
                    str(ctx.attr.startup_ms),
                    "@" + params.path,
                ],
                mnemonic = mnemonic,
                env = {"PATH": "/usr/bin:/bin"},
                execution_requirements = {
                    "supports-workers": "1",
                    "requires-worker-protocol": "json",
                },
            )
            outs.append(out)
    return [DefaultInfo(files = depset(outs))]

worker_requests = rule(
    implementation = _worker_requests_impl,
    attrs = {
        "count": attr.int(),
        "memory_mb": attr.int(),
        "mnemonics": attr.string_list(),
        "startup_ms": attr.int(),
        "worker": attr.label(
            default = "//:worker.py",
            allow_single_file = True,
            executable = True,
            cfg = "exec",
        ),
    },
)

def _large_resources(_os, _num_inputs):
    return {"cpu": 1, "memory": LARGE_MB}

def _large_action_impl(ctx):
    out = ctx.actions.declare_file(ctx.label.name + ".out")
    ctx.actions.run(
        outputs = [out],
        executable = ctx.executable.tool,
        arguments = [str(LARGE_MB), str(ctx.attr.passes), out.path],
        mnemonic = "Large",
        env = {"PATH": "/usr/bin:/bin"},
        resource_set = _large_resources,
    )
    return [DefaultInfo(files = depset([out]))]

large_action = rule(
    implementation = _large_action_impl,
    attrs = {
        "passes": attr.int(),
        "tool": attr.label(
            default = "//:large.py",
            allow_single_file = True,
            executable = True,
            cfg = "exec",
        ),
    },
)
