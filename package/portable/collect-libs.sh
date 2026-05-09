#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 2 ]]; then
  echo "Usage: $0 <dest-lib-dir> <binary-or-library>..." >&2
  exit 1
fi

export LC_ALL=C

DEST_LIB_DIR="$1"
shift

mkdir -p "$DEST_LIB_DIR"

should_exclude() {
  local base
  base="$(basename "$1")"

  case "$base" in
    linux-vdso.so.*| \
    ld-linux*.so*| \
    libc.so.*| \
    libc-*.so| \
    libpthread.so.*| \
    libpthread-*.so| \
    libm.so.*| \
    libm-*.so| \
    libdl.so.*| \
    libdl-*.so| \
    librt.so.*| \
    librt-*.so| \
    libutil.so.*| \
    libresolv.so.*| \
    libresolv-*.so| \
    libnsl.so.*| \
    libanl.so.*| \
    libcrypt.so.*)
      return 0
      ;;
  esac

  return 1
}

copy_library() {
  local src="$1"
  local real

  cp -a -n "$src" "$DEST_LIB_DIR/"

  real="$(readlink -f "$src")"
  if [[ "$real" != "$src" ]]; then
    cp -a -n "$real" "$DEST_LIB_DIR/"
  fi
}

resolve_deps() {
  local input="$1"
  local line path

  while IFS= read -r line; do
    case "$line" in
      *"=>"*"not found"*)
        echo "Missing dependency for $input: $line" >&2
        return 1
        ;;
      *"=>"*"/"*)
        path="${line#*=> }"
        path="${path%% (*}"
        printf '%s\n' "$path"
        ;;
      /*" ("*)
        path="${line%% (*}"
        printf '%s\n' "$path"
        ;;
      *)
        ;;
    esac
  done < <(ldd "$input")
}

declare -A seen=()
queue=("$@")

for item in "$@"; do
  resolved="$(readlink -f "$item")"
  seen["$resolved"]=1
done

idx=0
while [[ $idx -lt ${#queue[@]} ]]; do
  current="${queue[$idx]}"
  idx=$((idx + 1))

  while IFS= read -r dep; do
    [[ -n "$dep" ]] || continue

    resolved="$(readlink -f "$dep")"

    if should_exclude "$resolved"; then
      continue
    fi

    copy_library "$dep"

    if [[ -z "${seen[$resolved]+x}" ]]; then
      seen["$resolved"]=1
      queue+=("$resolved")
    fi
  done < <(resolve_deps "$current")
done
