#!/usr/bin/env bash
# Applies the OpenTablet-OSU (Wacom tablet) overlay on top of a ppy/osu checkout.
#
# usage: ios-overlay/apply.sh /path/to/ppy-osu
#
# The overlay is pinned to ppy/osu commit fbbb469a0f91864804a1bd2b1f39a03b020a8add (tag 2026.1223.1-lazer).
# It replaces osu.iOS/AppDelegate.cs (so the app can host a custom IOSGameHost subclass), adds
# osu.iOS/OsuIOSGameHost.cs and osu.iOS/WacomTablet/*, and updates Info.plist, Entitlements.plist and osu.iOS.csproj.

set -euo pipefail

SRC="${1:?usage: apply.sh <path-to-ppy-osu-checkout>}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [ ! -d "$SRC/osu.iOS" ]; then
    echo "error: $SRC does not look like a ppy/osu checkout (missing osu.iOS/)" >&2
    exit 1
fi

cp -R "$HERE/osu.iOS/." "$SRC/osu.iOS/"

for f in AppDelegate.cs OsuIOSGameHost.cs Info.plist Entitlements.plist osu.iOS.csproj \
         WacomTablet/WacomConfig.cs WacomTablet/WacomMapper.cs WacomTablet/WacomReportParser.cs \
         WacomTablet/WacomTabletHandler.cs WacomTablet/WacomHid.cs; do
    if [ ! -f "$SRC/osu.iOS/$f" ]; then
        echo "error: overlay file missing after copy: $SRC/osu.iOS/$f" >&2
        exit 1
    fi
done

echo "Applied OpenTablet-OSU overlay to $SRC/osu.iOS"
