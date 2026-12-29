#!/bin/bash
# Runs the Git tests on macOS or Linux: bash ci/git-tests/run.sh
set -eu
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="${GIT_TESTS_DIR:-$ROOT/.git-tests}"
rm -rf "$WORK/Sources" "$WORK/Tests"
mkdir -p "$WORK/Sources/KodriCore" "$WORK/Tests/KodriCoreTests"
cp "$ROOT/ci/git-tests/Package.swift" "$WORK/"
cp "$ROOT"/Kodri/Git/*.swift "$WORK/Sources/KodriCore/"
# Large files and SSH need Apple's CryptoKit and the keychain; Stubs.swift stands in for them.
rm "$WORK"/Sources/KodriCore/{GitLFS,LocalRemoteAccess}.swift
while read -r file; do cp "$ROOT/Kodri/$file" "$WORK/Sources/KodriCore/"; done < "$ROOT/ci/git-tests/sources.txt"
cp "$ROOT/ci/git-tests/Stubs.swift" "$WORK/Sources/KodriCore/"
cp "$ROOT"/ci/git-tests/*Tests.swift "$WORK/Tests/KodriCoreTests/"
cd "$WORK"
swift test 2>&1
