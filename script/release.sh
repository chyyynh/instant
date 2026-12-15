#!/bin/zsh
# Builds the Mac app for direct download: Developer ID signed, notarized and stapled, in a DMG,
# signed for Sparkle with an appcast that announces it to the copies already installed.
#
#   ./script/release.sh             # build/release/Instant-<version>.dmg and appcast.xml
#   ./script/release.sh --publish   # also publish GitHub release v<version>, and the appcast on
#                                   # the website (site/public/appcast.xml, deployed)
#
# Each release is a patch release unless you set the version yourself: when v<version> in
# project.yml is already out, --publish moves on to the next patch version (0.2.0 → 0.2.1), with
# a new build number, CHANGELOG's [Unreleased] section as its notes, a commit and a tag, pushed.
# For a minor or major release, run ./script/version.sh <version>, name the CHANGELOG section,
# commit and tag it (git tag v<version>) first.
#
# Needs, once per Mac:
#   - A "Developer ID Application" certificate: Xcode › Settings › Accounts › Manage Certificates › +
#   - An App Store Connect API key (see script/asc-key.zsh), which notarizes without an Apple ID
#     session to expire. Or else notary credentials in the keychain, under the profile "instant":
#       xcrun notarytool store-credentials instant --apple-id <Apple ID> --team-id <team>
#     (it asks for an app-specific password from account.apple.com). NOTARY_PROFILE overrides the name.
#   - The Sparkle signing key in the keychain, made once with generate_keys (its public half is
#     SUPublicEDKey in project.yml). Keep a copy: without it, installed copies can't be updated.
#       build/packages.noindex/artifacts/sparkle/Sparkle/bin/generate_keys -x <file>   # back up
set -euo pipefail
cd "${0:A:h}/.."

publish=false
[[ ${1:-} == --publish ]] && publish=true
profile=${NOTARY_PROFILE:-instant}
source script/asc-key.zsh
# How notarytool signs in: the API key, or the keychain profile.
notary=($asc_notary)
(( ${#notary} )) || notary=(--keychain-profile "$profile")
version=$(./script/version.sh | cut -d' ' -f1)
# The app's team; every target in project.yml uses the same one.
team=$(sed -nE 's/^ *DEVELOPMENT_TEAM: *"?([A-Z0-9]+)"?$/\1/p' project.yml | head -1)
out=build/release
# The archive and the copies of the app made on the way, where Spotlight doesn't list them as
# more Instants: only the DMG is outside.
work=$out/work.noindex
dmg=$out/Instant-$version.dmg
# Swift packages, Sparkle's tools among them, kept between releases.
packages=build/packages.noindex
sparkle=$packages/artifacts/sparkle/Sparkle/bin

step() { print -P "%B==> $1%b" }
fail() { print -u2 "error: $1"; exit 1 }

if $publish && gh release view "v$version" >/dev/null 2>&1; then
  next=${version%.*}.$(( ${version##*.} + 1 ))
  step "Instant $version is out: releasing $next"
  git diff --quiet && git diff --cached --quiet || fail "commit your changes first."
  # What's under [Unreleased], up to the next section, must say something.
  notes=$(awk '/^## \[Unreleased\]/ { found = 1; next } /^## \[/ { found = 0 } found' CHANGELOG.md)
  [[ -n ${notes//[[:space:]]/} ]] || fail "CHANGELOG.md has nothing under [Unreleased] to release."
  ./script/version.sh "$next" >/dev/null
  python3 - "$version" "$next" "$(date +%F)" <<'PY'
import sys
previous, version, day = sys.argv[1:]
changelog = open("CHANGELOG.md", encoding="utf-8").read()
changelog = changelog.replace("## [Unreleased]\n", f"## [Unreleased]\n\n## [{version}] - {day}\n", 1)
link = "https://github.com/chyyynh/instant/compare"
changelog = changelog.replace(f"[Unreleased]: {link}/v{previous}...HEAD\n",
    f"[Unreleased]: {link}/v{version}...HEAD\n[{version}]: {link}/v{previous}...v{version}\n", 1)
open("CHANGELOG.md", "w", encoding="utf-8").write(changelog)
PY
  git commit -q -m "Version $next" project.yml Instant.xcodeproj CHANGELOG.md
  git tag "v$next"
  git push -q origin HEAD "v$next"
  version=$next
  dmg=$out/Instant-$version.dmg
fi
if $publish; then
  [[ $(git rev-parse "v$version^{commit}" 2>/dev/null) == $(git rev-parse HEAD) ]] \
    || fail "tag v$version isn't on this commit: tag it (git tag -f v$version) and push it first."
  git diff --quiet && git diff --cached --quiet || fail "commit your changes first: the release is built from them."
fi

# Check everything that can fail late before spending minutes on a build.
step "Checking Instant $version (team $team)"
identity=$(security find-identity -v -p codesigning | grep "Developer ID Application" | grep "($team)" | head -1 | awk '{print $2}' || true)
[[ -n $identity ]] || fail "no Developer ID Application certificate for team $team. Create one in Xcode › Settings › Accounts › Manage Certificates."
xcrun notarytool history $notary >/dev/null 2>&1 \
  || fail "notarytool can't sign in. Set up an API key (script/asc-key.zsh), or run: xcrun notarytool store-credentials $profile --apple-id <Apple ID> --team-id $team"
grep -q "^## \[$version\]" CHANGELOG.md || fail "CHANGELOG.md has no '## [$version]' section."
[[ -x $sparkle/sign_update ]] || xcodebuild -resolvePackageDependencies -project Instant.xcodeproj -scheme Instant \
  -clonedSourcePackagesDirPath $packages -quiet
published_key=$(sed -nE 's/^ *SUPublicEDKey: *(.+)$/\1/p' project.yml)
[[ $($sparkle/generate_keys -p 2>/dev/null) == $published_key ]] \
  || fail "the keychain has no Sparkle key whose public half is SUPublicEDKey in project.yml. Make one with $sparkle/generate_keys (or import a backup with -f)."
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
  -clonedSourcePackagesDirPath $packages -allowProvisioningUpdates $asc_auth -quiet

step "Exporting with Developer ID"
cat > $work/ExportOptions.plist <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key><string>developer-id</string>
	<key>teamID</key><string>$team</string>
	<!-- With the Developer ID certificate in the keychain, by hand: automatic signing would ask
	     Apple, as the Apple ID signed in to Xcode, whose session expires. -->
	<key>signingStyle</key><string>manual</string>
	<key>signingCertificate</key><string>Developer ID Application</string>
</dict>
</plist>
EOF
xcodebuild -exportArchive -archivePath $work/Instant.xcarchive -exportPath $work/export \
  -exportOptionsPlist $work/ExportOptions.plist -quiet
app=$work/export/Instant.app
codesign --verify --deep --strict "$app"
# Every framework it links from @rpath must be found inside the app, or it won't launch.
# (Whole outputs, not piped to grep -q, which under pipefail would fail otool when it stops reading.)
load_commands=$(otool -l "$app/Contents/MacOS/Instant")
for lib in $(otool -L "$app/Contents/MacOS/Instant" | awk '/@rpath\// { print $1 }'); do
  [[ -e $app/Contents/Frameworks/${lib#@rpath/} && $load_commands == *'@executable_path/../Frameworks'* ]] \
    || fail "the app links $lib but wouldn't find it at launch."
done
codesign -d --entitlements - "$app" 2>/dev/null | grep -q device.audio-input \
  || fail "the exported app is missing the microphone entitlement."

step "Making the disk image"
mkdir -p $work/dmg
cp -R "$app" $work/dmg/
ln -s /Applications $work/dmg/Applications
hdiutil create -quiet -volname "Instant $version" -srcfolder $work/dmg -fs HFS+ -format UDZO -ov "$dmg"
codesign --sign "$identity" --timestamp "$dmg"

step "Notarizing (usually a few minutes)"
xcrun notarytool submit "$dmg" $notary --wait
xcrun stapler staple -q "$dmg"
spctl --assess --type open --context context:primary-signature "$dmg" || fail "Gatekeeper rejects the disk image."

step "Built $dmg"
shasum -a 256 "$dmg"

# This version's CHANGELOG section, without its heading: the release notes, on GitHub and in the
# update window.
awk -v v="$version" '/^## \[/ { if (found) exit; if (index($0, "[" v "]")) { found = 1; next } } found' CHANGELOG.md \
  | sed -e '/^\[.*\]: /d' > $out/notes.md

step "Signing the update and writing the appcast"
# sparkle:edSignature="…" length="…", for the enclosure.
signature=$($sparkle/sign_update "$dmg")
build=$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$app/Contents/Info.plist")
minimum=$(/usr/libexec/PlistBuddy -c 'Print LSMinimumSystemVersion' "$app/Contents/Info.plist")
url="https://github.com/chyyynh/instant/releases/download/v$version/Instant-$version.dmg"
python3 - "$version" "$build" "$minimum" "$url" "$signature" $out/notes.md > $out/appcast.xml <<'PY'
import html, re, sys
from email.utils import formatdate
version, build, minimum, url, signature, notes = sys.argv[1:]
# The notes' Markdown as the little HTML the update window shows: headings, bullets, code.
def inline(text):
    return re.sub(r"`([^`]+)`", r"<code>\1</code>", html.escape(text, quote=False))
out, items = [], []
def flush():
    if items:
        out.append("<ul>" + "".join(f"<li>{inline(i)}</li>" for i in items) + "</ul>")
        items.clear()
for line in open(notes, encoding="utf-8").read().splitlines():
    if line.startswith("### "):
        flush(); out.append(f"<h3>{inline(line[4:])}</h3>")
    elif line.startswith("- "):
        items.append(line[2:])
    elif line.startswith("  ") and items:
        items[-1] += " " + line.strip()
    elif line.strip():
        flush(); out.append(f"<p>{inline(line.strip())}</p>")
flush()
print(f'''<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Instant</title>
    <link>https://instantcaptions.app/appcast.xml</link>
    <item>
      <title>Instant {version}</title>
      <pubDate>{formatdate(usegmt=True)}</pubDate>
      <sparkle:version>{build}</sparkle:version>
      <sparkle:shortVersionString>{version}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>{minimum}</sparkle:minimumSystemVersion>
      <description><![CDATA[{"".join(out)}]]></description>
      <enclosure url="{url}" type="application/octet-stream" {signature} />
    </item>
  </channel>
</rss>''')
PY
echo "$out/appcast.xml"

if $publish; then
  step "Publishing GitHub release v$version"
  # Also as Instant.dmg, so releases/latest/download/Instant.dmg (the website's button) always works.
  cp "$dmg" $out/Instant.dmg
  gh release create "v$version" "$dmg" $out/Instant.dmg --title "Instant $version" --notes-file $out/notes.md --verify-tag

  step "Announcing it to installed copies (the appcast on the website)"
  cp $out/appcast.xml site/public/appcast.xml
  ./script/deploy-site.sh
  echo "Commit the appcast: git commit -m 'Appcast: Instant $version' site/public/appcast.xml"
fi
