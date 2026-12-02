# phantom-consumer

A minimal, complete project that consumes Phantom the way a real app does: a
`build.zig.zon` dependency and one `@import("phantom")`. It exists to prove the
dependency model, not to demo widgets.

```sh
zig build            # resolves Phantom from build.zig.zon and builds
zig build run        # three frames, then exit
```

`build.zig.zon` uses the development form:

```zig
.phantom = .{ .path = "../.." },
```

A release replaces it with a pinned archive:

```zig
.phantom = .{ .url = "https://…/phantom-0.3.0-rc.2.tar.gz", .hash = 0x… },
```

Nothing else is configured. The framework, the text engine and the default
font are compiled into `zig-out/bin/phantom-consumer`, which runs with no
Phantom checkout present. From the framework repository, `zig build consumer`
builds this project, runs it headless, and checks the binary with
`tools/check-standalone.sh` (`ldd`/`readelf`: system libraries only).
