#!/usr/bin/env bash
# Builds the app and packages it as dist/easy-grbl_<version>_<distro>_<arch>.deb,
# installing to /opt/easy_grbl with a symlink on PATH and a launcher entry.
# Used by `make dist-linux` and .github/workflows/release-linux.yml.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

app_name=easy_grbl
# Debian package names may not contain underscores.
deb_name=easy-grbl
arch=amd64
bundle="$PWD/build/linux/x64/release/bundle"
staging="$PWD/dist/deb-staging"
work="$PWD/dist/deb-work"

fail() {
  echo "error: $*" >&2
  exit 1
}

# Check the tools up front, so a missing package fails with the apt install
# line instead of deep inside flutter/cmake.
missing=()
for bin in clang clang++ ninja cmake pkg-config dpkg-shlibdeps dpkg-deb fakeroot; do
  command -v "$bin" >/dev/null || missing+=("$bin")
done
pkg-config --exists gtk+-3.0 2>/dev/null || missing+=(lib:gtk+-3.0)
if [ ${#missing[@]} -gt 0 ]; then
  fail "missing build tools/libraries: ${missing[*]}
Install with: sudo apt install clang ninja-build cmake pkg-config libgtk-3-dev dpkg-dev fakeroot"
fi
command -v flutter >/dev/null || fail "flutter is not on PATH"

version="$(sed -n 's/^version: *\([^+ ]*\).*/\1/p' pubspec.yaml)"
[ -n "$version" ] || fail "no version in pubspec.yaml"
# The package depends on the libraries of the system it is built on, so its
# file name says which one, e.g. ubuntu24.04.
distro="$(. /etc/os-release && echo "$ID${VERSION_ID:-}")"
deb="dist/${deb_name}_${version}_${distro}_${arch}.deb"

flutter build linux --release

rm -rf "$staging" "$work"
mkdir -p "$staging/DEBIAN" "$staging/opt/$app_name" \
  "$staging/usr/local/bin" "$staging/usr/share/applications" "$work/debian"
cp -r "$bundle/." easygrbl.svg "$staging/opt/$app_name/"
ln -s "/opt/$app_name/$app_name" "$staging/usr/local/bin/$app_name"
sed "s|@APP_NAME@|$app_name|g" packaging/linux/easy_grbl.desktop.in \
  > "$staging/usr/share/applications/$app_name.desktop"

# Compute the runtime dependencies from the built binaries, so they match the
# system this runs on. dpkg-shlibdeps only runs next to a debian/control file.
printf 'Source: %s\n\nPackage: %s\nArchitecture: %s\n' \
  "$deb_name" "$deb_name" "$arch" > "$work/debian/control"
depends="$(cd "$work" && dpkg-shlibdeps -O --ignore-missing-info \
  "$bundle/$app_name" "$bundle"/lib/*.so | sed -n 's/^shlibs:Depends=//p')"
[ -n "$depends" ] || fail "dpkg-shlibdeps found no runtime dependencies"
# Loaded by Flutter at run time, so dpkg-shlibdeps cannot see them.
depends="$depends, libegl1, libgles2"

sed -e "s|@VERSION@|$version|" -e "s|@DEPENDS@|$depends|" \
  packaging/linux/control.in > "$staging/DEBIAN/control"
fakeroot dpkg-deb --build --root-owner-group "$staging" "$deb"

echo
echo "Built $deb"
echo "Install with: sudo apt install ./$deb"
