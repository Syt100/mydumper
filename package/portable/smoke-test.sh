#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 ]]; then
  echo "Usage: $0 <portable-tar.gz> [container-image ...]" >&2
  exit 1
fi

ARCHIVE="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
shift

if [[ ! -f "$ARCHIVE" ]]; then
  echo "Archive not found: $ARCHIVE" >&2
  exit 1
fi

detect_docker() {
  if docker info >/dev/null 2>&1; then
    DOCKER=(docker)
    return 0
  fi

  if sudo -n docker info >/dev/null 2>&1; then
    DOCKER=(sudo -n docker)
    return 0
  fi

  echo "Unable to access the Docker daemon." >&2
  exit 1
}

detect_docker

archive_name="$(basename "$ARCHIVE")"

detect_archive_arch() {
  case "$archive_name" in
    *-linux-x86_64-*)
      printf 'x86_64\n'
      ;;
    *-linux-aarch64-*|*-linux-arm64-*)
      printf 'aarch64\n'
      ;;
    *)
      return 1
      ;;
  esac
}

archive_arch="$(detect_archive_arch)"

docker_platform_args=()
case "$archive_arch" in
  x86_64)
    docker_platform_args=(--platform linux/amd64)
    default_images=(
      centos:7
      almalinux:8
      almalinux:9
      ubuntu:20.04
      ubuntu:22.04
      ubuntu:24.04
      debian:11
      debian:12
    )
    ;;
  aarch64)
    docker_platform_args=(--platform linux/arm64)
    default_images=(
      almalinux:8
      almalinux:9
      rockylinux:8
      rockylinux:9
      ubuntu:22.04
      ubuntu:24.04
      debian:12
    )
    ;;
esac

if [[ $# -eq 0 ]]; then
  images=("${default_images[@]}")
else
  images=("$@")
fi

package_dir="$(tar -tf "$ARCHIVE" | sed -n '1p' | cut -d/ -f1)"
if [[ -z "$package_dir" ]]; then
  echo "Unable to determine top-level package directory from $ARCHIVE" >&2
  exit 1
fi

for image in "${images[@]}"; do
  echo "==> Smoke testing on $image"
  "${DOCKER[@]}" run --rm "${docker_platform_args[@]}" \
    -v "$ARCHIVE:/tmp/package.tar.gz:ro" \
    "$image" \
    /bin/sh -lc "
      set -eu
      mkdir -p /tmp/portable-test
      tar -C /tmp/portable-test -xzf /tmp/package.tar.gz
      /tmp/portable-test/$package_dir/bin/mydumper --version >/dev/null
      /tmp/portable-test/$package_dir/bin/myloader --version >/dev/null
    "
done

echo "All smoke tests passed."
