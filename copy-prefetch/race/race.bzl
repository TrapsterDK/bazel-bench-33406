"""Symlinks to a file that is a symlink itself and is prefetched for a local action meanwhile."""

SETS = 8
LINKS = 6

def _race_impl(ctx):
    files, links, fetched = [], [], []
    for i in range(SETS):
        # Comes from the disk cache in the second build, without being downloaded.
        file = ctx.actions.declare_file("file%d" % i)
        ctx.actions.run_shell(
            outputs = [file],
            command = "head -c %d /dev/urandom > %s" % (ctx.attr.size, file.path),
            use_default_shell_env = True,
        )
        files.append(file)

        def local(name, input):
            out = ctx.actions.declare_file(name)
            ctx.actions.run_shell(
                inputs = [input],
                outputs = [out],
                command = "head -c 1 %s | wc -c > %s" % (input.path, out.path),
                use_default_shell_env = True,
                execution_requirements = {"local": "1", "no-cache": "1"},
            )
            return out

        fetched.append(local("fetched%d" % i, file))

        # Both the local action and the symlinks to the link are ready as soon as the link is.
        # Prefetching the link for the local action replaces it by a copy of the file.
        link = ctx.actions.declare_file("link%d" % i)
        ctx.actions.symlink(output = link, target_file = file)
        links.append(local("used%d" % i, link))
        for j in range(LINKS):
            second = ctx.actions.declare_file("link%d_%d" % (i, j))
            ctx.actions.symlink(output = second, target_file = link)
            links.append(second)
    return [
        OutputGroupInfo(
            files = depset(files),
            fetched = depset(fetched),
            links = depset(links),
        ),
    ]

race = rule(
    implementation = _race_impl,
    attrs = {"size": attr.int(default = 150000000)},
)
