#!/bin/zsh
# Uploads the iPhone and iPad app to App Store Connect, for TestFlight.
#
#   ./script/testflight.sh            # bump the build number, archive, upload
#   ./script/testflight.sh --no-bump  # upload the current build number (e.g. after a failed upload)
#
# Needs, once:
#   - The app in App Store Connect with bundle ID app.instantcaptions.instant.
#   - An App Store Connect API key (see script/asc-key.zsh), or else the team's Apple ID signed in
#     under Xcode › Settings › Accounts. Signing is automatic: Xcode makes the distribution
#     certificate and App Store profile it needs.
# The build shows in App Store Connect › TestFlight after Apple processes it (minutes).
set -euo pipefail
cd "${0:A:h}/.."

bump=true
[[ ${1:-} == --no-bump ]] && bump=false
team=$(sed -nE 's/^ *DEVELOPMENT_TEAM: *"?([A-Z0-9]+)"?$/\1/p' project.yml | head -1)
work=build/testflight.noindex
source script/asc-key.zsh

step() { print -P "%B==> $1%b" }

if $bump; then
  version=$(./script/version.sh | cut -d' ' -f1)
  step "Bumping the build number"
  ./script/version.sh $version
fi
xcodegen generate --quiet >/dev/null
read version build <<< "$(./script/version.sh | tr -d '()')"

rm -rf $work
mkdir -p $work
step "Archiving Instant $version ($build) for iOS"
xcodebuild archive -project Instant.xcodeproj -scheme Instant -configuration Release \
  -destination 'generic/platform=iOS' -archivePath $work/Instant.xcarchive \
  -derivedDataPath $work/dd -allowProvisioningUpdates $asc_auth -quiet

cat > $work/ExportOptions.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>teamID</key><string>$team</string>
  <key>signingStyle</key><string>automatic</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
  <key>uploadSymbols</key><true/>
</dict>
</plist>
PLIST

step "Uploading to App Store Connect"
xcodebuild -exportArchive -archivePath $work/Instant.xcarchive -exportOptionsPlist $work/ExportOptions.plist \
  -exportPath $work/export -allowProvisioningUpdates $asc_auth

step "Uploaded $version ($build). It shows in App Store Connect › TestFlight once processed."
if $bump; then echo "Commit the build number: git commit -am 'Build $build'"; fi
