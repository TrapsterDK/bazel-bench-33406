"""Tests that the hub's links.bzl has the same link macro arguments as the `__links` repositories, which users can still load directly"""

load("@bazel_lib//lib:diff_test.bzl", "diff_test")
load("@bazel_skylib//rules:write_file.bzl", "write_file")
load("@npm//:links.bzl", "PACKAGES")
load("//npm/private:npm_import.bzl", "npm_import_links_defs_from_json")

# buildifier: disable=function-docstring
def hub_links_defs_tests(name):
    tests = []
    for (short_name, package) in {
        "circular": "npm__es5-ext__0.10.64",
        "platform": "npm__fsevents__2.3.3",
        "optional": "npm__rollup__4.55.2",
    }.items():
        test = "{}_{}".format(name, short_name)
        write_file(
            name = test + "_hub",
            out = test + "_hub.txt",
            content = [npm_import_links_defs_from_json(PACKAGES[package])],
            tags = ["manual"],
        )
        diff_test(
            name = test,
            file1 = test + "_hub.txt",
            file2 = "@{}__links//:defs.bzl".format(package),
        )
        tests.append(test)

    native.test_suite(
        name = name,
        tests = tests,
    )
