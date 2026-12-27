#!/bin/bash
set -euo pipefail
project="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$project/.build/module-cache"
compile_test() {
  xcrun swiftc -parse-as-library -target arm64-apple-macos27.0 \
  -module-cache-path "$project/.build/module-cache" \
  "$project/src/SpaceModel.swift" "$project/src/Cleanup.swift" "$project/src/Remnants.swift" "$project/src/StorageAudit.swift" "$project/src/SpaceAccounting.swift" "$project/tests/$1.swift" \
  -o "$project/.build/$1" -framework SwiftUI -framework AppKit
}
cd "$project"
compile_test SpaceModelTests
"$project/.build/SpaceModelTests"
if [[ "${1:-}" == "--test-trash" ]]; then
  compile_test TrashIntegrationTests
  "$project/.build/TrashIntegrationTests"
fi
