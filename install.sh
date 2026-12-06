#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")" && pwd -P)"
arch="$(uname -m)"
local_build="$root/.local-build"
vt_prefix="$root/third_party/libghostty-vt"
vt_stamp_file="$vt_prefix/.build-stamp"

do_update=0
force_vt=0
do_install=1

usage() {
  cat <<'EOF'
Usage: ./install.sh [options]

Build and install little-arms from this local git checkout as the
`little-arms-git` Arch package (replaces/blocks the repo `little-arms`
package from overwriting your fork on pacman upgrades).

Options:
  -u, --update      Fetch upstream and rebase current branch onto upstream/main first
  --rebuild-vt      Force rebuilding third_party/libghostty-vt
  --no-install      Build the .pkg.tar.zst package without installing it
  -h, --help        Show this help
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    -u|--update) do_update=1 ;;
    --rebuild-vt) force_vt=1 ;;
    --no-install) do_install=0 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

cd "$root"

if [ "$do_update" = 1 ]; then
  echo "==> Fetching upstream and rebasing onto upstream/main..."
  git fetch upstream
  git rebase upstream/main
fi

vt_stamp() {
  find scripts/build-libghostty-vt.sh scripts/patches -type f 2>/dev/null \
    | LC_ALL=C sort \
    | xargs sha256sum \
    | sha256sum \
    | awk '{print $1}'
}

ensure_zig() {
  local zig_ver
  zig_ver="$(sed -n 's/^_zig=//p' packaging/arch/PKGBUILD | head -n 1)"
  zig_ver="${zig_ver:-0.17.1}"
  local zig_dir="$local_build/zig-${arch}-linux-${zig_ver}"
  if [ -x "$zig_dir/zig" ]; then
    echo "$zig_dir"
    return
  fi
  mkdir -p "$local_build"
  local tarball="$local_build/zig-${arch}-linux-${zig_ver}.tar.xz"
  echo "==> Downloading Zig ${zig_ver} for libghostty-vt..." >&2
  curl -fL --proto '=https' -o "$tarball.part" \
    "https://ziglang.org/download/${zig_ver}/zig-${arch}-linux-${zig_ver}.tar.xz"
  mv "$tarball.part" "$tarball"
  tar -xJf "$tarball" -C "$local_build"
  rm -f "$tarball"
  echo "$zig_dir"
}

want_stamp="$(vt_stamp)"
have_stamp="$(cat "$vt_stamp_file" 2>/dev/null || true)"

if [ "$force_vt" = 1 ] || [ ! -f "$vt_prefix/lib/libghostty-vt.a" ] || [ "$want_stamp" != "$have_stamp" ]; then
  echo "==> Building third_party/libghostty-vt (stamp changed or missing)..."
  zig_dir="$(ensure_zig)"
  PATH="$zig_dir:$PATH" \
    ZIG_GLOBAL_CACHE_DIR="$local_build/zig-cache" \
    scripts/build-libghostty-vt.sh
  printf '%s\n' "$want_stamp" > "$vt_stamp_file"
else
  echo "==> third_party/libghostty-vt is up to date (reusing cached build)"
fi

echo "==> Building little-arms (incremental Cargo release build)..."
export RUSTUP_TOOLCHAIN="${RUSTUP_TOOLCHAIN:-stable}"
cargo build --release -p little-arms

basever="$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml app/Cargo.toml | head -n 1)"
rev_count="$(git rev-list --count HEAD)"
short_sha="$(git rev-parse --short HEAD)"
pkgver="${basever}.r${rev_count}.g${short_sha}"

pkg_dir="$local_build/pkg"
rm -rf "$pkg_dir"
mkdir -p "$pkg_dir"

cat > "$pkg_dir/PKGBUILD" <<EOF
pkgname=little-arms-git
pkgver=${pkgver}
pkgrel=1
pkgdesc='Native Linux desktop client for Rex (local fork)'
arch=('x86_64' 'aarch64')
url='https://github.com/Vinayak-Arora-324/little-arms'
license=('MIT')
options=('!debug' '!lto')
depends=('qt6-base>=6.9' 'qt6-declarative>=6.9' 'qt6-wayland' 'qt6-svg' 'fontconfig' 'libnotify'
         'libxkbcommon' 'wayland' 'hicolor-icon-theme')
optdepends=('rex: run a local Rex server'
            'openssh: connect to remote hosts over SSH')
provides=("little-arms=${basever}")
conflicts=('little-arms')

package() {
  cd "${root}"
  install -Dm755 target/release/little-arms "\$pkgdir/usr/bin/little-arms"
  install -Dm644 packaging/little-arms.desktop "\$pkgdir/usr/share/applications/little-arms.desktop"
  install -Dm644 packaging/icons/little-arms.svg "\$pkgdir/usr/share/icons/hicolor/scalable/apps/little-arms.svg"
  install -Dm644 LICENSE "\$pkgdir/usr/share/licenses/\$pkgname/LICENSE"
  cp -r third_party/libghostty-vt/share/licenses/libghostty-vt "\$pkgdir/usr/share/licenses/\$pkgname/"
  install -Dm644 LICENSES/lucide-ISC.txt "\$pkgdir/usr/share/licenses/\$pkgname/lucide-ISC.txt"
  install -Dm644 LICENSES/feather-MIT.txt "\$pkgdir/usr/share/licenses/\$pkgname/feather-MIT.txt"
}
EOF

echo "==> Packaging little-arms-git ${pkgver}-1..."
(cd "$pkg_dir" && makepkg -f --noconfirm)
pkgfile="$(ls -1 "$pkg_dir"/little-arms-git-*.pkg.tar.* | head -n 1)"
echo "==> Built: $pkgfile"

if [ "$do_install" = 1 ]; then
  echo "==> Installing $pkgfile..."
  if [ -t 0 ]; then
    sudo pacman -U "$pkgfile"
  else
    cmd=(pacman -U --noconfirm --ask 4 "$pkgfile")
    if command -v omarchy-shell >/dev/null 2>&1; then
      omarchy-shell -q omarchy.polkit expect "${cmd[*]}" "Install local fork little-arms-git ${pkgver}-1"
    fi
    pkexec "${cmd[@]}"
  fi
  echo "==> Installed little-arms-git ${pkgver}-1. Restart little-arms to use the new build."
fi
