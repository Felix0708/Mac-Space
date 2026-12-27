#!/bin/bash
# Local development only. Never put the developer certificate into dist.
set -euo pipefail
project="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project"
/usr/bin/codesign --verify --strict --deep dist/여백.app
identity="$(/usr/bin/security find-identity -v -p codesigning | /usr/bin/awk '/"Apple Development: / {id=$2; n++} END {if (n==1) print id}')"
if ! [[ "$identity" =~ ^[A-Fa-f0-9]{40}$ ]]; then
  echo '유효한 Apple Development 인증서 하나가 필요합니다.' >&2
  exit 1
fi
mkdir -p .build
stage="$(mktemp -d .build/local-sign.XXXXXXXX)"
app="$stage/여백.app"
/usr/bin/ditto dist/여백.app "$app"
/usr/bin/codesign --force --sign "$identity" --timestamp=none "$app"
/usr/bin/codesign --verify --deep --strict "$app"
printf '%s\n' "$app"
