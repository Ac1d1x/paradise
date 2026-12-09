#!/usr/bin/env bash
# Download Termux PRoot (and its shared-library deps) plus the pinned Alpine
# minirootfs for Android jniLibs.
#
# The Termux build links dynamically against libtalloc and libandroid-shmem.
#
# Layout written:
#   android/app/src/main/jniLibs/<abi>/libproot_exec.so
#   android/app/src/main/jniLibs/<abi>/libproot_loader.so
#   android/app/src/main/jniLibs/<abi>/libtalloc.so
#   android/app/src/main/jniLibs/<abi>/libandroid-shmem.so
#   android/app/src/main/jniLibs/<abi>/libalpine_rootfs.so
#
# The last one is not an ELF. It is the Alpine minirootfs tarball under a .so
# name because jniLibs is the one directory AGP always installs as real files
# in nativeLibraryDir; assets are compressed and would have to be copied out
# before the extractor could read them.
#
# Usage: ./tool/fetch_proot.sh

set -euo pipefail

# Git Bash defaults to not creating real symlinks, and the Termux debs carry
# them (share/doc/proot/copyright is one), which makes tar abort. nativestrict
# asks the MSYS runtime for a real symlink and fails loudly if the account
# cannot create one instead of silently writing a copy.
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) export MSYS="${MSYS:-winsymlinks:nativestrict}" ;;
esac

for need in python3 curl tar; do
  if ! command -v "$need" >/dev/null 2>&1; then
    echo "error: required tool missing: $need" >&2
    exit 1
  fi
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
CHECKSUMS_FILE="$SCRIPT_DIR/proot_checksums.txt"
JNI_LIBS="$REPO_ROOT/android/app/src/main/jniLibs"

TERMUX_POOL="${TERMUX_POOL:-https://packages.termux.dev/apt/termux-main/pool/main}"

# Rolling Termux versions. Override with env vars if the pool moves again.
PROOT_VERSION="${PROOT_VERSION:-5.1.107.104}"
TALLOC_VERSION="${TALLOC_VERSION:-2.5.0}"
SHMEM_VERSION="${SHMEM_VERSION:-0.7}"

# Alpine minirootfs. Version, URL and hash move together: bumping the version
# without the hash fails the download check rather than packaging an archive
# nobody verified. The release URL is the official one even though the guest
# apk repositories point at a domestic mirror.
ALPINE_VERSION="3.23.8"
ALPINE_CODENAME="v3.23"
ALPINE_BASE="${ALPINE_BASE:-https://dl-cdn.alpinelinux.org/alpine}"

# termux-arch:android-abi
ABIS=(
  "arm:armeabi-v7a"
  "aarch64:arm64-v8a"
  "x86_64:x86_64"
)

alpine_arch_for() {
  case "$1" in
    armeabi-v7a) echo armv7 ;;
    arm64-v8a) echo aarch64 ;;
    x86_64) echo x86_64 ;;
    *) echo "error: no Alpine build for ABI $1" >&2; return 1 ;;
  esac
}

alpine_sha_for() {
  case "$1" in
    armeabi-v7a) echo ef53a3a88f1a4d1ff7c3487b2d388ad55b192e3d59cb250e2e24731422a58c5c ;;
    arm64-v8a) echo 3f1bd6811370264cc363bb991ff15ac67621b239ea6e25ff2eb22af3d0641473 ;;
    x86_64) echo 56e2810205c17a5dff78cdd7b2c2af4ccdef16f18d765d5bb0f527438b136676 ;;
    *) echo "error: no Alpine checksum for ABI $1" >&2; return 1 ;;
  esac
}

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    shasum -a 256 "$1" | awk '{print $1}'
  fi
}

# macOS / BSD `ar` rejects Debian members named `data.tar.xz/` (trailing
# slash). Parse the SysV archive in Python instead.
extract_ar() {
  local deb="$1"
  local dest="$2"
  python3 - "$deb" "$dest" <<'PY'
import sys
from pathlib import Path

deb = Path(sys.argv[1])
dest = Path(sys.argv[2])
dest.mkdir(parents=True, exist_ok=True)
data = deb.read_bytes()
if data[:8] != b"!<arch>\n":
    raise SystemExit(f"not an ar archive: {deb}")
offset = 8
while offset + 60 <= len(data):
    header = data[offset : offset + 60]
    offset += 60
    raw_name = header[0:16].decode("ascii", "replace").strip()
    size = int(header[48:58].decode("ascii").strip())
    payload = data[offset : offset + size]
    offset += size + (size % 2)
    if raw_name.startswith("#1/"):
        name_len = int(raw_name[3:])
        raw_name = payload[:name_len].decode("ascii", "replace").rstrip("\x00")
        payload = payload[name_len:]
    name = raw_name.rstrip("/").split("/")[-1]
    if not name:
        continue
    (dest / name).write_bytes(payload)
PY
}

extract_deb() {
  local deb="$1"
  local dest="$2"
  mkdir -p "$dest"
  extract_ar "$deb" "$dest"
  (
    cd "$dest"
    local data=""
    if [[ -f data.tar.xz ]]; then
      data=data.tar.xz
    elif [[ -f data.tar.gz ]]; then
      data=data.tar.gz
    elif [[ -f data.tar.zst ]]; then
      if ! command -v zstd >/dev/null 2>&1; then
        echo "error: $deb contains data.tar.zst but zstd is not installed" >&2
        exit 1
      fi
      zstd -d data.tar.zst -o data.tar
      data=data.tar
    elif [[ -f data.tar ]]; then
      data=data.tar
    else
      echo "error: no data.tar* in $deb" >&2
      ls -la
      exit 1
    fi
    tar xf "$data"
  )
}

find_regular_file() {
  local root="$1"
  shift
  local name
  for name in "$@"; do
    local found
    found="$(find "$root" -type f -name "$name" ! -name '*32' | head -n 1 || true)"
    if [[ -n "$found" ]]; then
      echo "$found"
      return 0
    fi
  done
  return 1
}

copy_elf() {
  local src="$1"
  local dest="$2"
  mkdir -p "$(dirname "$dest")"
  # Follow a symlink to the real ELF so AGP packages a file, not a link.
  cp -f "$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$src")" "$dest"
  chmod 755 "$dest"
}

# Replaces the checksum file with the sha256 of whatever is on disk. Only ever
# run by hand, right after a deliberate version bump, and the result reviewed as
# a diff: a checksum file regenerated on every build is not a checksum file.
write_checksums() {
  {
    echo "# sha256  path-relative-to-repo-root"
    echo "# Verified by tool/fetch_proot.sh, which refuses to run without this file."
    echo "# Regenerate with: tool/fetch_proot.sh --write-checksums"
    echo "#"
    echo "# Termux proot ${PROOT_VERSION}, libtalloc ${TALLOC_VERSION}, libandroid-shmem ${SHMEM_VERSION}"
    echo "# Alpine minirootfs ${ALPINE_VERSION} (${ALPINE_CODENAME}), packaged as libalpine_rootfs.so"
    for pair in "${ABIS[@]}"; do
      android_abi="${pair##*:}"
      for so in libproot_exec.so libproot_loader.so libtalloc.so libandroid-shmem.so libalpine_rootfs.so; do
        path="android/app/src/main/jniLibs/$android_abi/$so"
        echo "$(sha256_of "$REPO_ROOT/$path")  $path"
      done
    done
  } > "$CHECKSUMS_FILE"
  echo "Wrote $CHECKSUMS_FILE"
}

verify_checksums() {
  if [[ ! -f "$CHECKSUMS_FILE" ]]; then
    echo "error: checksum file missing: $CHECKSUMS_FILE" >&2
    echo "  Refusing to accept unverified binaries. Commit tool/proot_checksums.txt." >&2
    exit 1
  fi
  echo "Verifying $CHECKSUMS_FILE"
  local hash path actual
  while read -r hash path; do
    # a Windows checkout turns the file into CRLF; the trailing CR would make
    # every path look missing
    path="${path%$'\r'}"
    [[ -z "${hash:-}" || "$hash" == \#* ]] && continue
    if [[ ! -f "$REPO_ROOT/$path" ]]; then
      echo "error: checksum path missing: $path" >&2
      exit 1
    fi
    actual="$(sha256_of "$REPO_ROOT/$path")"
    if [[ "$actual" != "$hash" ]]; then
      echo "error: checksum mismatch for $path" >&2
      echo "  expected: $hash" >&2
      echo "  actual:   $actual" >&2
      exit 1
    fi
  done < "$CHECKSUMS_FILE"
}

TMPDIR_FETCH="$(mktemp -d "${TMPDIR:-/tmp}/paradise-proot.XXXXXX")"
cleanup() { rm -rf "$TMPDIR_FETCH"; }
trap cleanup EXIT

echo "Fetching Termux proot ${PROOT_VERSION} (+ libtalloc ${TALLOC_VERSION}, libandroid-shmem ${SHMEM_VERSION})"
echo "Pool: $TERMUX_POOL"

# Fail clearly if someone overrides to a version the pool no longer serves. The
# pool rolls its versions, so this check runs before the download rather than
# after.
if ! curl -fsI --retry 5 --retry-delay 2 --retry-all-errors \
    "${TERMUX_POOL}/p/proot/proot_${PROOT_VERSION}_aarch64.deb" >/dev/null; then
  echo "error: proot_${PROOT_VERSION} is not on the Termux pool." >&2
  echo "  Tried: ${TERMUX_POOL}/p/proot/proot_${PROOT_VERSION}_aarch64.deb" >&2
  echo "  Look at $TERMUX_POOL/p/proot/ for the current version." >&2
  echo "  Set PROOT_VERSION to a version listed at ${TERMUX_POOL}/p/proot/" >&2
  exit 1
fi

for pair in "${ABIS[@]}"; do
  termux_arch="${pair%%:*}"
  android_abi="${pair##*:}"
  dest_dir="$JNI_LIBS/$android_abi"
  mkdir -p "$dest_dir"

  work="$TMPDIR_FETCH/$termux_arch"
  mkdir -p "$work"

  echo ""
  echo "== ${termux_arch} → ${android_abi} =="

  curl -fSL --retry 5 --retry-delay 2 --retry-all-errors -o "$work/proot.deb" \
    "${TERMUX_POOL}/p/proot/proot_${PROOT_VERSION}_${termux_arch}.deb"
  curl -fSL --retry 5 --retry-delay 2 --retry-all-errors -o "$work/talloc.deb" \
    "${TERMUX_POOL}/libt/libtalloc/libtalloc_${TALLOC_VERSION}_${termux_arch}.deb"
  curl -fSL --retry 5 --retry-delay 2 --retry-all-errors -o "$work/shmem.deb" \
    "${TERMUX_POOL}/liba/libandroid-shmem/libandroid-shmem_${SHMEM_VERSION}_${termux_arch}.deb"

  extract_deb "$work/proot.deb" "$work/proot"
  extract_deb "$work/talloc.deb" "$work/talloc"
  extract_deb "$work/shmem.deb" "$work/shmem"

  proot_bin="$(find_regular_file "$work/proot" proot)" \
    || { echo "error: proot binary missing from deb" >&2; find "$work/proot" -type f; exit 1; }
  loader_bin="$(find_regular_file "$work/proot" loader)" \
    || { echo "error: proot loader missing from deb" >&2; find "$work/proot" -type f; exit 1; }
  talloc_bin="$(find_regular_file "$work/talloc" 'libtalloc.so.2.*' 'libtalloc.so.2' 'libtalloc.so')" \
    || { echo "error: libtalloc missing from deb" >&2; find "$work/talloc" -type f; exit 1; }
  shmem_bin="$(find_regular_file "$work/shmem" 'libandroid-shmem.so')" \
    || { echo "error: libandroid-shmem missing from deb" >&2; find "$work/shmem" -type f; exit 1; }

  copy_elf "$proot_bin" "$dest_dir/libproot_exec.so"
  copy_elf "$loader_bin" "$dest_dir/libproot_loader.so"
  copy_elf "$talloc_bin" "$dest_dir/libtalloc.so"
  copy_elf "$shmem_bin" "$dest_dir/libandroid-shmem.so"

  for so in libproot_exec.so libproot_loader.so libtalloc.so libandroid-shmem.so; do
    path="$dest_dir/$so"
    if [[ ! -f "$path" || ! -s "$path" ]]; then
      echo "error: missing or empty $path after extract" >&2
      exit 1
    fi
    if command -v file >/dev/null 2>&1; then
      echo "  $(file "$path")"
    fi
    echo "  sha256 $(sha256_of "$path")  ${android_abi}/${so}"
  done
done

echo ""
echo "Fetching Alpine minirootfs ${ALPINE_VERSION} (${ALPINE_CODENAME})"
for pair in "${ABIS[@]}"; do
  android_abi="${pair##*:}"
  alpine_arch="$(alpine_arch_for "$android_abi")"
  expected="$(alpine_sha_for "$android_abi")"
  tarball="$TMPDIR_FETCH/alpine-${alpine_arch}.tar.gz"
  url="${ALPINE_BASE}/${ALPINE_CODENAME}/releases/${alpine_arch}/alpine-minirootfs-${ALPINE_VERSION}-${alpine_arch}.tar.gz"
  echo "  ${android_abi} <- ${url}"
  curl -fSL --retry 5 --retry-delay 2 --retry-all-errors -o "$tarball" "$url"
  if [[ ! -s "$tarball" ]]; then
    echo "error: downloaded Alpine archive is empty: $url" >&2
    exit 1
  fi
  actual="$(sha256_of "$tarball")"
  if [[ "$actual" != "$expected" ]]; then
    echo "error: Alpine checksum mismatch for ${android_abi}" >&2
    echo "  expected: $expected" >&2
    echo "  actual:   $actual" >&2
    echo "  The pinned version and hash no longer describe the same bytes." >&2
    exit 1
  fi
  cp -f "$tarball" "$JNI_LIBS/$android_abi/libalpine_rootfs.so"
  echo "  sha256 $actual  ${android_abi}/libalpine_rootfs.so"
done

echo ""
echo "Checking required binaries exist"
for pair in "${ABIS[@]}"; do
  android_abi="${pair##*:}"
  for so in libproot_exec.so libproot_loader.so libtalloc.so libandroid-shmem.so libalpine_rootfs.so; do
    path="$JNI_LIBS/$android_abi/$so"
    if [[ ! -f "$path" || ! -s "$path" ]]; then
      echo "error: required binary missing: $path" >&2
      exit 1
    fi
  done
done

echo ""
if [[ "${1:-}" == "--write-checksums" ]]; then
  write_checksums
  exit 0
fi
verify_checksums
echo "Checksums match $CHECKSUMS_FILE"

echo ""
echo "Done. Binaries are local-only (gitignored). NOTICE lives at:"
echo "  $JNI_LIBS/NOTICE"
