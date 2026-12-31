def _read_dir_impl(ctx):
    out = ctx.actions.declare_file(ctx.label.name + ".txt")
    args = ctx.actions.args()
    args.add(out)
    args.add_all(ctx.files.dir, expand_directories = False)
    ctx.actions.run(
        executable = ctx.executable._tool,
        arguments = [args],
        inputs = ctx.files.dir,
        outputs = [out],
        mnemonic = "ReadDir",
        execution_requirements = {"supports-path-mapping": ""},
    )
    return DefaultInfo(files = depset([out]))

read_dir = rule(
    implementation = _read_dir_impl,
    attrs = {
        "dir": attr.label(allow_files = True, mandatory = True),
        "_tool": attr.label(default = "//synthetic:tool", executable = True, cfg = "exec"),
    },
)
