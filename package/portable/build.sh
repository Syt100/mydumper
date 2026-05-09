#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PORTABLE_DIR="$ROOT_DIR/package/portable"
DIST_DIR="${DIST_DIR:-$ROOT_DIR/dist/portable}"

normalize_arch() {
  case "$1" in
    x86_64|amd64)
      printf 'x86_64\n'
      ;;
    aarch64|arm64)
      printf 'aarch64\n'
      ;;
    *)
      return 1
      ;;
  esac
}

arch_to_builder() {
  case "$1" in
    x86_64)
      printf 'el7\n'
      ;;
    aarch64)
      printf 'el8\n'
      ;;
    *)
      return 1
      ;;
  esac
}

arch_to_glibc() {
  case "$1" in
    x86_64)
      printf '2.17\n'
      ;;
    aarch64)
      printf '2.28\n'
      ;;
    *)
      return 1
      ;;
  esac
}

arch_to_platform() {
  case "$1" in
    x86_64)
      printf 'linux/amd64\n'
      ;;
    aarch64)
      printf 'linux/arm64\n'
      ;;
    *)
      return 1
      ;;
  esac
}

normalize_mysql_client_series() {
  case "$1" in
    ""|8.4|84|mysql8.4|mysql84)
      printf '8.4\n'
      ;;
    5.7|57|mysql5.7|mysql57|percona5.7|percona57|ps57)
      printf '5.7\n'
      ;;
    *)
      return 1
      ;;
  esac
}

mysql_client_series_supported() {
  case "$1:$2" in
    x86_64:8.4|x86_64:5.7|aarch64:8.4)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

mysql_client_series_to_image_label() {
  case "$1" in
    8.4)
      printf 'mysql84\n'
      ;;
    5.7)
      printf 'mysql57\n'
      ;;
    *)
      return 1
      ;;
  esac
}

TARGET_ARCH_RAW="${1:-$(uname -m)}"
if ! TARGET_ARCH="$(normalize_arch "$TARGET_ARCH_RAW")"; then
  echo "Portable packaging v1 supports x86_64 and aarch64 only (got: $TARGET_ARCH_RAW)." >&2
  exit 1
fi

MYSQL_CLIENT_SERIES_RAW="${2:-${MYSQL_CLIENT_SERIES:-8.4}}"
if ! MYSQL_CLIENT_SERIES="$(normalize_mysql_client_series "$MYSQL_CLIENT_SERIES_RAW")"; then
  echo "Portable packaging supports MySQL client series 8.4 and 5.7 only (got: $MYSQL_CLIENT_SERIES_RAW)." >&2
  exit 1
fi

if ! mysql_client_series_supported "$TARGET_ARCH" "$MYSQL_CLIENT_SERIES"; then
  echo "Portable packaging does not support arch=$TARGET_ARCH with MySQL client series $MYSQL_CLIENT_SERIES." >&2
  echo "Supported combinations: x86_64+8.4, x86_64+5.7, aarch64+8.4." >&2
  exit 1
fi

HOST_ARCH_RAW="$(uname -m)"
HOST_ARCH="$(normalize_arch "$HOST_ARCH_RAW" 2>/dev/null || printf '%s\n' "$HOST_ARCH_RAW")"
BUILDER="${BUILDER:-$(arch_to_builder "$TARGET_ARCH")}"
GLIBC_VERSION="${GLIBC_VERSION:-$(arch_to_glibc "$TARGET_ARCH")}"
TARGET_PLATFORM="${TARGET_PLATFORM:-$(arch_to_platform "$TARGET_ARCH")}"
HOST_PLATFORM="$(arch_to_platform "$HOST_ARCH" 2>/dev/null || true)"
MYSQL_CLIENT_IMAGE_LABEL="$(mysql_client_series_to_image_label "$MYSQL_CLIENT_SERIES")"
IMAGE_TAG="${IMAGE_TAG:-mydumper-portable-builder:${BUILDER}-${TARGET_ARCH}-${MYSQL_CLIENT_IMAGE_LABEL}}"

mkdir -p "$DIST_DIR"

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
  echo "Please run with Docker access (docker group, rootless Docker, or sudo)." >&2
  exit 1
}

detect_docker

echo "==> Building portable builder image: $IMAGE_TAG"
build_args=()
if [[ -n "$HOST_PLATFORM" && "$TARGET_PLATFORM" != "$HOST_PLATFORM" ]]; then
  if ! "${DOCKER[@]}" buildx version >/dev/null 2>&1; then
    echo "Docker Buildx is required for cross-architecture portable builds." >&2
    exit 1
  fi

  build_args=(buildx build --platform "$TARGET_PLATFORM" --load)
else
  build_args=(build)
fi

"${DOCKER[@]}" "${build_args[@]}" \
  --build-arg "MYSQL_CLIENT_SERIES=$MYSQL_CLIENT_SERIES" \
  -f "$PORTABLE_DIR/docker/Dockerfile.$BUILDER" \
  -t "$IMAGE_TAG" \
  "$PORTABLE_DIR/docker"

echo "==> Running in-container portable build for $TARGET_ARCH"
run_args=(run --rm)
if [[ -n "$TARGET_PLATFORM" ]]; then
  run_args+=(--platform "$TARGET_PLATFORM")
fi

"${DOCKER[@]}" "${run_args[@]}" \
  --user "$(id -u):$(id -g)" \
  -e HOME=/tmp \
  -e TARGET_ARCH="$TARGET_ARCH" \
  -e PORTABLE_GLIBC_VERSION="$GLIBC_VERSION" \
  -e PORTABLE_MYSQL_CLIENT_SERIES="$MYSQL_CLIENT_SERIES" \
  -e PORTABLE_OUT=/out \
  -v "$ROOT_DIR:/workspace" \
  -v "$DIST_DIR:/out" \
  -w /workspace \
  "$IMAGE_TAG" \
  bash ./package/portable/in-container-build.sh

echo
echo "Portable artifacts:"
find "$DIST_DIR" -maxdepth 1 -type f | sort
