#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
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

sanitize_label() {
  printf '%s' "$1" | sed 's/[^[:alnum:]._-]/_/g'
}

TARGET_ARCH_RAW="${TARGET_ARCH:-$(uname -m)}"
TARGET_ARCH="$(normalize_arch "$TARGET_ARCH_RAW")"
HOST_ARCH_RAW="$(uname -m)"
HOST_ARCH="$(normalize_arch "$HOST_ARCH_RAW")"
OUT_DIR="${PORTABLE_OUT:-$ROOT_DIR/dist/portable}"
BUILD_ROOT="${BUILD_ROOT:-$ROOT_DIR/.portable-build/$TARGET_ARCH}"
BUILD_DIR="$BUILD_ROOT/build"
PACKAGE_WORK_DIR="$BUILD_ROOT/package"

if [[ "$TARGET_ARCH" != "$HOST_ARCH" ]]; then
  echo "Target architecture ($TARGET_ARCH) does not match container architecture ($HOST_ARCH)." >&2
  exit 1
fi

if [[ "$TARGET_ARCH" != "x86_64" && "$TARGET_ARCH" != "aarch64" ]]; then
  echo "Portable packaging v1 currently supports x86_64 and aarch64 only." >&2
  exit 1
fi

version="$(sed -n 's/^ver="\([^"]*\)"/\1/p' "$ROOT_DIR/VERSION")"
revision="$(sed -n 's/^rev="\([^"]*\)"/\1/p' "$ROOT_DIR/VERSION")"
glibc_version="${PORTABLE_GLIBC_VERSION:-$(getconf GNU_LIBC_VERSION | awk '{print $2}')}"
mysql_client_series="${PORTABLE_MYSQL_CLIENT_SERIES:-unknown}"
mysql_client_version="$(command -v mysql_config >/dev/null 2>&1 && mysql_config --version || printf '%s' "$mysql_client_series")"
mysql_client_version_label="$(sanitize_label "$mysql_client_version")"
package_version="${version}-${revision}"
package_name="mydumper-${package_version}-linux-${TARGET_ARCH}-glibc${glibc_version}-mysql${mysql_client_version_label}-portable"
package_root="$PACKAGE_WORK_DIR/$package_name"

cmake_bin="$(command -v cmake3 || command -v cmake)"

rm -rf "$BUILD_DIR" "$PACKAGE_WORK_DIR"
mkdir -p "$BUILD_DIR" "$package_root"/{bin,etc,lib,libexec,tools} "$OUT_DIR"

echo "==> Configuring build with $cmake_bin"
echo "==> Packaging target: arch=$TARGET_ARCH glibc=$glibc_version mysql-client=$mysql_client_version"
(
  cd "$BUILD_DIR"
  "$cmake_bin" "$ROOT_DIR" -DCMAKE_BUILD_TYPE=Release
)

echo "==> Building"
make -C "$BUILD_DIR" -j"$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 2)"

echo "==> Preparing portable tree"
install -m 0755 "$BUILD_DIR/mydumper" "$package_root/libexec/mydumper.real"
install -m 0755 "$BUILD_DIR/myloader" "$package_root/libexec/myloader.real"
install -m 0644 "$ROOT_DIR/mydumper.cnf" "$package_root/etc/mydumper.cnf"
install -m 0644 "$ROOT_DIR/LICENSE" "$package_root/LICENSE"
install -m 0644 "$ROOT_DIR/package/portable/README.md" "$package_root/README-portable.md"

maybe_copy_tool() {
  local tool="$1"
  local resolved

  if resolved="$(command -v "$tool" 2>/dev/null)"; then
    install -m 0755 "$resolved" "$package_root/tools/$tool"
    printf '%s\n' "$package_root/tools/$tool"
    return 0
  fi

  return 1
}

write_wrapper() {
  local program="$1"
  local real_name="$2"

  cat >"$package_root/bin/$program" <<EOF
#!/bin/sh
set -eu

SCRIPT_DIR=\$(CDPATH= cd -- "\$(dirname -- "\$0")" && pwd)
ROOT_DIR=\$(CDPATH= cd -- "\$SCRIPT_DIR/.." && pwd)
REAL_BIN="\$ROOT_DIR/libexec/$real_name"
DEFAULTS_FILE="\$ROOT_DIR/etc/mydumper.cnf"

export LD_LIBRARY_PATH="\$ROOT_DIR/lib\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}"
export PATH="\$ROOT_DIR/tools:\$PATH"

use_packaged_defaults=1
for arg in "\$@"; do
  case "\$arg" in
    --defaults-file|--defaults-file=*|--defaults-extra-file|--defaults-extra-file=*)
      use_packaged_defaults=0
      ;;
  esac
done

if [ "\$use_packaged_defaults" -eq 1 ] && [ -f "\$DEFAULTS_FILE" ]; then
  exec "\$REAL_BIN" --defaults-file "\$DEFAULTS_FILE" "\$@"
fi

exec "\$REAL_BIN" "\$@"
EOF

  chmod 0755 "$package_root/bin/$program"
}

write_wrapper mydumper mydumper.real
write_wrapper myloader myloader.real

extra_binaries=()
for helper in gzip zstd; do
  if helper_path="$(maybe_copy_tool "$helper")"; then
    extra_binaries+=("$helper_path")
  fi
done

echo "==> Collecting shared libraries"
"$ROOT_DIR/package/portable/collect-libs.sh" \
  "$package_root/lib" \
  "$package_root/libexec/mydumper.real" \
  "$package_root/libexec/myloader.real" \
  "${extra_binaries[@]}"

patch_rpath_if_elf() {
  local target="$1"
  local rpath="$2"

  if ! command -v patchelf >/dev/null 2>&1; then
    return 0
  fi

  if file "$target" | grep -q 'ELF '; then
    patchelf --set-rpath "$rpath" "$target"
  fi
}

echo "==> Patching runtime search paths"
patch_rpath_if_elf "$package_root/libexec/mydumper.real" '$ORIGIN/../lib'
patch_rpath_if_elf "$package_root/libexec/myloader.real" '$ORIGIN/../lib'

while IFS= read -r -d '' libfile; do
  if [[ ! -L "$libfile" ]]; then
    patch_rpath_if_elf "$libfile" '$ORIGIN'
  fi
done < <(find "$package_root/lib" -maxdepth 1 -type f -print0)

echo "==> Stripping binaries"
strip --strip-unneeded "$package_root/libexec/mydumper.real" || true
strip --strip-unneeded "$package_root/libexec/myloader.real" || true

echo "==> Local smoke check"
"$package_root/bin/mydumper" --version >/dev/null
"$package_root/bin/myloader" --version >/dev/null

artifact="$OUT_DIR/$package_name.tar.gz"

echo "==> Creating archive: $artifact"
tar -C "$PACKAGE_WORK_DIR" -czf "$artifact" "$package_name"
sha256sum "$artifact" >"$artifact.sha256"

echo "Built:"
echo "  $artifact"
echo "  $artifact.sha256"
