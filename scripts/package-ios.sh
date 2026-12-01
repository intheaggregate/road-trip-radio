#!/usr/bin/env bash
set -euo pipefail
out="$1"
mkdir -p "$out/Payload"
xcodebuild -project RoadTripRadio.xcodeproj -scheme RoadTripRadio -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath "$out/device" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
app="$out/device/Build/Products/Release-iphoneos/RoadTripRadio.app"
xcrun lipo "$app/RoadTripRadio" -verify_arch arm64
/usr/bin/plutil -lint "$app/Info.plist"
python3 - "$app/SpotifyApp.json" "$app/MusicPlaces.json" <<'PY'
import json, re, sys
with open(sys.argv[1]) as stream:
    registration = json.load(stream)
assert set(registration) == {"clientId"}
assert registration["clientId"] == "" or re.fullmatch(r"[0-9a-fA-F]{32}", registration["clientId"])
with open(sys.argv[2]) as stream:
    places = json.load(stream)["places"]
assert len(places) >= 4500
assert {row[2] for p in places for row in p["artists"]} == {"19", "740"}
assert {row[3] for p in places for row in p["songs"]} == {"483", "840", "921"}
PY
ditto "$app" "$out/Payload/RoadTripRadio.app"
(cd "$out" && /usr/bin/ditto -c -k --keepParent Payload RoadTripRadio.ipa)
unzip -tq "$out/RoadTripRadio.ipa"
