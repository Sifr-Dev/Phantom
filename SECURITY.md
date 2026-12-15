# Security Policy

## Reporting a vulnerability

Please report suspected vulnerabilities privately by email to
**Mohamedabdullahsalahi@gmail.com**. Do not open a public issue for a
suspected vulnerability.

Include, as far as you can:

- a description of the issue and the affected component,
- steps to reproduce or a proof of concept,
- the Phantom version (git tag or commit) and Zig version you used,
- the platform (Linux distribution, Wayland compositor, Vulkan ICD).

## Scope

Phantom is pre-1.0 software; API and ABI are not stable. Reports are most
useful for issues in the code in this repository: the Wayland wire client,
the Vulkan loader path, the SFNT/text engine, the layout and widget code,
the VT parser and terminal server, the PTY handling, and the audio sink.
Malformed-input handling (escape sequences, fonts, files, and protocol
messages from a compositor or a child process) is in scope.

## This repository does not

- collect telemetry or send reports anywhere,
- require network access at build or run time,
- install a runtime service: Phantom is compiled into the consuming
  application as a build-time dependency.

## Response

Acknowledgement and triage timelines are best-effort. Fixes land as
ordinary commits on `main` with regression tests where the fault is
reproducible in the test suite (`PHANTOM_SKIP_PERF_GATE=1 zig build test`).
