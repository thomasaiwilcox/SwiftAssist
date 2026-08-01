#!/bin/bash
set -euo pipefail

if [[ $# -ne 1 || ! -x "$1" ]]; then
    echo "usage: $0 /absolute/path/to/strictswift" >&2
    exit 64
fi

if command -v realpath >/dev/null 2>&1; then
    resolved_binary="$(realpath "$1")"
else
    resolved_binary="$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")"
fi
readonly STRICTSWIFT_BINARY="$resolved_binary"

case "$STRICTSWIFT_BINARY" in
    */debug/*)
        echo "Refusing to apply release performance limits to a debug executable." >&2
        echo "resolved_binary=$STRICTSWIFT_BINARY" >&2
        echo "Build with: swift build -c release --scratch-path /absolute/external/strictswift-build" >&2
        exit 65
        ;;
esac

readonly PERFORMANCE_ROOT="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/strictswift-performance.XXXXXX")"
readonly SYNTHETIC_ROOT="$PERFORMANCE_ROOT/synthetic"
readonly INCREMENTAL_ROOT="$PERFORMANCE_ROOT/incremental"
readonly MAX_SYNTAX_SECONDS="8.0"
readonly MAX_INCREMENTAL_SECONDS="5.0"
readonly MAX_RSS_BYTES="$((750 * 1024 * 1024))"

cleanup() {
    rm -rf -- "$PERFORMANCE_ROOT"
}
trap cleanup EXIT INT TERM

mkdir -p "$SYNTHETIC_ROOT/Sources" "$INCREMENTAL_ROOT/Sources"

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

write_configuration "$SYNTHETIC_ROOT/.strictswift.yml"
write_configuration "$INCREMENTAL_ROOT/.strictswift.yml"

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

echo "strictswift_binary=$STRICTSWIFT_BINARY"
echo "strictswift_version=$("$STRICTSWIFT_BINARY" --version)"
echo "hardware_os=$(uname -a)"
echo "hardware_arch=$(uname -m)"
if command -v sysctl >/dev/null 2>&1; then
    echo "hardware_cpu=$(sysctl -n machdep.cpu.brand_string 2>/dev/null || true)"
fi

measure synthetic "$SYNTHETIC_ROOT" \
    "$STRICTSWIFT_BINARY" check Sources \
    --config .strictswift.yml --semantic off --format json \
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
    "$STRICTSWIFT_BINARY" check Sources \
        --config .strictswift.yml --semantic off --format json \
        --fail-on-error false --no-violation-cache \
        > "$PERFORMANCE_ROOT/incremental-seed.stdout"
)
printf '%s\n' 'let one_file_change: Int = 1' >> "$INCREMENTAL_ROOT/Sources/File1.swift"

measure incremental "$INCREMENTAL_ROOT" \
    "$STRICTSWIFT_BINARY" check Sources \
    --config .strictswift.yml --semantic off --format json \
    --fail-on-error false --no-violation-cache

awk -v actual="$PERFORMANCE_ELAPSED" -v limit="$MAX_INCREMENTAL_SECONDS" \
    'BEGIN { if (actual > limit) { printf "incremental time %.3fs exceeds %.3fs\n", actual, limit > "/dev/stderr"; exit 1 } }'

echo "StrictSwift performance gates passed."
