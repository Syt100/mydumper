#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PORTABLE_DIR="$ROOT_DIR/package/portable"
DIST_DIR="${DIST_DIR:-$ROOT_DIR/dist/portable}"

usage() {
  cat <<'EOF'
Usage: ./package/portable/release.sh <git-ref-or-tag> [--skip-build] [--skip-smoke-test]

Examples:
  ./package/portable/release.sh v0.21.3-1
  ./package/portable/release.sh refs/tags/v0.21.3-1 --skip-build --skip-smoke-test
EOF
}

sanitize_label() {
  printf '%s' "$1" | sed 's#[^[:alnum:]._-]#-#g'
}

package_version_from_tree() {
  local tree_dir="$1"
  local version revision
  version="$(sed -n 's/^ver="\([^"]*\)"/\1/p' "$tree_dir/VERSION")"
  revision="$(sed -n 's/^rev="\([^"]*\)"/\1/p' "$tree_dir/VERSION")"
  if [[ -z "$version" || -z "$revision" ]]; then
    echo "Unable to parse VERSION from $tree_dir/VERSION" >&2
    exit 1
  fi
  printf '%s-%s\n' "$version" "$revision"
}

artifact_glob_for_combo() {
  local package_version="$1"
  local arch="$2"
  local mysql_series="$3"
  case "$arch:$mysql_series" in
    x86_64:8.4)
      printf 'mydumper-%s-linux-x86_64-glibc2.17-mysql8.4*-portable.tar.gz\n' "$package_version"
      ;;
    x86_64:5.7)
      printf 'mydumper-%s-linux-x86_64-glibc2.17-mysql5.7*-portable.tar.gz\n' "$package_version"
      ;;
    aarch64:8.4)
      printf 'mydumper-%s-linux-aarch64-glibc2.28-mysql8.4*-portable.tar.gz\n' "$package_version"
      ;;
    *)
      echo "Unsupported artifact lookup for arch=$arch mysql=$mysql_series" >&2
      exit 1
      ;;
  esac
}

find_artifact_for_combo() {
  local package_version="$1"
  local arch="$2"
  local mysql_series="$3"
  local artifact_glob artifact

  artifact_glob="$(artifact_glob_for_combo "$package_version" "$arch" "$mysql_series")"
  artifact="$(find "$DIST_DIR" -maxdepth 1 -type f -name "$artifact_glob" | sort | head -n 1)"
  if [[ -z "$artifact" ]]; then
    echo "Unable to find artifact for arch=$arch mysql=$mysql_series in $DIST_DIR" >&2
    exit 1
  fi

  printf '%s\n' "$artifact"
}

smoke_images_for_combo() {
  case "$1:$2" in
    x86_64:8.4|x86_64:5.7)
      printf '%s\n' centos:7 almalinux:8 almalinux:9 rockylinux:8 rockylinux:9
      ;;
    aarch64:8.4)
      printf '%s\n' almalinux:8 almalinux:9 rockylinux:8 rockylinux:9
      ;;
    *)
      echo "Unsupported smoke matrix for arch=$1 mysql=$2" >&2
      exit 1
      ;;
  esac
}

platform_summary_for_artifact() {
  case "$(basename "$1")" in
    *-linux-x86_64-glibc2.17-mysql*-portable.tar.gz)
      printf 'Linux x86_64, glibc >= 2.17; smoke tested on CentOS 7, AlmaLinux 8/9, RockyLinux 8/9\n'
      ;;
    *-linux-aarch64-glibc2.28-mysql*-portable.tar.gz|*-linux-arm64-glibc2.28-mysql*-portable.tar.gz)
      printf 'Linux aarch64, glibc >= 2.28; smoke tested on AlmaLinux 8/9, RockyLinux 8/9\n'
      ;;
    *)
      printf 'Unknown\n'
      ;;
  esac
}

remove_legacy_artifacts() {
  local removed=0
  while IFS= read -r legacy_file; do
    rm -f "$legacy_file"
    printf 'Removed legacy artifact: %s\n' "$legacy_file"
    removed=1
  done < <(
    find "$DIST_DIR" -maxdepth 1 -type f \
      \( -name 'mydumper-*-portable.tar.gz' -o -name 'mydumper-*-portable.tar.gz.sha256' \) \
      ! -name '*-mysql*-portable.tar.gz' \
      ! -name '*-mysql*-portable.tar.gz.sha256' \
      | sort
  )

  if [[ "$removed" -eq 0 ]]; then
    echo "No legacy non-mysql portable artifacts found."
  fi
}

generate_manifest() {
  local package_version="$1"
  local source_ref="$2"
  local source_commit="$3"
  local manifest_path="$DIST_DIR/portable-release-manifest-${package_version}.md"
  local artifact sha256 sha_file

  {
    printf '# Portable Release Manifest\n\n'
    printf -- '- release ref: `%s`\n' "$source_ref"
    printf -- '- source commit: `%s`\n' "$source_commit"
    printf -- '- generated at: `%s`\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
    printf '\n'
    printf '| File | SHA256 | Applicable Platforms |\n'
    printf '| --- | --- | --- |\n'
    while IFS= read -r artifact; do
      sha_file="${artifact}.sha256"
      if [[ -f "$sha_file" ]]; then
        sha256="$(awk '{print $1}' "$sha_file")"
      else
        sha256="$(sha256sum "$artifact" | awk '{print $1}')"
      fi
      printf '| `%s` | `%s` | %s |\n' \
        "$(basename "$artifact")" \
        "$sha256" \
        "$(platform_summary_for_artifact "$artifact")"
    done < <(find "$DIST_DIR" -maxdepth 1 -type f -name "mydumper-${package_version}-linux-*-mysql*-portable.tar.gz" | sort)
  } >"$manifest_path"

  printf 'Generated manifest: %s\n' "$manifest_path"
}

if [[ $# -lt 1 ]]; then
  usage >&2
  exit 1
fi

RELEASE_REF=""
SKIP_BUILD=0
SKIP_SMOKE_TEST=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-build)
      SKIP_BUILD=1
      shift
      ;;
    --skip-smoke-test)
      SKIP_SMOKE_TEST=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      if [[ -n "$RELEASE_REF" ]]; then
        echo "Unexpected extra argument: $1" >&2
        usage >&2
        exit 1
      fi
      RELEASE_REF="$1"
      shift
      ;;
  esac
done

if [[ -z "$RELEASE_REF" ]]; then
  usage >&2
  exit 1
fi

if ! git -C "$ROOT_DIR" rev-parse --verify "$RELEASE_REF^{commit}" >/dev/null 2>&1; then
  echo "Unknown git ref: $RELEASE_REF" >&2
  exit 1
fi

SOURCE_COMMIT="$(git -C "$ROOT_DIR" rev-parse "$RELEASE_REF^{commit}")"
RELEASE_LABEL="$(sanitize_label "${RELEASE_REF#refs/tags/}")"
EXPORT_DIR="/tmp/mydumper-portable-${RELEASE_LABEL}-src"

mkdir -p "$DIST_DIR"
rm -rf "$EXPORT_DIR"
mkdir -p "$EXPORT_DIR"

echo "==> Exporting source tree from $RELEASE_REF"
git -C "$ROOT_DIR" archive --format=tar "$RELEASE_REF" | tar -xf - -C "$EXPORT_DIR"
rm -rf "$EXPORT_DIR/package/portable"
mkdir -p "$EXPORT_DIR/package"
cp -a "$PORTABLE_DIR" "$EXPORT_DIR/package/"
chmod +x "$EXPORT_DIR/package/portable/"*.sh

PACKAGE_VERSION="$(package_version_from_tree "$EXPORT_DIR")"

declare -a BUILD_MATRIX=(
  "x86_64 8.4"
  "x86_64 5.7"
  "aarch64 8.4"
)

if [[ "$SKIP_BUILD" -eq 0 ]]; then
  for combo in "${BUILD_MATRIX[@]}"; do
    read -r arch mysql_series <<<"$combo"
    echo "==> Building portable artifact for arch=$arch mysql=$mysql_series"
    (
      cd "$EXPORT_DIR"
      BUILDKIT_PROGRESS="${BUILDKIT_PROGRESS:-plain}" \
      DIST_DIR="$DIST_DIR" \
      ./package/portable/build.sh "$arch" "$mysql_series"
    )
  done
else
  echo "==> Skipping build step"
fi

if [[ "$SKIP_SMOKE_TEST" -eq 0 ]]; then
  for combo in "${BUILD_MATRIX[@]}"; do
    read -r arch mysql_series <<<"$combo"
    artifact="$(find_artifact_for_combo "$PACKAGE_VERSION" "$arch" "$mysql_series")"
    mapfile -t smoke_images < <(smoke_images_for_combo "$arch" "$mysql_series")
    echo "==> Smoke testing $(basename "$artifact")"
    "$PORTABLE_DIR/smoke-test.sh" "$artifact" "${smoke_images[@]}"
  done
else
  echo "==> Skipping smoke tests"
fi

echo "==> Removing legacy non-mysql portable artifacts"
remove_legacy_artifacts

echo "==> Generating release manifest"
generate_manifest "$PACKAGE_VERSION" "$RELEASE_REF" "$SOURCE_COMMIT"

echo
echo "Current portable outputs:"
find "$DIST_DIR" -maxdepth 1 -type f | sort
