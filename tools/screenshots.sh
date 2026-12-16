#!/bin/sh
# Screenshots for the user guide (docs/site/images), from a debug build in the booted simulator.
# The debug build's launch options: -screenshots (no notification prompt) and -show <screen>, where <screen> is
# map/<km>, messages, stations, packets, settings, radio or station/<CALL>.
# First: build for the simulator, install it (xcrun simctl install booted <APRSpp.app>), set a position with traffic
# (xcrun simctl location booted set 32.7767,-96.7970) and let the app run a few minutes so stations come in.
# Then: tools/screenshots.sh <out-dir> map/40 stations settings radio station/N0CALL-9
set -e
out=$1; shift
mkdir -p "$out"
for s in "$@"; do
    xcrun simctl terminate booted radio.k5khk.aprspp 2>/dev/null || true
    xcrun simctl launch booted radio.k5khk.aprspp -screenshots -show "$s" >/dev/null
    sleep 8
    name=$(echo "$s" | tr '/' '-')
    xcrun simctl io booted screenshot "$out/iphone-$name.png" >/dev/null
    echo "$out/iphone-$name.png"
done
