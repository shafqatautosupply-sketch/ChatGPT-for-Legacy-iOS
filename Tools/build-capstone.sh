#!/bin/sh
# Builds a static Capstone (ARM + AArch64 only) into Vendor/capstone, for linking into Agentic.
# On the phone:   sh Tools/build-capstone.sh
# Needs: curl, tar, make, clang and the iOS SDK from Theos. Overridable with environment variables:
#   THEOS (default /var/mobile/theos)   SDK (default: the newest iPhoneOS6*.sdk in $THEOS/sdks)
#   CAPSTONE_VERSION (default 4.0.2; 4.x builds with plain make, 5.x and later want cmake)
#   TARGET_ARCH (default armv7; set it empty to build for this machine, e.g. to test the script)
set -e
HERE=$(cd "$(dirname "$0")/.." && pwd)
OUT="$HERE/Vendor/capstone"
VERSION=${CAPSTONE_VERSION:-4.0.2}
THEOS=${THEOS:-/var/mobile/theos}
TARGET_ARCH=${TARGET_ARCH-armv7}
WORK=$(mktemp -d "${TMPDIR:-/tmp}/capstone.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

CFLAGS_EXTRA=""
if [ -n "$TARGET_ARCH" ]; then
	SDK=${SDK:-$(ls -d "$THEOS"/sdks/iPhoneOS6*.sdk 2>/dev/null | tail -n 1)}
	[ -n "$SDK" ] || { echo "No iPhoneOS6 SDK found in $THEOS/sdks (set SDK=...)"; exit 1; }
	CFLAGS_EXTRA="-arch $TARGET_ARCH -isysroot $SDK -miphoneos-version-min=6.0"
	echo "Building for $TARGET_ARCH with $SDK"
fi

echo "Downloading Capstone $VERSION"
curl -fsSL -o "$WORK/capstone.tar.gz" "https://github.com/capstone-engine/capstone/archive/refs/tags/$VERSION.tar.gz"
tar -xzf "$WORK/capstone.tar.gz" -C "$WORK"
SRC="$WORK/capstone-$VERSION"

echo "Compiling (ARM and AArch64 only)"
( cd "$SRC" && \
	CAPSTONE_ARCHS="arm aarch64" CAPSTONE_SHARED=no CAPSTONE_STATIC=yes CAPSTONE_BUILD_CORE_ONLY=no \
	CC="${CC:-clang}" CFLAGS="$CFLAGS_EXTRA -O2" LDFLAGS="$CFLAGS_EXTRA" \
	make libcapstone.a )

mkdir -p "$OUT/lib" "$OUT/include/capstone"
cp "$SRC/libcapstone.a" "$OUT/lib/libcapstone.a"
cp "$SRC"/include/capstone/*.h "$OUT/include/capstone/"
echo "Done: $OUT/lib/libcapstone.a ($(wc -c < "$OUT/lib/libcapstone.a") bytes). Run make package to use it."
