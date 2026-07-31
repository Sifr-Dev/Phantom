#!/bin/sh
# Fail if the retired product name appears in tracked files or filenames.
#
# The product, package, modules, binaries and environment variables are all
# Phantom. The old name is not kept as an alias for compatibility, so a stray
# occurrence is a defect rather than a style question.
#
# The retired token is assembled from two pieces below so that this checker —
# which is itself a tracked file — contains no occurrence to find.
set -eu

cd "$(dirname "$0")/.."

legacy=$(printf 'ci%sher' 'p')
status=0
fail() { echo "check-name: FAIL — $*" >&2; status=1; }

# 1. No tracked file may mention the retired name.
hits=$(git grep -Ini -e "$legacy" -- . || true)
if [ -n "$hits" ]; then
    echo "$hits"
    fail "the retired product name is still present in tracked content"
fi

# 2. No tracked path may carry it either.
names=$(git ls-files | grep -i -e "$legacy" || true)
if [ -n "$names" ]; then
    echo "$names"
    fail "the retired product name is still present in a tracked path"
fi

# 3. The identity that replaced it must actually be the Phantom one.
grep -q '\.name = \.phantom,' build.zig.zon ||
    fail "build.zig.zon does not declare .name = .phantom"
for mod in phantom phantom-term phantom-audio; do
    grep -q "addModule(\"$mod\"" build.zig ||
        fail "build.zig does not expose the \"$mod\" module"
done
grep -q 'root_source_file = b.path("src/phantom.zig")' build.zig ||
    fail "the \"phantom\" module is not rooted at src/phantom.zig"

if [ "$status" -eq 0 ]; then
    echo "check-name: OK — Phantom identity, no retired product name in tracked files"
fi
exit "$status"
