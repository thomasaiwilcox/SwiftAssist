#!/bin/bash
set -euo pipefail

readonly SCRIPT_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
readonly REPOSITORY_ROOT="$(cd "$SCRIPT_DIRECTORY/.." && pwd -P)"

if [[ -n "${STRICTSWIFT_SCRATCH_PATH:-}" ]]; then
    scratch_path="$STRICTSWIFT_SCRATCH_PATH"
else
    readonly SCRATCH_PARENT="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
    scratch_key="$({ printf '%s\n' "$REPOSITORY_ROOT"; swift --version; } | cksum | awk '{ print $1 }')"
    scratch_path="$SCRATCH_PARENT/strictswift-tests-$scratch_key"
fi

mkdir -p "$scratch_path"
readonly SCRATCH_PATH="$(cd "$scratch_path" && pwd -P)"

case "$SCRATCH_PATH/" in
    "$REPOSITORY_ROOT/"*)
        echo "SwiftAssist tests require scratch data outside the repository." >&2
        echo "resolved_repository=$REPOSITORY_ROOT" >&2
        echo "resolved_scratch=$SCRATCH_PATH" >&2
        exit 64
        ;;
esac

swiftpm_options=()
dependency_mode="prebuilt-eligible"
if [[ "${STRICTSWIFT_USE_PREBUILTS:-0}" != "1" ]]; then
    swift_test_help="$(swift test --help)"
    if grep -q -- '--disable-experimental-prebuilts' <<< "$swift_test_help"; then
        swiftpm_options+=(--disable-experimental-prebuilts)
        dependency_mode="source"
    fi
    if grep -q -- '--disable-keychain' <<< "$swift_test_help"; then
        swiftpm_options+=(--disable-keychain)
    fi
fi

echo "strictswift_test_repository=$REPOSITORY_ROOT"
echo "strictswift_test_scratch=$SCRATCH_PATH"
echo "strictswift_dependency_mode=$dependency_mode"

cd "$REPOSITORY_ROOT"
exec swift test --scratch-path "$SCRATCH_PATH" "${swiftpm_options[@]}" "$@"
