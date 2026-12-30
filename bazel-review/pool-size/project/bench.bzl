def _no_resources(_os, _num_inputs):
    return {"cpu": 0, "memory": 0}

def _waiting_impl(ctx):
    outs = []
    for i in range(ctx.attr.count):
        out = ctx.actions.declare_file("%s_%d" % (ctx.label.name, i))
        params = ctx.actions.declare_file("%s_%d.params" % (ctx.label.name, i))
        ctx.actions.write(params, out.path)
        ctx.actions.run(
            outputs = [out],
            inputs = [params],
            executable = ctx.executable.worker,
            arguments = ["@" + params.path],
            mnemonic = "Waiting",
            env = {"PATH": "/usr/bin:/bin"},
            execution_requirements = {
                "supports-workers": "1",
                "requires-worker-protocol": "json",
            },
            resource_set = _no_resources,
        )
        outs.append(out)
    return [DefaultInfo(files = depset(outs))]

waiting = rule(
    implementation = _waiting_impl,
    attrs = {
        "count": attr.int(),
        "worker": attr.label(
            default = "//:worker.py",
            allow_single_file = True,
            executable = True,
            cfg = "exec",
        ),
    },
)
