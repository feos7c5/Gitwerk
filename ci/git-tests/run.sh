#!/bin/bash
# Runs the Git tests on macOS or Linux: bash ci/git-tests/run.sh
set -eu
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="${GIT_TESTS_DIR:-$ROOT/.git-tests}"
rm -rf "$WORK/Sources" "$WORK/Tests"
mkdir -p "$WORK/Sources/GitwerkCore" "$WORK/Tests/GitwerkCoreTests"
cp "$ROOT/ci/git-tests/Package.swift" "$WORK/"
cp "$ROOT"/Gitwerk/Git/*.swift "$WORK/Sources/GitwerkCore/"
# Large files and SSH need Apple's CryptoKit and the keychain; Stubs.swift stands in for them.
rm "$WORK"/Sources/GitwerkCore/{GitLFS,LocalRemoteAccess}.swift
while read -r file; do cp "$ROOT/Gitwerk/$file" "$WORK/Sources/GitwerkCore/"; done < "$ROOT/ci/git-tests/sources.txt"
cp "$ROOT/ci/git-tests/Stubs.swift" "$WORK/Sources/GitwerkCore/"
cp "$ROOT"/ci/git-tests/*Tests.swift "$WORK/Tests/GitwerkCoreTests/"
cd "$WORK"
swift test 2>&1
