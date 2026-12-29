"""Tests that the arguments of an npm package's link macros survive the encoding in the hub's links.bzl"""

load("@bazel_skylib//lib:unittest.bzl", "loadingtest")
load("//npm/private:npm_import.bzl", "npm_import_links_from_json", "npm_import_links_json")

_STORE = ":.aspect_rules_js/node_modules/"

def _links_attrs(**kwargs):
    return struct(**(dict(
        key = "a@1.0.0",
        package = "a",
        version = "1.0.0",
        root_package = "app",
        deps = {},
        deps_oss = {},
        deps_cpus = {},
        transitive_closure = {},
        lifecycle_build_target = False,
        lifecycle_hooks_env = [],
        lifecycle_hooks_execution_requirements = [],
        lifecycle_hooks_use_default_shell_env = False,
        bins = {},
        package_visibility = ["//visibility:public"],
        exclude_package_contents = [],
        exclude_package_contents_presets = ["basic"],
    ) | kwargs))

def _decode(**kwargs):
    return npm_import_links_from_json(npm_import_links_json(_links_attrs(**kwargs)))

# buildifier: disable=function-docstring
def links_json_test(name):
    env = loadingtest.make(name)

    plain = _decode()
    for key in ["deps", "lc_deps", "ref_deps", "bins", "lifecycle_hooks_env", "lifecycle_hooks_execution_requirements"]:
        loadingtest.equals(env, "plain_" + key, {}, plain[key])
    loadingtest.equals(env, "plain_root_package", "app", plain["root_package"])
    loadingtest.equals(env, "plain_has_lifecycle_build_target", False, plain["has_lifecycle_build_target"])

    # The order of dict entries must not change, and values can hold any character
    hooks = _decode(
        lifecycle_build_target = True,
        lifecycle_hooks_env = ["Z=a \"quoted\" \\ value", "A=x=y"],
        lifecycle_hooks_execution_requirements = ["no-sandbox"],
        bins = {"z": "./z.js", "a": "./a.js"},
    )
    loadingtest.equals(env, "env", [("Z", "a \"quoted\" \\ value"), ("A", "x=y")], hooks["lifecycle_hooks_env"].items())
    loadingtest.equals(env, "requirements", {"no-sandbox": "1"}, hooks["lifecycle_hooks_execution_requirements"])
    loadingtest.equals(env, "bins", [("z", "./z.js"), ("a", "./a.js")], hooks["bins"].items())
    loadingtest.equals(env, "hooks_deps", {_STORE + "a@1.0.0/pkg": "a"}, hooks["deps"])
    loadingtest.equals(env, "hooks_lc_deps", {_STORE + "a@1.0.0/pkg_pre_lc_lite": "a"}, hooks["lc_deps"])

    # A select() has no equality, so compare its text
    linux = str(Label("//platforms/pnpm:linux"))
    platforms = _decode(
        deps = {"b": "b@2.0.0", "b-alias": "b@2.0.0", "c": "c@3.0.0"},
        deps_oss = {"c@3.0.0": ["linux"]},
    )
    loadingtest.equals(
        env,
        "platform_deps",
        str({_STORE + "b@2.0.0": "b,b-alias"} | select({
            linux: {_STORE + "c@3.0.0": "c"},
            "//conditions:default": {},
        })),
        str(platforms["deps"]),
    )

    only_platforms = _decode(
        deps = {"c": "c@3.0.0"},
        deps_oss = {"c@3.0.0": ["linux"]},
    )
    loadingtest.equals(
        env,
        "only_platform_deps",
        str(select({
            linux: {_STORE + "c@3.0.0": "c"},
            "//conditions:default": {},
        })),
        str(only_platforms["deps"]),
    )
