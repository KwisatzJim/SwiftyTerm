#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
swift build -c release --product SwiftyTerm --force-resolved-versions
bin_dir=$(swift build -c release --show-bin-path)

mkdir -p dist
staging=$(mktemp -d dist/.SwiftyTerm.XXXXXX)
trap 'rm -rf "$staging"' EXIT
bundle="$staging/SwiftyTerm.app"
resources="$bundle/Contents/Resources"
mkdir -p "$bundle/Contents/MacOS" "$resources"
install -m 755 "$bin_dir/SwiftyTerm" "$bundle/Contents/MacOS/SwiftyTerm"
cp scripts/Info.plist "$bundle/Contents/Info.plist"
ditto "$bin_dir/SwiftyTerm_SwiftyTerm.bundle" "$resources/SwiftyTerm_SwiftyTerm.bundle"

iconset="$staging/SwiftyTerm.iconset"
mkdir "$iconset"
for size in 16 32 128 256 512; do
    double=$((size * 2))
    sips -z "$size" "$size" scripts/SwiftyTerm.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
    sips -z "$double" "$double" scripts/SwiftyTerm.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$resources/SwiftyTerm.icns"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"

destination=dist/SwiftyTerm.app
previous="$staging/previous.app"
# Keep the lock file so concurrent builds always lock the same file.
if ! /usr/bin/lockf -k dist/.SwiftyTerm.lock /bin/sh -eu -c '
    bundle=$1
    destination=$2
    previous=$3
    if [ -e "$destination" ] || [ -L "$destination" ]; then
        mv "$destination" "$previous"
    fi
    if ! mv "$bundle" "$destination"; then
        if [ -e "$previous" ] || [ -L "$previous" ]; then
            mv "$previous" "$destination"
        fi
        exit 1
    fi
' sh "$bundle" "$destination" "$previous"; then
    if [ -e "$previous" ] || [ -L "$previous" ]; then
        trap - EXIT
        printf 'The previous app is available at %s\n' "$previous" >&2
    fi
    exit 1
fi
printf 'Built %s/%s\n' "$PWD" "$destination"
