#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "${1:-unsigned}" == unsigned ]] || { echo 'Use Xcode for local signing.' >&2; exit 2; }
version="$(cat VERSION)"
build_number="${BUILD_NUMBER:-1}"
repository="${SY_REPOSITORY:-yr123466/Shiyue-Release}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build_number" =~ ^[1-9][0-9]*$ ]]
[[ "$repository" =~ ^[a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+$ ]]
mkdir -p build dist
work="$(mktemp -d "${RUNNER_TEMP:-/tmp}/Shiyue.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT

swift ci/Icon.swift
xcodebuild -project Shiyue.xcodeproj -scheme Shiyue -configuration Release -sdk iphoneos \
  -destination 'generic/platform=iOS' -derivedDataPath "$PWD/build/DerivedData" \
  "CURRENT_PROJECT_VERSION=$build_number" "MARKETING_VERSION=$version" "SY_REPOSITORY=$repository" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= build
app="$PWD/build/DerivedData/Build/Products/Release-iphoneos/Shiyue.app"
test -s "$app/Shiyue"
plutil -lint "$app/Info.plist"
[[ "$(plutil -extract CFBundleShortVersionString raw "$app/Info.plist")" = "$version" ]]
[[ "$(plutil -extract CFBundleVersion raw "$app/Info.plist")" = "$build_number" ]]
[[ "$(plutil -extract SYRepository raw "$app/Info.plist")" = "$repository" ]]
# Local, optional branding. These files must never contain credentials.
if [[ -n "${SHIYUE_FEEDBACK_EMAIL:-}" ]]; then
  [[ "$SHIYUE_FEEDBACK_EMAIL" =~ ^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$ ]] || exit 2
  plutil -replace SYFeedbackEmail -string "$SHIYUE_FEEDBACK_EMAIL" "$app/Info.plist"
fi
for person in CreditAuthor CreditFirst CreditSecond; do
  if [[ -s "LocalCredits/$person.png" ]]; then
    cp "LocalCredits/$person.png" "$app/$person.png"
  fi
done
test ! -f "$app/embedded.mobileprovision"
cmp LICENSE "$app/LICENSE"
mkdir -p "$work/Payload"
ditto "$app" "$work/Payload/Shiyue.app"
name="Shiyue-$version-b$build_number-unsigned.ipa"
out="$PWD/dist/$name"
rm -f "$out"
(cd "$work" && /usr/bin/zip -qry "$out" Payload)
unzip -tq "$out"
(cd dist && shasum -a 256 "$name" > "$name.sha256")
