#!/usr/bin/env bash
USE_BAZEL_VERSION=last_green exec bash "$(dirname "${BASH_SOURCE[0]}")/scalac-path-mapping-port.sh"
