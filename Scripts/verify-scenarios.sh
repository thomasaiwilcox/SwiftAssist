#!/bin/bash
set -euo pipefail

readonly SCRIPT_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
readonly REPOSITORY_ROOT="$(cd "$SCRIPT_DIRECTORY/.." && pwd -P)"
scenario_temporary_root="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/swiftassist-scenarios.XXXXXX")"
readonly TEMPORARY_ROOT="$(cd "$scenario_temporary_root" && pwd -P)"
readonly ACCEPTANCE_SCRATCH="$TEMPORARY_ROOT/build"
trap 'rm -rf "$TEMPORARY_ROOT"' EXIT

STRICTSWIFT_SCRATCH_PATH="$ACCEPTANCE_SCRATCH" \
    "$SCRIPT_DIRECTORY/run-tests.sh" --filter ScenarioCatalogTests
STRICTSWIFT_SCRATCH_PATH="$ACCEPTANCE_SCRATCH" \
    "$SCRIPT_DIRECTORY/run-tests.sh" --filter ImplementedRecipeScenarioTests
STRICTSWIFT_SCRATCH_PATH="$ACCEPTANCE_SCRATCH" \
    "$SCRIPT_DIRECTORY/run-tests.sh" --filter CoordinationScenarioTests

swift build \
    --package-path "$REPOSITORY_ROOT" \
    --product swiftassist \
    --scratch-path "$TEMPORARY_ROOT/build"

readonly EXECUTABLE="$TEMPORARY_ROOT/build/debug/swiftassist"
"$EXECUTABLE" scenarios reference --output "$TEMPORARY_ROOT/ScenarioReference.generated.md"
"$EXECUTABLE" transform recipes --format markdown --output "$TEMPORARY_ROOT/TransformationReference.generated.md"

cmp "$REPOSITORY_ROOT/Documentation/ScenarioReference.generated.md" \
    "$TEMPORARY_ROOT/ScenarioReference.generated.md"
cmp "$REPOSITORY_ROOT/Documentation/TransformationReference.generated.md" \
    "$TEMPORARY_ROOT/TransformationReference.generated.md"

echo "SwiftAssist scenario acceptance passed: catalog, canonical artifacts, and generated references verified."
