# Copyright 2019 The Bazel Go Rules Authors. All rights reserved.
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#    http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

load(
    "//go/private:common.bzl",
    "COVERAGE_OPTIONS_DENYLIST",
    "GO_TOOLCHAIN_LABEL",
    "SUPPORTS_PATH_MAPPING_REQUIREMENT",
)
load(
    "//go/private:context.bzl",
    "new_go_info",
)
load(
    "//go/private:mode.bzl",
    "extldflags_from_cc_toolchain",
    "link_mode_arg",
)
load(
    "//go/private:providers.bzl",
    "GoStdLib",
)
load("//go/private/actions:utils.bzl", "quote_opts")

# Stands for an output directory, "bazel-out/<configuration>", in the
# environment variables passed to the builder. Keep in sync with
# outputDirPlaceholder in go/tools/builders/env.go.
_OUTPUT_DIR_PLACEHOLDER = "__GO_BAZEL_OUTPUT_DIR_{}__"

# Stands for the cache directory in the package list written by the builder.
# Keep in sync with stdlibCachePlaceholder in go/tools/builders/stdliblist.go.
_CACHE_PLACEHOLDER = "__GO_BAZEL_STDLIB_CACHE__"

# Characters that end the name of an output directory in a flag.
_OUTPUT_DIR_DELIMITERS = "/ \t\n,:;=\"'"

def emit_stdlib(go):
    """Returns a standard library for the target configuration.

    If the precompiled standard library is suitable, it will be returned.
    Otherwise, the standard library will be compiled for the target.

    Returns:
        A list of providers containing GoInfo and GoStdLib.
    """
    go_info = new_go_info(go, {}, coverage_instrumented = False)
    stdlib = _build_stdlib(go)
    return [go_info, stdlib]

def _build_stdlib_list_json(go):
    sdk = go.sdk

    out = go.declare_file(go, "stdlib.pkg.json")
    template = go.declare_file(go, "stdlib.pkg.json.tpl")
    cache_dir = go.declare_directory(go, "gocache")
    args = go.builder_args(go, "stdliblist")
    env = _build_env(go, args, cache_dir)
    args.add_all(sdk.srcs, before_each = "-src")
    args.add("-out", template)
    args.add_all("-cache", [cache_dir], expand_directories = False)
    if go.export_stdlib:
        args.add("-export", go.export_stdlib)

    inputs_direct = [sdk.go]
    inputs_transitive = [sdk.headers, sdk.srcs, sdk.libs, sdk.tools]
    if not go.mode.pure:
        inputs_transitive.append(go.cc_toolchain_files)

    go.actions.run(
        inputs = depset(inputs_direct, transitive = inputs_transitive),
        outputs = [template, cache_dir],
        mnemonic = "GoStdlibList",
        executable = go.toolchain._builder,
        arguments = [args],
        env = env,
        toolchain = GO_TOOLCHAIN_LABEL,
        execution_requirements = SUPPORTS_PATH_MAPPING_REQUIREMENT,
    )

    # The builder only sees the mapped path of the cache directory, but the
    # package list is read outside of actions and has to name the real one.
    go.actions.expand_template(
        template = template,
        output = out,
        substitutions = {_CACHE_PLACEHOLDER: "__BAZEL_EXECROOT__/" + cache_dir.path},
    )
    return out, cache_dir

def _output_dir_placeholder(go, args, placeholders, dir, output):
    """Returns the placeholder for dir and tells the builder what it stands for."""
    if dir not in placeholders:
        # Without a file there, the action has no input in the directory. The
        # builder doesn't need the mapped path then.
        placeholders[dir] = dir
        for file in [output] + go.cc_toolchain_files.to_list():
            if file.path.startswith(dir + "/"):
                index = len([p for d, p in placeholders.items() if d != p])
                placeholders[dir] = _OUTPUT_DIR_PLACEHOLDER.format(index)
                args.add_all("-output_dir_file", [file], expand_directories = False)
                break
    return placeholders[dir]

def _map_output_dirs(go, args, env, output):
    """Moves the variables that name output directories from env to args.

    Path mapping can't map the values of environment variables. The values get a
    placeholder for each output directory, which the builder replaces with the
    output directory of a file that is passed as an argument.
    """
    output_root = output.path.partition("/")[0] + "/"
    placeholders = {}
    for name, value in env.items():
        if output_root not in value:
            continue
        parts = value.split(output_root)
        mapped = parts[0]
        for part in parts[1:]:
            end = min([
                index
                for index in [part.find(c) for c in _OUTPUT_DIR_DELIMITERS.elems()]
                if index >= 0
            ] + [len(part)])
            mapped += _output_dir_placeholder(go, args, placeholders, output_root + part[:end], output) + part[end:]
        args.add("-cc_env", "{}={}".format(name, mapped))
        env.pop(name)

def _build_env(go, args, output):
    """Returns the environment of a builder action that writes output.

    Variables that name output directories are added to args instead.
    """
    env = dict(go.env_for_path_mapping)

    if go.mode.pure:
        env.update({"CGO_ENABLED": "0"})
        return env

    # NOTE(#2545): avoid unnecessary dynamic link
    # go std library doesn't use C++, so should not have -lstdc++
    # Also drop coverage flags as nothing in the stdlib is compiled with
    # coverage - we disable it for all CGo code anyway.
    # NOTE(#3590): avoid forcing static linking.
    ldflags = [
        option
        for option in extldflags_from_cc_toolchain(go)
        if option not in ("-lstdc++", "-lc++", "-static") and option not in COVERAGE_OPTIONS_DENYLIST
    ]
    env.update({
        "CGO_ENABLED": "1",
        "CC": go.cgo_tools.c_compiler_path,
        "CGO_CFLAGS": " ".join(go.cgo_tools.c_compile_options),
        "CGO_LDFLAGS": " ".join(ldflags),
    })

    _map_output_dirs(go, args, env, output)
    return env

def _dirname(file):
    return file.dirname

def _build_stdlib(go):
    pkg = go.declare_directory(go, path = "pkg")
    args = go.builder_args(go, "stdlib")
    env = _build_env(go, args, pkg)

    # Use a file rather than pkg.dirname as the latter is just a string and thus
    # not subject to path mapping.
    args.add_all("-out", [pkg], map_each = _dirname, expand_directories = False)
    if go.mode.race:
        args.add("-race")
    if go.mode.msan:
        args.add("-msan")
    args.add("-package", "std")
    if not go.mode.pure:
        args.add("-package", "runtime/cgo")

    # For bzltestutil's coverage support.
    args.add("-package", "cmd/internal/cov")
    args.add("-package", "cmd/internal/bio")

    link_mode_flag = link_mode_arg(go.mode)
    if link_mode_flag:
        args.add(link_mode_flag)

    args.add("-gcflags", quote_opts(go.mode.gc_goopts))

    sdk = go.sdk
    args.add_all(sdk.srcs, before_each = "-src")
    inputs_direct = [sdk.go, sdk.package_list, sdk.root_file]
    inputs_transitive = [sdk.headers, sdk.srcs, sdk.tools, go.cc_toolchain_files]

    if sdk.fips_package_list:
        args.add("-fips_package_list", sdk.fips_package_list)
        inputs_direct.append(sdk.fips_package_list)

    if go.mode.pgoprofile:
        args.add("-pgoprofile", go.mode.pgoprofile)
        inputs_direct.append(go.mode.pgoprofile)

    outputs = [pkg]
    go.actions.run(
        inputs = depset(direct = inputs_direct, transitive = inputs_transitive),
        outputs = outputs,
        mnemonic = "GoStdlib",
        executable = go.toolchain._builder,
        arguments = [args],
        env = env,
        toolchain = GO_TOOLCHAIN_LABEL,
        execution_requirements = SUPPORTS_PATH_MAPPING_REQUIREMENT,
    )
    list_json, cache_dir = _build_stdlib_list_json(go)
    return GoStdLib(
        _list_json = list_json,
        # runtime/cgo records CGO_LDFLAGS from this configuration in its
        # package metadata. Keep the matching C++ toolchain files available
        # when a later GoLink action replays those flags.
        cgo_link_inputs = go.cc_toolchain_files,
        libs = depset([pkg]),
        cache_dir = depset([cache_dir]),
        root_file = pkg,
    )
