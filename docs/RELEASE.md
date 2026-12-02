# Release process

Phantom releases are source archives built from an annotated tag. There is no
binary release, no package registry publish and no installer. This document
describes the process and the gates that must pass before a tag is created.

## Version source

`build.zig.zon` is the version source. `tools/release.sh` reads the version from
it and refuses to package a tag whose version does not match. A release does not
change behaviour; it records a tree that already passed the gates.

## Before a tag

All of the following must pass on the release commit:

| gate | command |
|---|---|
| unit and integration tests | `PHANTOM_SKIP_PERF_GATE=1 zig build test` |
| tests on lavapipe with validation | `VK_ICD_FILENAMES=<lvp_icd.json> VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation PHANTOM_SKIP_PERF_GATE=1 zig build test` |
| Debug build | `zig build` |
| ReleaseSafe build | `zig build -Doptimize=ReleaseSafe` |
| ReleaseFast build | `zig build -Doptimize=ReleaseFast` |
| naming gate | `zig build check-name` |
| standalone and link proof | `zig build check-standalone` |
| out-of-tree consumer | `zig build consumer` |
| combined gate | `zig build verify` |

CI runs the same suites in `.github/workflows/ci.yml`: one job on a GPU-less
runner and one on lavapipe with `VK_LAYER_KHRONOS_validation`. GPU tests skip
honestly when no ICD is present.

The benchmark harness is not a release gate. It needs weston, GTK4 and Qt6, and
its numbers are host-dependent. It is run separately and recorded in
`docs/BENCH.md`.

The software snapshot gate is local and geometry-sensitive. It is not part of
the headless CI suite and is not a release blocker while the golden remains tied
to the compositor's window size.

## Build the archive

After CI is green for the release commit and the tag exists:

```sh
tools/release.sh v0.3.0-rc.2
```

The script checks four things before writing anything:

1. The tag exists.
2. The working tree is clean.
3. `build.zig.zon` exists and its version matches the tag without the leading
   `v`.
4. The archive can be produced with `git archive`.

It writes `dist/phantom-<version>.tar.gz` from the tagged tree, with
`build.zig.zon` at the archive root, prints the SHA-256 in uppercase and prints
the `zig fetch --save` command for consumers.

The archive contains tracked files only. A local `zig-out`, `.zig-cache` or
`dist` directory is never included.

## Verify the package

A release is not usable until a consumer can fetch it. Before publishing, create
a scratch project and run:

```sh
zig fetch --save file:///absolute/path/to/phantom-0.3.0-rc.2.tar.gz
zig build
```

Then run the resulting binary under a Wayland session and confirm the frame
loop and the standalone link proof. `zig fetch` recomputes the package hash from
the archive; the hash is the value consumers pin in their `build.zig.zon`.

The scratch build should produce a binary whose dynamic dependencies are
`libc.so.6`, `libm.so.6` and the ELF loader. The archive does not ship a Phantom
shared object.

## Publish

Publishing is a separate decision and is never automatic. When a release is
approved:

1. Attach `dist/phantom-<version>.tar.gz` to the GitHub release for the tag.
2. Attach the SHA-256.
3. Attach `CHANGELOG.md`.
4. Record the archive URL and hash in the release notes.

No 0.x release promises API or ABI stability. The version field, not the tag
name, is what Zig reads.

## Repository rules

- One default branch.
- Tags are annotated and point at commits whose CI is green.
- No release archive is built from a dirty tree.
- No package is published to a registry. Phantom is consumed as a Zig package
  from its source archive.
