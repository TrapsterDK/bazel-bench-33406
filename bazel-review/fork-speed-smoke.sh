# Runs fork-windows-speed.py on Linux with the released rc5 as both binaries. It tests the script, not the speed.
set -euo pipefail
P=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
out=$HOME/smoke
mkdir -p "$out"
curl -fsSL -o "$out/fork.exe" https://releases.bazel.build/10.0.0/rc5/bazel-10.0.0rc5-linux-x86_64
cp "$out/fork.exe" "$out/rc5.exe"
curl -fsSL -o "$out/bazel-remote" \
  https://github.com/buchgr/bazel-remote/releases/download/v2.6.4/bazel-remote-2.6.4-linux-amd64
echo "6a6b64666c2238ec6b49b7b29f5e41e4149de09417a0028897c9bffe40376876  $out/bazel-remote" | sha256sum -c
# Takes the flags of the remote worker that the Windows row uses.
cat > "$out/worker.sh" <<'EOF'
#!/usr/bin/env bash
for arg; do
  case $arg in
    --listen_port=*) port=${arg#*=} ;;
    --cas_path=*) cas=${arg#*=} ;;
  esac
done
exec "$(dirname "$0")/bazel-remote" --dir "$cas" --max_size 5 --grpc_address "localhost:$port" --http_address localhost:0
EOF
chmod +x "$out"/{fork.exe,rc5.exe,bazel-remote,worker.sh}
python3 "$P/fork-windows-speed.py" "$out" "$out/worker.sh" 1 2>&1 | sed 's/^RESULT/SMOKE/'
echo "done after $SECONDS s"
