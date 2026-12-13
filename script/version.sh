#!/bin/zsh
# Sets the app version and bumps the build number, then regenerates the Xcode project.
#
#   ./script/version.sh            # print the current version and build
#   ./script/version.sh 0.2.0      # set the version to 0.2.0, build number + 1
#
# Commit the result, then tag it: git tag v0.2.0
set -euo pipefail
cd "${0:A:h}/.."

spec=project.yml
current=$(sed -nE 's/^ *MARKETING_VERSION: *"?([^"]+)"?$/\1/p' $spec)
build=$(sed -nE 's/^ *CURRENT_PROJECT_VERSION: *"?([0-9]+)"?$/\1/p' $spec)

if (( $# == 0 )); then
  echo "$current ($build)"
  exit 0
fi

version=$1
if [[ ! $version =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]]; then
  echo "Version must look like 1.2.3, got: $version" >&2
  exit 1
fi

next=$((build + 1))
sed -i '' -E \
  -e "s/^( *MARKETING_VERSION: *).*/\1$version/" \
  -e "s/^( *CURRENT_PROJECT_VERSION: *).*/\1$next/" \
  $spec
xcodegen generate --quiet

echo "$current ($build) → $version ($next)"
if ! grep -q "^## \[$version\]" CHANGELOG.md; then
  echo "Add a '## [$version]' section to CHANGELOG.md before tagging."
fi
