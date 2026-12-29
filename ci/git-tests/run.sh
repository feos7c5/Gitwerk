#!/bin/bash
# Runs the Git tests on macOS or Linux: bash ci/git-tests/run.sh
set -eu
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="${GIT_TESTS_DIR:-$ROOT/.git-tests}"
rm -rf "$WORK/Sources" "$WORK/Tests"
mkdir -p "$WORK/Sources/GezweigCore" "$WORK/Tests/GezweigCoreTests"
cp "$ROOT/ci/git-tests/Package.swift" "$WORK/"
cp "$ROOT"/Gezweig/Git/*.swift "$WORK/Sources/GezweigCore/"
# Large files and SSH need Apple's CryptoKit and the keychain; Stubs.swift stands in for them.
rm "$WORK"/Sources/GezweigCore/{GitLFS,LocalRemoteAccess}.swift
while read -r file; do cp "$ROOT/Gezweig/$file" "$WORK/Sources/GezweigCore/"; done < "$ROOT/ci/git-tests/sources.txt"
cp "$ROOT/ci/git-tests/Stubs.swift" "$WORK/Sources/GezweigCore/"
cp "$ROOT"/ci/git-tests/*Tests.swift "$WORK/Tests/GezweigCoreTests/"
cd "$WORK"
swift test 2>&1
