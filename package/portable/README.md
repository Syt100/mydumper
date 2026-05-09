# Portable tar.gz packaging

This directory contains a portable packaging flow for MyDumper/MyLoader on
glibc-based Linux systems.

## Goals

- build in a fixed containerized environment
- ship MyDumper, MyLoader, and their non-glibc runtime dependencies together
- make the resulting archive runnable after extraction without installing extra
  packages on the target host

## Current scope

- architectures:
  - `x86_64` → CentOS 7 baseline, `glibc 2.17`, MySQL client `8.4` or `5.7`
  - `aarch64` / `arm64` → EL8 baseline, `glibc 2.28`, MySQL client `8.4`
- target runtime family: mainstream **glibc-based** Linux distributions

This is intentionally **not** a musl/Alpine package and does **not** attempt to
bundle glibc itself.

## Prerequisites

- Docker daemon access (`docker ...` or `sudo -n docker ...`)

## Build

From the repository root:

```bash
./package/portable/build.sh                       # default: host architecture + MySQL 8.4
./package/portable/build.sh x86_64               # MySQL 8.4
./package/portable/build.sh x86_64 5.7
./package/portable/build.sh aarch64              # MySQL 8.4
```

On an `x86_64` host, the `aarch64` build uses Docker Buildx and QEMU-style
cross-architecture container execution. Ensure your Docker installation can run
`linux/arm64` containers before requesting the ARM package.

The `x86_64 + 5.7` variant uses the historical Percona Server 5.7 client
development package so the resulting `--version` output tracks the legacy
official build line more closely.

To reduce build latency and transient download failures in mainland China, the
current EL7/EL8 builder images rewrite the distro/MySQL/Percona package
repositories to domestic mirrors where available.

Artifacts are written to:

```text
dist/portable/
```

## One-Click Release

To build the supported portable release matrix from a specific git tag or ref,
run:

```bash
./package/portable/release.sh v0.21.3-1
```

The release script will:

- export the requested source ref to a temporary tree
- inject the current `package/portable/` tooling into that exported tree
- build `x86_64 + MySQL 8.4`, `x86_64 + MySQL 5.7`, and `aarch64 + MySQL 8.4`
- run the portable smoke test matrix for each artifact
- delete older `dist/portable/` tarballs that do not carry the `mysql...`
  version marker in the filename
- write a manifest to `dist/portable/portable-release-manifest-<version>.md`

If the artifacts were already built and you only want to refresh cleanup and
manifest output:

```bash
./package/portable/release.sh v0.21.3-1 --skip-build --skip-smoke-test
```

## Smoke test

You can run a multi-distro smoke test on an already built archive:

```bash
./package/portable/smoke-test.sh dist/portable/mydumper-*-linux-x86_64-glibc2.17-mysql*-portable.tar.gz
./package/portable/smoke-test.sh dist/portable/mydumper-*-linux-aarch64-glibc2.28-mysql*-portable.tar.gz
```

The script infers the target architecture from the archive name and chooses a
matching default test matrix.

By default, `x86_64` archives are tested on:

- centos:7
- almalinux:8
- almalinux:9
- ubuntu:20.04
- ubuntu:22.04
- ubuntu:24.04
- debian:11
- debian:12

By default, `aarch64` archives are tested on:

- almalinux:8
- almalinux:9
- rockylinux:8
- rockylinux:9
- ubuntu:22.04
- ubuntu:24.04
- debian:12

Custom images can be passed after the archive path.

## Archive layout

```text
mydumper-<version>-linux-<arch>-glibc<glibc-version>-mysql<client-version>-portable/
  bin/
    mydumper
    myloader
  libexec/
    mydumper.real
    myloader.real
  lib/
    *.so*
  tools/
    gzip
    zstd            # optional, bundled when available in the build image
  etc/
    mydumper.cnf
  LICENSE
  README-portable.md
```

`bin/mydumper` and `bin/myloader` are wrappers that:

- prepend the packaged `lib/` directory to `LD_LIBRARY_PATH`
- prepend the packaged `tools/` directory to `PATH`
- use `etc/mydumper.cnf` by default unless the caller already passed
  `--defaults-file` or `--defaults-extra-file`

## Notes

- The package intentionally excludes glibc core components such as `libc.so.6`
  and the dynamic loader.
- Both the glibc baseline and the exact `mysql_config --version` value are
  encoded in the archive name so the compatibility floor and client ABI line
  are obvious at distribution time.
- Compression helpers are bundled when available in the build image because
  MyDumper/MyLoader can discover and execute them through `PATH`.
- If you need a different client library flavor later (MariaDB / Percona /
  static mysqlclient), extend the container image and build script rather than
  changing the runtime wrapper behavior.
