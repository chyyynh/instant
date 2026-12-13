#!/bin/zsh
# Builds the Mac app for direct download: Developer ID signed, notarized and stapled, in a DMG.
#
#   ./script/release.sh             # build/release/Instant-<version>.dmg
#   ./script/release.sh --publish   # also publish it as GitHub release v<version>
#
# Needs, once per Mac:
#   - A "Developer ID Application" certificate: Xcode › Settings › Accounts › Manage Certificates › +
#   - Notary credentials in the keychain, saved under the profile name "instant":
#       xcrun notarytool store-credentials instant --apple-id <Apple ID> --team-id <team>
#     (it asks for an app-specific password from account.apple.com). NOTARY_PROFILE overrides the name.
set -euo pipefail
cd "${0:A:h}/.."

publish=false
[[ ${1:-} == --publish ]] && publish=true
profile=${NOTARY_PROFILE:-instant}
version=$(./script/version.sh | cut -d' ' -f1)
# The app's team; every target in project.yml uses the same one.
team=$(sed -nE 's/^ *DEVELOPMENT_TEAM: *"?([A-Z0-9]+)"?$/\1/p' project.yml | head -1)
out=build/release
# The archive and the copies of the app made on the way, where Spotlight doesn't list them as
# more Instants: only the DMG is outside.
work=$out/work.noindex
dmg=$out/Instant-$version.dmg

step() { print -P "%B==> $1%b" }
fail() { print -u2 "error: $1"; exit 1 }

# Check everything that can fail late before spending minutes on a build.
step "Checking Instant $version (team $team)"
identity=$(security find-identity -v -p codesigning | grep "Developer ID Application" | grep "($team)" | head -1 | awk '{print $2}' || true)
[[ -n $identity ]] || fail "no Developer ID Application certificate for team $team. Create one in Xcode › Settings › Accounts › Manage Certificates."
xcrun notarytool history --keychain-profile "$profile" >/dev/null 2>&1 \
  || fail "no notary credentials under profile '$profile'. Run: xcrun notarytool store-credentials $profile --apple-id <Apple ID> --team-id $team"
grep -q "^## \[$version\]" CHANGELOG.md || fail "CHANGELOG.md has no '## [$version]' section."
if $publish; then
  [[ -z $(git status --porcelain --untracked-files=no) ]] || fail "uncommitted changes; publish from a clean tree."
  git rev-parse -q --verify "refs/tags/v$version" >/dev/null || fail "tag v$version doesn't exist. Run: git tag v$version"
  [[ $(git rev-parse HEAD) == $(git rev-parse "v$version^{commit}") ]] || fail "HEAD isn't at tag v$version."
fi

rm -rf $out
mkdir -p $work

step "Archiving"
xcodegen generate --quiet >/dev/null
xcodebuild archive -project Instant.xcodeproj -scheme Instant -configuration Release \
  -destination 'generic/platform=macOS' -archivePath $work/Instant.xcarchive \
  -allowProvisioningUpdates -quiet

step "Exporting with Developer ID"
cat > $work/ExportOptions.plist <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key><string>developer-id</string>
	<key>teamID</key><string>$team</string>
	<key>signingStyle</key><string>automatic</string>
</dict>
</plist>
EOF
xcodebuild -exportArchive -archivePath $work/Instant.xcarchive -exportPath $work/export \
  -exportOptionsPlist $work/ExportOptions.plist -allowProvisioningUpdates -quiet
app=$work/export/Instant.app
codesign --verify --deep --strict "$app"
codesign -d --entitlements - "$app" 2>/dev/null | grep -q device.audio-input \
  || fail "the exported app is missing the microphone entitlement."

step "Making the disk image"
mkdir -p $work/dmg
cp -R "$app" $work/dmg/
ln -s /Applications $work/dmg/Applications
hdiutil create -quiet -volname "Instant $version" -srcfolder $work/dmg -fs HFS+ -format UDZO -ov "$dmg"
codesign --sign "$identity" --timestamp "$dmg"

step "Notarizing (usually a few minutes)"
xcrun notarytool submit "$dmg" --keychain-profile "$profile" --wait
xcrun stapler staple -q "$dmg"
spctl --assess --type open --context context:primary-signature "$dmg" || fail "Gatekeeper rejects the disk image."

step "Built $dmg"
shasum -a 256 "$dmg"

if $publish; then
  step "Publishing GitHub release v$version"
  # This version's CHANGELOG section, without its heading.
  awk -v v="$version" '/^## \[/ { if (found) exit; if (index($0, "[" v "]")) { found = 1; next } } found' CHANGELOG.md \
    | sed -e '/^\[.*\]: /d' > $out/notes.md
  # Also as Instant.dmg, so releases/latest/download/Instant.dmg (the website's button) always works.
  cp "$dmg" $out/Instant.dmg
  gh release create "v$version" "$dmg" $out/Instant.dmg --title "Instant $version" --notes-file $out/notes.md --verify-tag
fi
