#!/bin/sh
set -eu

repository_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
version=$(tr -d '[:space:]' < "$repository_root/VERSION")

grep -Fq "public static let current = \"$version\"" \
    "$repository_root/Sources/StrictSwiftCore/Infrastructure/SwiftAssistVersion.generated.swift"

editor_version=$(jq -r '.version' "$repository_root/Editors/vscode/package.json")
test "$editor_version" = "$version"

lock_version=$(jq -r '.packages[""].version' "$repository_root/Editors/vscode/package-lock.json")
test "$lock_version" = "$version"

printf 'SwiftAssist version artifacts are consistent at %s.\n' "$version"
