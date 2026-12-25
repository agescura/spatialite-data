#!/bin/bash
#
# Builds GEOS, PROJ and SpatiaLite as static libraries, packages them in
# .build/native/SpatiaGIS.xcframework.zip and prints the checksum that
# Package.swift needs. The archive is attached to the GitHub release.
# SpatiaLite is built with the changes of the patches in Scripts.
#
#   Scripts/build-native.sh                     every slice
#   Scripts/build-native.sh ios ios-simulator   only these slices
#
# Slices: ios ios-simulator macos tvos tvos-simulator visionos
#         visionos-simulator watchos watchos-simulator
#
# Requires Xcode and CMake. SQLite, zlib and iconv come from the system.

set -euo pipefail

GEOS_VERSION=3.15.1
GEOS_URL=https://download.osgeo.org/geos/geos-$GEOS_VERSION.tar.bz2
GEOS_SHA256=8eb6dc2ea78b00c2f5109c6b0dba9e028c60bad42d7b1b0cc9952b12dc71f571

PROJ_VERSION=9.9.1
PROJ_URL=https://download.osgeo.org/proj/proj-$PROJ_VERSION.tar.gz
PROJ_SHA256=26b62002f5ab5c8b0ea77172b7dcff32e01a69b080e473f3a3b8bf2de5e23fc6

SPATIALITE_VERSION=5.1.0
SPATIALITE_URL=https://www.gaia-gis.it/gaia-sins/libspatialite-sources/libspatialite-$SPATIALITE_VERSION.tar.gz
SPATIALITE_SHA256=43be2dd349daffe016dd1400c5d11285828c22fea35ca5109f21f3ed50605080
SPATIALITE_PATCHES=(
  spatialite-routing-cursors.patch
  spatialite-measures.patch
  spatialite-transformations.patch
  spatialite-reference-systems.patch
)
SPATIALITE_PATCHED=(
  spatialite/virtualrouting.c
  gaiageo/gg_relations.c
  gaiageo/gg_relations_ext.c
  connection_cache/alloc_cache.c
  gaiageo/gg_transform.c
  headers/spatialite_private.h
  spatialite/spatialite.c
)

ROOT=$(cd "$(dirname "$0")/.." && pwd)
BUILD=${BUILD_DIR:-$ROOT/.build/native}
PARALLEL=3
JOBS=$(( ($(sysctl -n hw.ncpu) + PARALLEL - 1) / PARALLEL ))
ALL_SLICES=(ios ios-simulator macos tvos tvos-simulator visionos visionos-simulator watchos watchos-simulator)

export ZERO_AR_DATE=1

# slice -> SDK, CMake system name, minimum OS version, architectures
configure_slice() {
  case $1 in
    ios)                SDK=iphoneos;         SYSTEM=iOS;      MINIMUM=16.0; ARCHS="arm64" ;;
    ios-simulator)      SDK=iphonesimulator;  SYSTEM=iOS;      MINIMUM=16.0; ARCHS="arm64" ;;
    macos)              SDK=macosx;           SYSTEM=Darwin;   MINIMUM=13.0; ARCHS="arm64 x86_64" ;;
    tvos)               SDK=appletvos;        SYSTEM=tvOS;     MINIMUM=16.0; ARCHS="arm64" ;;
    tvos-simulator)     SDK=appletvsimulator; SYSTEM=tvOS;     MINIMUM=16.0; ARCHS="arm64" ;;
    visionos)           SDK=xros;             SYSTEM=visionOS; MINIMUM=1.0;  ARCHS="arm64" ;;
    visionos-simulator) SDK=xrsimulator;      SYSTEM=visionOS; MINIMUM=1.0;  ARCHS="arm64" ;;
    watchos)            SDK=watchos;          SYSTEM=watchOS;  MINIMUM=9.0;  ARCHS="arm64 arm64_32" ;;
    watchos-simulator)  SDK=watchsimulator;   SYSTEM=watchOS;  MINIMUM=9.0;  ARCHS="arm64" ;;
    *) echo "Unknown slice: $1. Use one of: ${ALL_SLICES[*]}" >&2; exit 1 ;;
  esac
}

target_triple() {
  case $SDK in
    iphoneos)         echo "$1-apple-ios$MINIMUM" ;;
    iphonesimulator)  echo "$1-apple-ios$MINIMUM-simulator" ;;
    macosx)           echo "$1-apple-macos$MINIMUM" ;;
    appletvos)        echo "$1-apple-tvos$MINIMUM" ;;
    appletvsimulator) echo "$1-apple-tvos$MINIMUM-simulator" ;;
    xros)             echo "$1-apple-xros$MINIMUM" ;;
    xrsimulator)      echo "$1-apple-xros$MINIMUM-simulator" ;;
    watchos)          echo "$1-apple-watchos$MINIMUM" ;;
    watchsimulator)   echo "$1-apple-watchos$MINIMUM-simulator" ;;
  esac
}

log() { echo "==> $*"; }

run() {
  local logfile=$1
  shift
  if ! "$@" >"$logfile" 2>&1; then
    echo "Failed: $*" >&2
    tail -n 40 "$logfile" >&2
    echo "Full log: $logfile" >&2
    exit 1
  fi
}

fetch() {
  local url=$1 checksum=$2
  local archive=$BUILD/downloads/${url##*/}
  mkdir -p "$BUILD/downloads" "$BUILD/src"
  [ -f "$archive" ] || { log "Downloading $url"; curl -fsSL -o "$archive" "$url"; }
  echo "$checksum  $archive" | shasum -a 256 -c - >/dev/null || {
    echo "Wrong checksum: $archive" >&2
    exit 1
  }
  local directory=${url##*/}
  directory=$BUILD/src/${directory%.tar.*}
  [ -d "$directory" ] || tar -xf "$archive" -C "$BUILD/src"
}

# Applies a patch of Scripts to an extracted source, unless it is already there.
apply_patch() {
  local directory=$BUILD/src/$1 file=$ROOT/Scripts/$2
  local options=(-p1 -F 0 -f -s -d "$directory" -i "$file")
  patch -R --dry-run "${options[@]}" >/dev/null 2>&1 && return
  log "Applying $2"
  # The dry run is first because patch leaves the source half changed if it fails.
  if ! patch --dry-run "${options[@]}" >&2; then
    echo "Cannot apply $file to $directory. Delete that directory to extract it again." >&2
    exit 1
  fi
  patch "${options[@]}"
}

cmake_library() {
  local name=$1 source=$2
  shift 2
  run "$WORK/$name-configure.log" cmake -S "$source" -B "$WORK/$name" -G "Unix Makefiles" \
    -DCMAKE_SYSTEM_NAME="$SYSTEM" \
    -DCMAKE_OSX_SYSROOT="$SDK_PATH" \
    -DCMAKE_OSX_ARCHITECTURES="$ARCH" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$MINIMUM" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_FLAGS="$PREFIX_MAP" \
    -DCMAKE_CXX_FLAGS="$PREFIX_MAP" \
    -DCMAKE_INSTALL_PREFIX="$PREFIX" \
    -DCMAKE_INSTALL_LIBDIR=lib \
    -DBUILD_SHARED_LIBS=OFF \
    -DBUILD_TESTING=OFF \
    "$@"
  run "$WORK/$name-build.log" cmake --build "$WORK/$name" -j "$JOBS"
  run "$WORK/$name-install.log" cmake --install "$WORK/$name"
}

build_geos() {
  cmake_library geos "$BUILD/src/geos-$GEOS_VERSION" \
    -DBUILD_GEOSOP=OFF \
    -DBUILD_DOCUMENTATION=OFF
}

build_proj() {
  cmake_library proj "$BUILD/src/proj-$PROJ_VERSION" \
    -DBUILD_APPS=OFF \
    -DENABLE_CURL=OFF \
    -DENABLE_TIFF=OFF \
    -DEMBED_PROJ_DATA_PATH=OFF \
    -DEMBED_RESOURCE_FILES=OFF \
    -DEXE_SQLITE3=/usr/bin/sqlite3 \
    -DSQLite3_INCLUDE_DIR="$SDK_PATH/usr/include" \
    -DSQLite3_LIBRARY="$SDK_PATH/usr/lib/libsqlite3.tbd"
}

build_spatialite() {
  local flags="-target $(target_triple "$ARCH") -isysroot $SDK_PATH"
  # The config.sub of SpatiaLite 5.1.0 predates aarch64-apple and arm64_32.
  local host=arm-apple-darwin
  [ "$ARCH" = x86_64 ] && host=x86_64-apple-darwin
  rm -rf "$WORK/spatialite" "$WORK/compatibility"
  mkdir -p "$WORK/compatibility"
  # The SQLite of the system cannot load extensions.
  cat >"$WORK/compatibility/sqlite.h" <<'HEADER'
#include <sqlite3.h>
#define sqlite3_enable_load_extension(handle, enabled) ((void)0)
HEADER
  # The archive ships a gaiaconfig.h that would win over the one of a separate
  # build directory, so every architecture is built inside its own copy.
  cp -R "$BUILD/src/libspatialite-$SPATIALITE_VERSION" "$WORK/spatialite"
  # Every SDK exports locale_charset, but only the macOS one has its header.
  echo 'const char *locale_charset(void);' >"$WORK/compatibility/localcharset.h"
  (
    cd "$WORK/spatialite"
    run "$WORK/spatialite-configure.log" ./configure \
      --host="$host" \
      --prefix="$PREFIX" \
      --disable-shared \
      --enable-static \
      --disable-dependency-tracking \
      --disable-examples \
      --disable-freexl \
      --disable-gcp \
      --disable-libxml2 \
      --disable-minizip \
      --disable-rttopo \
      --with-geosconfig="$PREFIX/bin/geos-config" \
      CC="$(xcrun --sdk "$SDK" --find clang)" \
      CXX="$(xcrun --sdk "$SDK" --find clang++)" \
      CFLAGS="$flags -O2 $PREFIX_MAP" \
      CXXFLAGS="$flags -O2 $PREFIX_MAP" \
      CPPFLAGS="$flags -I$PREFIX/include -I$WORK/compatibility" \
      LDFLAGS="$flags -L$PREFIX/lib -lgeos -lc++" \
      LIBS="-lgeos_c -lproj -lsqlite3 -lz -liconv" \
      SQLITE3_CFLAGS=" " \
      SQLITE3_LIBS="-lsqlite3" \
      ac_cv_func_lstat_dereferences_slashed_symlink=yes \
      ac_cv_func_lstat_empty_string_bug=no \
      ac_cv_func_malloc_0_nonnull=yes \
      ac_cv_func_memcmp_working=yes \
      ac_cv_func_realloc_0_nonnull=yes \
      ac_cv_func_stat_empty_string_bug=no
    sed -i '' "s|^#define SPATIALITE_TARGET_CPU .*|#define SPATIALITE_TARGET_CPU \"$(target_triple "$ARCH")\"|" \
      src/headers/spatialite/gaiaconfig.h
    run "$WORK/spatialite-build.log" make -C src -j "$JOBS" \
      CFLAGS="$flags -O2 $PREFIX_MAP -include $WORK/compatibility/sqlite.h"
  )
}

copy_headers() {
  local headers=$1
  rm -rf "$headers"
  mkdir -p "$headers/geos" "$headers/spatialite"
  cp "$PREFIX/include/geos_c.h" "$PREFIX/include/proj.h" "$headers"
  cp "$PREFIX/include/geos/export.h" "$headers/geos"
  cp "$WORK/spatialite/src/headers/spatialite.h" "$headers"
  cp "$WORK/spatialite/src/headers/spatialite/"*.h "$headers/spatialite"
  rm -f "$headers/spatialite/gaiaconfig-msvc.h"
  cat >"$headers/SpatiaGIS.h" <<'HEADER'
#ifndef SPATIAGIS_H
#define SPATIAGIS_H

#include <sqlite3.h>
#include "spatialite.h"
#include "geos_c.h"
#include "proj.h"

#endif
HEADER
  cat >"$headers/module.modulemap" <<'MODULEMAP'
module SpatiaGIS {
    header "SpatiaGIS.h"
    export *
}
MODULEMAP
}

use_architecture() {
  configure_slice "$1"
  ARCH=$2
  SDK_PATH=$(xcrun --sdk "$SDK" --show-sdk-path)
  WORK=$BUILD/$1/$ARCH
  PREFIX=$WORK/install
  PREFIX_MAP="-ffile-prefix-map=$BUILD=."
}

# A library that is older than a patched source does not have the change.
is_up_to_date() {
  local file
  for file in "${SPATIALITE_PATCHED[@]}"; do
    [ "$WORK/libSpatiaGISCore.a" -nt "$BUILD/src/libspatialite-$SPATIALITE_VERSION/src/$file" ] || return 1
  done
}

build_architecture() {
  use_architecture "$1" "$2"
  is_up_to_date && return
  mkdir -p "$WORK"
  if [ ! -f "$PREFIX/lib/libgeos_c.a" ]; then
    log "$1 $ARCH: GEOS $GEOS_VERSION"
    build_geos
  fi
  if [ ! -f "$PREFIX/lib/libproj.a" ]; then
    log "$1 $ARCH: PROJ $PROJ_VERSION"
    build_proj
  fi
  log "$1 $ARCH: SpatiaLite $SPATIALITE_VERSION"
  build_spatialite
  run "$WORK/libtool.log" xcrun libtool -static -no_warning_for_no_symbols \
    -o "$WORK/libSpatiaGISCore.a" \
    "$PREFIX/lib/libgeos_c.a" \
    "$PREFIX/lib/libgeos.a" \
    "$PREFIX/lib/libproj.a" \
    "$WORK/spatialite/src/.libs/libspatialite.a"
  log "$1 $ARCH: done"
}

package_slice() {
  local slice=$1 architecture libraries=()
  configure_slice "$slice"
  for architecture in $ARCHS; do
    use_architecture "$slice" "$architecture"
    libraries+=("$WORK/libSpatiaGISCore.a")
  done
  mkdir -p "$BUILD/$slice/package"
  xcrun lipo -create "${libraries[@]}" -output "$BUILD/$slice/package/libSpatiaGISCore.a"
  copy_headers "$BUILD/$slice/package/Headers"
  if LC_ALL=C grep -qF "$BUILD" "$BUILD/$slice/package/libSpatiaGISCore.a"; then
    echo "The library for $slice contains the path of the build directory" >&2
    exit 1
  fi
  run "$BUILD/$slice/headers.log" xcrun clang -fsyntax-only -x c \
    -target "$(target_triple "$ARCH")" -isysroot "$SDK_PATH" \
    -I"$BUILD/$slice/package/Headers" "$BUILD/$slice/package/Headers/SpatiaGIS.h"
}

if [ "${1:-}" = --architecture ]; then
  build_architecture "$2" "$3"
  exit
fi

slices=("$@")
[ ${#slices[@]} -gt 0 ] || slices=("${ALL_SLICES[@]}")
pending=()
for slice in "${slices[@]}"; do
  configure_slice "$slice"
  for architecture in $ARCHS; do pending+=("$slice $architecture"); done
done

fetch "$GEOS_URL" "$GEOS_SHA256"
fetch "$PROJ_URL" "$PROJ_SHA256"
fetch "$SPATIALITE_URL" "$SPATIALITE_SHA256"
for spatialite_patch in "${SPATIALITE_PATCHES[@]}"; do
  apply_patch "libspatialite-$SPATIALITE_VERSION" "$spatialite_patch"
done

export BUILD_DIR=$BUILD
printf '%s\n' "${pending[@]}" | xargs -P "$PARALLEL" -L 1 "$ROOT/Scripts/build-native.sh" --architecture

arguments=()
for slice in "${slices[@]}"; do
  package_slice "$slice"
  arguments+=(-library "$BUILD/$slice/package/libSpatiaGISCore.a" -headers "$BUILD/$slice/package/Headers")
done

log "Packaging ${slices[*]}"
rm -rf "$BUILD/SpatiaGIS.xcframework" "$BUILD/SpatiaGIS.xcframework.zip"
run "$BUILD/xcframework.log" xcodebuild -create-xcframework "${arguments[@]}" -output "$BUILD/SpatiaGIS.xcframework"
ditto -c -k --norsrc --keepParent "$BUILD/SpatiaGIS.xcframework" "$BUILD/SpatiaGIS.xcframework.zip"
log "Done: $BUILD/SpatiaGIS.xcframework.zip"
log "Checksum: $(shasum -a 256 "$BUILD/SpatiaGIS.xcframework.zip" | cut -d ' ' -f 1)"
