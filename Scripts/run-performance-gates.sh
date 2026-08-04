#!/bin/bash
set -euo pipefail

if [[ $# -ne 1 || ! -x "$1" ]]; then
    echo "usage: $0 /absolute/path/to/swiftassist" >&2
    exit 64
fi

if command -v realpath >/dev/null 2>&1; then
    resolved_binary="$(realpath "$1")"
else
    resolved_binary="$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")"
fi
readonly SWIFTASSIST_BINARY="$resolved_binary"

case "$SWIFTASSIST_BINARY" in
    */debug/*)
        echo "Refusing to apply release performance limits to a debug executable." >&2
        echo "resolved_binary=$SWIFTASSIST_BINARY" >&2
        echo "Build with: swift build -c release --scratch-path /absolute/external/swiftassist-build" >&2
        exit 65
        ;;
esac

readonly PERFORMANCE_ROOT="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/swiftassist-performance.XXXXXX")"
readonly SYNTHETIC_ROOT="$PERFORMANCE_ROOT/synthetic"
readonly INCREMENTAL_ROOT="$PERFORMANCE_ROOT/incremental"
readonly OWNERSHIP_ROOT="$PERFORMANCE_ROOT/ownership"
readonly MAX_SYNTAX_SECONDS="8.0"
readonly MAX_INCREMENTAL_SECONDS="5.0"
readonly MAX_OWNERSHIP_SECONDS="8.0"
readonly MAX_RSS_BYTES="$((750 * 1024 * 1024))"

cleanup() {
    rm -rf -- "$PERFORMANCE_ROOT"
}
trap cleanup EXIT INT TERM

mkdir -p "$SYNTHETIC_ROOT/Sources" "$INCREMENTAL_ROOT/Sources" "$OWNERSHIP_ROOT/Sources"

write_configuration() {
    local destination="$1"
    printf '%s\n' \
        'schema: 2' \
        'profile: standard' \
        'maxJobs: 4' \
        'semanticMode: off' \
        'requiredCapabilities:' \
        '  - syntax' \
        '  - project-graph' \
        > "$destination"
}

write_configuration "$SYNTHETIC_ROOT/.swiftassist.yml"
write_configuration "$INCREMENTAL_ROOT/.swiftassist.yml"
write_configuration "$OWNERSHIP_ROOT/.swiftassist.yml"

# Exactly 100,000 valid Swift source lines. Unique declarations prevent the
# parser or analyzer from treating the fixture as repeated identical text.
awk 'BEGIN { for (i = 1; i <= 100000; i++) print "let generated_value_" i ": Int = " i }' \
    > "$SYNTHETIC_ROOT/Sources/Synthetic.swift"

# A 100-file/100,000-line project used to measure a one-file cache invalidation.
for file_index in $(seq 1 100); do
    awk -v file_index="$file_index" 'BEGIN {
        for (line = 1; line <= 1000; line++) {
            print "let incremental_" file_index "_" line ": Int = " line
        }
    }' > "$INCREMENTAL_ROOT/Sources/File${file_index}.swift"
done

# A source-derived ownership fixture with 2,500 independent retained closure
# paths. This measures immutable snapshot construction, adjacency indexing, and
# one bounded retention query without asserting that indexes are universally
# beneficial for small repositories.
awk 'BEGIN {
    for (i = 1; i <= 2500; i++) {
        print "final class OwnershipFixture" i " {"
        print "    var callback: (() -> Void)?"
        print "    func install() { callback = { self.finish() } }"
        print "    func finish() {}"
        print "}"
    }
}' > "$OWNERSHIP_ROOT/Sources/OwnershipFixture.swift"

measure() {
    local label="$1"
    local working_directory="$2"
    local timing_file="$PERFORMANCE_ROOT/${label}.time"
    shift 2

    (
        cd "$working_directory"
        /usr/bin/time -lp "$@" > "$PERFORMANCE_ROOT/${label}.stdout" 2> "$timing_file"
    )

    local elapsed
    local rss
    elapsed="$(awk '$1 == "real" { print $2; exit }' "$timing_file")"
    rss="$(awk '/maximum resident set size/ { print $1; exit }' "$timing_file")"
    if [[ -z "$elapsed" || -z "$rss" ]]; then
        echo "Could not parse performance metrics for $label" >&2
        cat "$timing_file" >&2
        exit 70
    fi
    printf '%s elapsed_seconds=%s max_rss_bytes=%s\n' "$label" "$elapsed" "$rss"
    PERFORMANCE_ELAPSED="$elapsed"
    PERFORMANCE_RSS="$rss"
}

echo "swiftassist_binary=$SWIFTASSIST_BINARY"
echo "swiftassist_version=$("$SWIFTASSIST_BINARY" --version)"
echo "hardware_os=$(uname -a)"
echo "hardware_arch=$(uname -m)"
if command -v sysctl >/dev/null 2>&1; then
    echo "hardware_cpu=$(sysctl -n machdep.cpu.brand_string 2>/dev/null || true)"
fi

measure synthetic "$SYNTHETIC_ROOT" \
    "$SWIFTASSIST_BINARY" check Sources \
    --config .swiftassist.yml --semantic off --format json \
    --fail-on-error false --no-cache --no-violation-cache

awk -v actual="$PERFORMANCE_ELAPSED" -v limit="$MAX_SYNTAX_SECONDS" \
    'BEGIN { if (actual > limit) { printf "synthetic time %.3fs exceeds %.3fs\n", actual, limit > "/dev/stderr"; exit 1 } }'
if (( PERFORMANCE_RSS > MAX_RSS_BYTES )); then
    echo "synthetic RSS $PERFORMANCE_RSS exceeds $MAX_RSS_BYTES bytes" >&2
    exit 1
fi

# Seed the incremental cache, invalidate exactly one source file, and time the
# subsequent whole-project command.
(
    cd "$INCREMENTAL_ROOT"
    "$SWIFTASSIST_BINARY" check Sources \
        --config .swiftassist.yml --semantic off --format json \
        --fail-on-error false --no-violation-cache \
        > "$PERFORMANCE_ROOT/incremental-seed.stdout"
)
printf '%s\n' 'let one_file_change: Int = 1' >> "$INCREMENTAL_ROOT/Sources/File1.swift"

measure incremental "$INCREMENTAL_ROOT" \
    "$SWIFTASSIST_BINARY" check Sources \
    --config .swiftassist.yml --semantic off --format json \
    --fail-on-error false --no-violation-cache

awk -v actual="$PERFORMANCE_ELAPSED" -v limit="$MAX_INCREMENTAL_SECONDS" \
    'BEGIN { if (actual > limit) { printf "incremental time %.3fs exceeds %.3fs\n", actual, limit > "/dev/stderr"; exit 1 } }'

measure ownership "$OWNERSHIP_ROOT" \
    "$SWIFTASSIST_BINARY" inspect retention OwnershipFixture2500 Sources \
    --format json --budget-bytes 12000 --max-items 20 --max-depth 12

awk -v actual="$PERFORMANCE_ELAPSED" -v limit="$MAX_OWNERSHIP_SECONDS" \
    'BEGIN { if (actual > limit) { printf "ownership time %.3fs exceeds %.3fs\n", actual, limit > "/dev/stderr"; exit 1 } }'
if (( PERFORMANCE_RSS > MAX_RSS_BYTES )); then
    echo "ownership RSS $PERFORMANCE_RSS exceeds $MAX_RSS_BYTES bytes" >&2
    exit 1
fi

echo "SwiftAssist performance gates passed."
