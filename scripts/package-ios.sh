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
python3 - "$app/SpotifyApp.json" <<'PY'
import json, re, sys
with open(sys.argv[1]) as stream:
    registration = json.load(stream)
assert set(registration) == {"clientId"}
assert registration["clientId"] == "" or re.fullmatch(r"[0-9a-fA-F]{32}", registration["clientId"])
PY
ditto "$app" "$out/Payload/RoadTripRadio.app"
(cd "$out" && /usr/bin/ditto -c -k --keepParent Payload RoadTripRadio.ipa)
unzip -tq "$out/RoadTripRadio.ipa"
