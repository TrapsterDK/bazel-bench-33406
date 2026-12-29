// Copyright 2026 The Bazel Authors. All rights reserved.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//    http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

package pathmapping_test

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"slices"
	"strings"
	"testing"

	"github.com/bazelbuild/rules_go/go/tools/bazel_testing"
)

func TestMain(m *testing.M) {
	bazel_testing.TestMain(m, bazel_testing.Args{
		Main: `
-- BUILD.bazel --
load("@io_bazel_rules_go//go:def.bzl", "go_binary", "go_library")
load(":stdlib_list.bzl", "stdlib_list")

stdlib_list(name = "stdlib_list")

go_library(
    name = "hello_lib",
    srcs = ["hello.go"],
    importpath = "example.com/hello",
)

go_binary(
    name = "hello",
    embed = [":hello_lib"],
)

-- stdlib_list.bzl --
load("@io_bazel_rules_go//go/private:providers.bzl", "GoStdLib")

def _stdlib_list_impl(ctx):
    stdlib = ctx.attr._stdlib[GoStdLib]
    return [DefaultInfo(files = depset([stdlib._list_json], transitive = [stdlib.cache_dir]))]

stdlib_list = rule(
    implementation = _stdlib_list_impl,
    attrs = {
        "_stdlib": attr.label(
            default = "@io_bazel_rules_go//:stdlib",
            providers = [GoStdLib],
        ),
    },
)

-- hello.go --
package hello

import "fmt"

func Hello() { fmt.Println("hello") }
`,
	})
}

// unstrippedConfigSegment matches a path segment right after "bazel-out/"
// that carries configuration information (e.g. "darwin_arm64-fastbuild",
// "k8-opt-exec-ST-<hash>"). Path-mapped arguments replace this segment with
// the fixed placeholder "cfg", so a match here means the arg was not path
// mapped.
var unstrippedConfigSegment = regexp.MustCompile(`bazel-out/[^/]*-(fastbuild|dbg|opt)[^/]*/`)

func TestSdkArgIsPathMapped(t *testing.T) {
	cases := []struct {
		mnemonic string
		target   string
		// generated is a flag with the path of a generated file, if any.
		generated string
	}{
		{"GoCompilePkg", "//:hello_lib", "-goroot"},
		{"GoInfo", "@io_bazel_rules_go//:go_info", ""},
		{"GoStdlib", "@io_bazel_rules_go//:stdlib", "-out"},
		{"GoStdlibList", "@io_bazel_rules_go//:stdlib", "-out"},
	}
	for _, c := range cases {
		t.Run(c.mnemonic, func(t *testing.T) {
			stripped := aqueryArgs(t, c.mnemonic, c.target, "--experimental_output_paths=strip")
			assertPathMapped(t, stripped, "-sdk")
			if c.generated != "" {
				assertPathMapped(t, stripped, c.generated)
				// Sanity check: without path mapping, the flag points to a
				// bazel-out path with a real config segment. This makes sure
				// the regex used by assertPathMapped would actually catch a
				// regression if the flag (or -sdk) stopped being path mapped.
				unstripped := aqueryArgs(t, c.mnemonic, c.target)
				assertMatchesConfigSegment(t, unstripped, c.generated)
			}
		})
	}
}

// TestStdlibCCEnvIsPathMapped checks that output directories in the flags of the
// C toolchain are passed to the standard library's actions in a way that doesn't
// depend on the configuration.
func TestStdlibCCEnvIsPathMapped(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("the standard library may be built without cgo")
	}
	for _, mnemonic := range []string{"GoStdlib", "GoStdlibList"} {
		t.Run(mnemonic, func(t *testing.T) {
			stdlib := "@io_bazel_rules_go//:stdlib"
			out, ok := flagValue(aqueryArgs(t, mnemonic, stdlib), "-out")
			if !ok {
				t.Fatal("flag -out not found")
			}
			outputDir := strings.Join(strings.SplitN(out, "/", 3)[:2], "/")
			args := aqueryArgs(t, mnemonic, stdlib,
				"--experimental_output_paths=strip",
				"--linkopt=-L"+outputDir+"/bin/libs",
				"--linkopt=-Lbazel-out/without_inputs/bin/libs")
			val, ok := flagValue(args, "-cc_env")
			if !ok {
				t.Fatalf("flag -cc_env not found in args %v", args)
			}
			if !strings.HasPrefix(val, "CGO_LDFLAGS=") {
				t.Fatalf("got -cc_env %q, want CGO_LDFLAGS", val)
			}
			for _, want := range []string{
				"-L__GO_BAZEL_OUTPUT_DIR_0__/bin/libs",
				"-Lbazel-out/without_inputs/bin/libs",
			} {
				if !strings.Contains(val, want) {
					t.Errorf("got -cc_env %q, want %s in it", val, want)
				}
			}
			assertPathMapped(t, args, "-output_dir_file")
		})
	}
}

// TestStdlibListNamesExistingFiles checks that the package list for
// gopackagesdriver has the real paths of the files in the cache directory, not
// the mapped ones that only exist while the action runs.
func TestStdlibListNamesExistingFiles(t *testing.T) {
	flag := "--experimental_output_paths=strip"
	if err := bazel_testing.RunBazel("build", flag, "//:stdlib_list"); err != nil {
		t.Fatal(err)
	}
	execRoot, err := bazel_testing.BazelOutput("info", flag, "execution_root")
	if err != nil {
		t.Fatal(err)
	}
	files, err := bazel_testing.BazelOutput("cquery", flag, "--output=files", "//:stdlib_list")
	if err != nil {
		t.Fatal(err)
	}
	root := strings.TrimSpace(string(execRoot))
	var list []byte
	for _, file := range strings.Fields(string(files)) {
		if strings.HasSuffix(file, "/stdlib.pkg.json") {
			if list, err = os.ReadFile(filepath.Join(root, file)); err != nil {
				t.Fatal(err)
			}
		}
	}
	if list == nil {
		t.Fatalf("no stdlib.pkg.json in %s", files)
	}
	if strings.Contains(string(list), "__GO_BAZEL_") {
		t.Error("the package list contains a placeholder of the builder")
	}
	named := regexp.MustCompile(`"__BAZEL_EXECROOT__/([^"]*)"`).FindAllStringSubmatch(string(list), -1)
	if len(named) == 0 && runtime.GOOS != "windows" {
		t.Error("the package list names no file generated by cgo")
	}
	for _, match := range named {
		path := strings.ReplaceAll(match[1], `\\`, "/")
		if _, err := os.Stat(filepath.Join(root, path)); err != nil {
			t.Error(err)
		}
	}
}

// aqueryArgs runs bazel aquery --output=jsonproto and returns the arguments
// of the (single) matching action in the target configuration. The target may also
// be in the exec configuration if an earlier command analyzed it there.
func aqueryArgs(t *testing.T, mnemonic, target string, extraFlags ...string) []string {
	t.Helper()
	cmd := []string{
		"aquery",
		"--include_commandline",
		"--include_param_files",
		"--output=jsonproto",
	}
	cmd = append(cmd, extraFlags...)
	cmd = append(cmd, fmt.Sprintf(`mnemonic("%s", %s)`, mnemonic, target))
	out, err := bazel_testing.BazelOutput(cmd...)
	if err != nil {
		t.Fatalf("bazel aquery failed: %v", err)
	}
	var parsed struct {
		Actions []struct {
			Arguments       []string `json:"arguments"`
			ConfigurationID int      `json:"configurationId"`
		} `json:"actions"`
		Configurations []struct {
			ID     int  `json:"id"`
			IsTool bool `json:"isTool"`
		} `json:"configuration"`
	}
	if err := json.Unmarshal(out, &parsed); err != nil {
		t.Fatalf("failed to decode aquery output: %v\n%s", err, out)
	}
	isTool := map[int]bool{}
	for _, c := range parsed.Configurations {
		isTool[c.ID] = c.IsTool
	}
	var matching [][]string
	for _, action := range parsed.Actions {
		if !isTool[action.ConfigurationID] {
			matching = append(matching, action.Arguments)
		}
	}
	if len(matching) != 1 {
		t.Fatalf("expected 1 %s action for %s, got %d", mnemonic, target, len(matching))
	}
	return matching[0]
}

// assertPathMapped verifies that the value following the given flag does not
// contain a bazel-out path with an unstripped configuration segment. Values
// that come through path mapping are rewritten to use the fixed "bazel-out/cfg/"
// prefix. Non-bazel-out values (source paths under external/, etc.) are left
// alone by both the mapping and this check.
func assertPathMapped(t *testing.T, args []string, flag string) {
	t.Helper()
	val, ok := flagValue(args, flag)
	if !ok {
		t.Fatalf("flag %q not found in args %v", flag, args)
	}
	if unstrippedConfigSegment.MatchString(val) {
		t.Fatalf("flag %q value %q contains an unstripped config segment; "+
			"the argument must be produced via args.add_all(..., map_each = _dirname) "+
			"so that path mapping applies", flag, val)
	}
}

// assertMatchesConfigSegment verifies the flag's value is a bazel-out path
// with a config segment. It's used to sanity-check that
// unstrippedConfigSegment matches real Bazel output, so that a broken regex
// doesn't turn assertPathMapped into a no-op.
func assertMatchesConfigSegment(t *testing.T, args []string, flag string) {
	t.Helper()
	val, ok := flagValue(args, flag)
	if !ok {
		t.Fatalf("flag %q not found in args %v", flag, args)
	}
	if !unstrippedConfigSegment.MatchString(val) {
		t.Fatalf("expected flag %q value %q to contain a config segment "+
			"(without --experimental_output_paths=strip); the regex may be "+
			"out of date", flag, val)
	}
}

// flagValue returns the argument that follows flag, or false if flag is not
// present.
func flagValue(args []string, flag string) (string, bool) {
	i := slices.Index(args, flag)
	if i < 0 || i+1 >= len(args) {
		return "", false
	}
	return args[i+1], true
}
