#!/usr/bin/env bash
set -euo pipefail
base="https://github.com/$GITHUB_REPOSITORY/releases/download"
expected="${1:-}"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
for i in {1..10}; do
  if curl -fsSL "https://api.github.com/repos/$GITHUB_REPOSITORY/releases/latest" -o latest.json && jq -e '.tag_name | test("^v[0-9]+[.][0-9]+[.][0-9]+-b[0-9]+$")' latest.json; then
    tag=$(jq -r .tag_name latest.json)
    if [[ -n "$expected" && "$tag" != "$expected" ]]; then
      sleep 6
      continue
    fi
    file="Shiyue-${tag#v}-unsigned.ipa"
    if jq -e --arg f "$file" '[.assets[].name] | (index($f)!=null and index($f+".sha256")!=null)' latest.json; then
      echo "Checking $tag"
      curl --retry 3 --proto "=https" --proto-redir "=https" -fsSL "$base/$tag/$file" -o "$file"
      curl --retry 3 --proto "=https" --proto-redir "=https" -fsSL "$base/$tag/$file.sha256" -o checksum
      digest=$(awk 'NR==1{print $1}' checksum)
      [[ "$digest" =~ ^[0-9a-f]{64}$ ]]
      echo "SHA256 $digest"
      echo "$digest  $file" | sha256sum -c -
      unzip -tq "$file"
      exit 0
    fi
  fi
  sleep 6
done
exit 1
