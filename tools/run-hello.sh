#!/bin/sh
# Bounded smoke run for the hello example.
#
# The app is a real Wayland client: without a compositor there is nothing to
# present, so this script reports the skip and exits 0 instead of hanging a
# build or failing on a headless machine. With a session it runs a fixed number
# of frames (PHANTOM_MAX_FRAMES, default 3) and exits; it never waits for a key.
set -eu

bin=${1:-}
if [ -z "$bin" ] || [ ! -x "$bin" ]; then
    echo "run-hello: usage: run-hello.sh <path-to-phantom-hello>" >&2
    exit 2
fi

runtime_dir=${XDG_RUNTIME_DIR:-}
display=${WAYLAND_DISPLAY:-wayland-0}

if [ -z "$runtime_dir" ] || [ ! -S "$runtime_dir/$display" ]; then
    echo "run-hello: no Wayland session (\$XDG_RUNTIME_DIR/${display} is not a socket)"
    echo "run-hello: skipping the window run — headless-safe, exit 0"
    echo "run-hello: app callbacks and the renderer are covered by 'zig build test'"
    exit 0
fi

PHANTOM_MAX_FRAMES=${PHANTOM_MAX_FRAMES:-3}
export PHANTOM_MAX_FRAMES
exec "$bin"
