#!/bin/sh
# Bounded headless run for tests/consumer.
#
# The consumer project is a real Wayland client; without a compositor there is
# nothing to present, so this reports the skip and exits 0 instead of failing
# on a headless machine. With a session it runs a fixed number of frames and
# exits; it never waits for input.
set -eu

bin=${1:-}
if [ -z "$bin" ] || [ ! -x "$bin" ]; then
    echo "run-consumer: usage: run-consumer.sh <path-to-phantom-consumer>" >&2
    exit 2
fi

runtime_dir=${XDG_RUNTIME_DIR:-}
display=${WAYLAND_DISPLAY:-wayland-0}

if [ -z "$runtime_dir" ] || [ ! -S "$runtime_dir/$display" ]; then
    echo "run-consumer: no Wayland session — skipping the window run (headless-safe)"
    exit 0
fi

PHANTOM_MAX_FRAMES=${PHANTOM_MAX_FRAMES:-2}
export PHANTOM_MAX_FRAMES
exec "$bin"
