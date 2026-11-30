# Release 0.3.0-rc.1 — verification record

_Recorded 2026-11-30 on the development host (Ryzen 7 7435HS, RTX 4060 Laptop
+ lavapipe, Wayland/umbriel, Zig 0.17.1, Linux)._

This file is the checklist and the evidence for the release candidate. A tag is
created only after CI is green for the tagged commit; `tools/release.sh`
refuses to package a dirty tree or a tag whose `build.zig.zon` version does not
match.

## Scope

Adds client-side key repeat, opt-in runtime metrics, startup tracing,
`Runtime.postEvent`, the same-scene GTK4/Qt6 benchmark harness, `docs/GAPS.md`
and the release tooling. It fixes two runtime defects (missing
`wl_seat`/`wl_data_device_manager` abort; nanosecond-under-`ms` trace label)
and copies samples in the metrics summary. It does not add accessibility,
bidi/shaping, fractional scaling, GPU recovery or any GTK/Qt parity claim;
those stay listed in `docs/GAPS.md` and `CHANGELOG.md`.

## Verification matrix (this host)

| gate | command | result |
|---|---|---|
| unit + integration tests | `PHANTOM_SKIP_PERF_GATE=1 zig build test` | **173/173 passed**, 41/41 steps, exit 0 |
| tests on lavapipe + validation layer | `VK_ICD_FILENAMES=…/lvp_icd.json VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation zig build test` | **173/173 passed**, exit 0; `GPU_FRAME_OK`, `GPU_TEXT_OK`, `TEXT_*_OK` executed (not skipped) |
| Debug build | `zig build` | exit 0 |
| ReleaseSafe build | `zig build -Doptimize=ReleaseSafe` | exit 0 |
| ReleaseFast build | `zig build -Doptimize=ReleaseFast` | exit 0 |
| naming gate | `zig build check-name` | exit 0 |
| standalone/link proof | `zig build check-standalone` | exit 0 |
| out-of-tree consumer | `zig build consumer` | exit 0; `NEEDED libc.so.6`, `ld-linux-x86-64.so.2` only; `STANDALONE_OK`; ran `WAYLAND_PROTOCOL_OK frames=2` |
| key-repeat unit suite | `zig test src/framework/key_repeat.zig` | 10/10 passed |
| benchmark harness | `tools/bench/run.sh --runs 3` | exit 0; table in `docs/BENCH.md`, raw JSON in `docs/bench/` |
| software-path determinism | 3× `PHANTOM_FORCE_SOFTWARE=1 PHANTOM_DUMP_FRAME` under one headless weston | identical SHA-256 all three runs |
| software snapshot golden | `zig build snapshot` | **FAIL — pre-existing, see below** |

Both test runs used a fresh cache directory for at least one invocation so the
counts come from executed binaries, not cache hits.

## Known failure: `zig build snapshot` on this host

`zig build snapshot` fails with a hash mismatch. It is not caused by this
branch:

- the compositor currently configures the hello window at **944×1026**
  (the dump header says so), while `tests/golden/hello.sha256` was recorded at
  a different window geometry;
- the tree at the pre-branch commit `73fc322` was built in a throwaway
  worktree and produced **exactly the same dump hash**
  (`3b919a33…024bb1`) at the same 944×1026 geometry as the candidate. Rendering
  is byte-identical to the baseline, so this is an environment/geometry
  coupling, not a visual regression;
- three consecutive runs of the same binary under the same compositor are
  byte-identical, so the software path is deterministic.

Follow-up (tracked in `docs/GAPS.md` §2.11): make the snapshot dump take a
fixed-size crop (`PHANTOM_DUMP_SIZE`) so the golden is compositor-independent,
then regenerate and inspect the golden deliberately.

## CI

The repository CI (`.github/workflows/ci.yml`) runs the unit suite on a
GPU-less runner and on lavapipe with the Khronos validation layer, then the
Debug/ReleaseSafe/ReleaseFast builds, the naming gate, the standalone proof and
the consumer project. The benchmark harness is not in CI yet (it needs weston
plus GTK4/Qt6); that is a declared gap, and its numbers are not used as CI
gates.

Tag `v0.3.0-rc.1` only after the CI run for the release commit is green. The
source archive is then produced with `tools/release.sh v0.3.0-rc.1`, and its
SHA-256 is attached to the release together with `CHANGELOG.md`.

## Published record

| item | value |
|---|---|
| tag | `v0.3.0-rc.1` (annotated, pushed) |
| commit | `9767df48079b7bcfa433e94ec9d655555c6d19ce` |
| pull request | #13, both CI jobs green before tagging |
| release | https://github.com/Sifr-Dev/Phantom/releases/tag/v0.3.0-rc.1 |
| archive | `phantom-0.3.0-rc.1.tar.gz` (177 tracked entries, **465,096 bytes**) |
| SHA-256 | `f2225ece77b1ff7af60f5eb559e98ce2cf89b12f873af74194adff89199a7647` |
| Zig package hash | `phantom-0.3.0-rc.1-MNCQvEgpFACvrtTY67oth-oZ3L2uhLDzFCW1KPyvgzK4` |

Proven Zig-fetchable: a scratch project ran
`zig fetch --save file://…/dist/phantom-0.3.0-rc.1.tar.gz`, then
`zig build run` compiled the packaged framework and presented three frames
(`WAYLAND_PROTOCOL_OK frames=3`). The published asset was downloaded again and
its SHA-256 matched the value above.
