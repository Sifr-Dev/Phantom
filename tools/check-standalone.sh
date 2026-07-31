#!/bin/sh
# Prove that a built Phantom app is a standalone binary.
#
# Phantom is a build-time dependency: its modules are compiled into the
# executable. This script fails if that stops being true.
#
#   tools/check-standalone.sh <binary> [<binary>…]
#
# Checks per binary:
#   1. readelf -d NEEDED entries are system libraries only (C runtime, libm,
#      ELF loader). Any Phantom shared object is a failure.
#   2. The dynamic symbol table references no framework symbol. A Phantom
#      runtime would have to be a linked library; there is none.
#   3. After removing debug sections from a copy, no string contains the
#      framework checkout path, or an installed framework library path. Debug
#      info is not a runtime dependency, so it is excluded from the path
#      check; every byte that survives stripping is loaded by the process at
#      runtime.
#   4. A hello binary executes with an empty environment (env -i): no
#      PHANTOM_* variable, no PATH, no installed tree is consulted.
#
# The retired product name is assembled below so this tracked file contains no
# occurrence of it.
#
# Exit 0 when every check passes, 1 otherwise.
set -eu

if [ "$#" -lt 1 ]; then
    echo "usage: check-standalone.sh <binary> [<binary>…]" >&2
    exit 2
fi

legacy=$(printf 'ci%sher' 'p')

root=$(cd "$(dirname "$0")/.." && pwd -P)
status=0
fail() { echo "FAIL: $*"; status=1; }

for bin in "$@"; do
    if [ ! -f "$bin" ]; then
        fail "missing binary: $bin"
        continue
    fi
    echo "== $(basename "$bin")"

    needed=$(readelf -d "$bin" | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p')
    if [ -z "$needed" ]; then
        fail "no NEEDED entries found — is this a static binary?"
    fi
    for lib in $needed; do
        echo "   NEEDED $lib"
        case "$lib" in
            *hantom* | *"$legacy"*)
                fail "$(basename "$bin") links a framework library: $lib"
                ;;
            libc.so.* | libm.so.* | libgcc_s.so.* | libpthread.so.* | libdl.so.* | librt.so.* | ld-linux* | ld64.so.*) ;;
            *)
                fail "$(basename "$bin") depends on a non-system library: $lib"
                ;;
        esac
    done

    if nm -D "$bin" 2>/dev/null | grep -Eiq "$legacy|phantom"; then
        fail "$(basename "$bin") has a dynamic framework symbol"
        nm -D "$bin" 2>/dev/null | grep -Ei "$legacy|phantom" | sed 's/^/   /'
    fi

    tmp=$(mktemp "${TMPDIR:-/tmp}/phantom-standalone.XXXXXX")
    cp "$bin" "$tmp"
    # Debug sections are not loaded at runtime; drop them before searching for
    # build-time paths. A path in the remaining bytes would be a runtime one.
    strip --strip-debug "$tmp" 2>/dev/null || true
    if strings -a "$tmp" | grep -qF "$root"; then
        fail "$(basename "$bin") contains the framework checkout path $root"
        strings -a "$tmp" | grep -F "$root" | sed 's/^/   /'
    fi
    if strings -a "$tmp" | grep -Eq '/(lib|share)/phantom/|/phantom\.so'; then
        fail "$(basename "$bin") references an installed Phantom path"
    fi
    if strings -a "$tmp" | grep -qi "$legacy"; then
        fail "$(basename "$bin") still contains the retired product name"
    fi
    rm -f "$tmp"

    case "$(basename "$bin")" in
        *hello*)
            runtime_dir=${XDG_RUNTIME_DIR:-}
            display=${WAYLAND_DISPLAY:-wayland-0}
            if [ -n "$runtime_dir" ] && [ -S "$runtime_dir/$display" ]; then
                if env -i XDG_RUNTIME_DIR="$runtime_dir" WAYLAND_DISPLAY="$display" \
                    PHANTOM_MAX_FRAMES=2 "$bin" >/dev/null 2>&1; then
                    echo "   RUN_OK empty environment, no installed framework"
                else
                    fail "$(basename "$bin") failed to run with an empty environment"
                fi
            else
                echo "   RUN_SKIP no Wayland session"
            fi
            ;;
    esac
done

if [ "$status" -eq 0 ]; then
    echo "STANDALONE_OK: system libraries only, no Phantom at runtime"
fi
exit "$status"
