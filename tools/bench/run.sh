#!/bin/sh
# Thin wrapper around run.py so the harness is callable as tools/bench/run.sh.
#
#   tools/bench/run.sh                 # 3 runs of phantom, GTK4 and Qt6
#   tools/bench/run.sh --runs 5 --json bench-out/latest.json
#
# This script does not build Phantom by default. Build the framework first
# (serialised with the host's build lock):
#
#   /home/sifr/Workspaces/negative-build/bin/with-build-lock \
#       zig build -Doptimize=ReleaseFast
#
# The harness starts a private headless weston, runs the three programs, and
# prints a markdown table. It never opens a window on the user's desktop.
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
exec python3 "$here/run.py" "$@"
