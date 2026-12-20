#!/usr/bin/env bash
set -euo pipefail
expected="${1:-}"
base="https://github.com/$GITHUB_REPOSITORY/releases"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"

# Verify anonymously, just like the app. Never read URLs from downloaded JSON.
fetch() {
  curl --proto '=https' --proto-redir '=https' -fsSL --max-time 40 "$1" -o "$2"
}
for attempt in {1..10}; do
  source_type=manifest
  if ! fetch "$base/latest/download/update.json" latest.json; then
    # Legacy releases predate the manifest. Require it on every new publish.
    if [[ -n "$expected" ]] || ! fetch "https://api.github.com/repos/$GITHUB_REPOSITORY/releases/latest" latest.json; then
      sleep 6
      continue
    fi
    source_type=api
  fi
  tag="$(jq -er '.tag_name' latest.json)"
  [[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+-b[0-9]+$ ]]
  if [[ -n "$expected" && "$tag" != "$expected" ]]; then
    sleep 6
    continue
  fi
  file="Shiyue-${tag#v}-unsigned.ipa"
  if [[ "$source_type" == manifest ]]; then
    jq -e --arg repo "$GITHUB_REPOSITORY" --arg f "$file" '
      .schema==1 and .repository==$repo and .draft==false and .prerelease==false and
      (.assets | length)==1 and .assets[0].name==$f and .assets[0].state=="uploaded" and
      .assets[0].size>0' latest.json
  else
    jq -e --arg f "$file" '[.assets[].name] | (index($f)!=null and index($f+".sha256")!=null)' latest.json
  fi
  echo "Checking $tag via $source_type"
  if fetch "$base/download/$tag/$file" "$file" && fetch "$base/download/$tag/$file.sha256" checksum; then
    digest=$(awk 'NR==1{print $1}' checksum)
    [[ "$digest" =~ ^[0-9a-f]{64}$ ]]
    echo "SHA256 $digest"
    echo "$digest  $file" | sha256sum -c -
    unzip -tq "$file"
    if [[ "$source_type" == manifest ]]; then
      [[ $(stat -c %s "$file") == "$(jq -r '.assets[0].size' latest.json)" ]]
      fetch "$base/download/$tag/LICENSE" license-published
      unzip -p "$file" Payload/Shiyue.app/LICENSE | cmp - license-published
      echo "Published license matches the IPA"
    fi
    exit 0
  fi
  sleep 6
done
exit 1
