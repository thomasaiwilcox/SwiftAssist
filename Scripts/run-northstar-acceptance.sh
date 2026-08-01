#!/bin/zsh
set -euo pipefail

readonly NORTHSTAR_REPOSITORY="/Users/thomas/Projects/TaskMan"
readonly PINNED_COMMIT="45ae33b505b70fc680b952894182923542aac763"
readonly STRICTSWIFT_REPOSITORY="/Users/thomas/Projects/FrozenProjects/StrictSwift"
readonly ACCEPTANCE_SCRIPT="${0:A}"
readonly ACCEPTANCE_CONFIGURATION="$STRICTSWIFT_REPOSITORY/Acceptance/Northstar.strictswift.yml"
readonly ADVISORY_FAMILIES=(concurrency architecture performance security testing)

# These are object-database reads only. Disable Git's optional lock files so
# even maintenance-oriented read paths cannot create metadata in Northstar.
export GIT_OPTIONAL_LOCKS=0

northstar_work_is_active() {
    # Compiler, test, build, index, and linker processes carry an input,
    # executable, module-cache, index-store, or build path in their arguments.
    # AWK avoids materializing and splitting the very large argument strings
    # emitted by a parallel Swift frontend build.
    if ps -axo pid=,comm=,args= | awk -v root="$NORTHSTAR_REPOSITORY" '
        index($0, root) {
            executable = $2
            sub(/^.*\//, "", executable)
            if (executable ~ /^(swift-frontend|swiftc|swift-build|swift-test|swift-driver|swift-package|swiftpm-testing-helper|xcodebuild|sourcekitd|SourceKitService|indexstore-db|clang|ld)$/ ||
                executable ~ /^Northstar.*Tests$/) {
                found = 1
                exit
            }
        }
        END { exit !found }
    '; then
        return 0
    fi

    return 1
}

advisory_configuration_for() {
    case "$1" in
        concurrency) print -r -- "$STRICTSWIFT_REPOSITORY/Acceptance/Northstar-Advisory-Concurrency.strictswift.yml" ;;
        architecture) print -r -- "$STRICTSWIFT_REPOSITORY/Acceptance/Northstar-Advisory-Architecture.strictswift.yml" ;;
        performance) print -r -- "$STRICTSWIFT_REPOSITORY/Acceptance/Northstar-Advisory-Performance.strictswift.yml" ;;
        security) print -r -- "$STRICTSWIFT_REPOSITORY/Acceptance/Northstar-Advisory-Security.strictswift.yml" ;;
        testing) print -r -- "$STRICTSWIFT_REPOSITORY/Acceptance/Northstar-Advisory-Testing.strictswift.yml" ;;
        *) print -u2 "unknown Northstar advisory family: $1"; return 64 ;;
    esac
}

advisory_rules_for() {
    case "$1" in
        architecture)
            print -l -- combine-retain-cycle coupling-metrics dead-code \
                escaping-reference god-class weak-delegate
            ;;
        *) print -u2 "no granular Northstar advisory rule list for family: $1"; return 64 ;;
    esac
}

derive_advisory_rule_configuration() {
    local family="$1"
    local selected_rule="$2"
    local base_configuration="$(advisory_configuration_for "$family")"
    local derived_configuration="$SNAPSHOT_DIRECTORY/.strictswift-advisory-$family-$selected_rule.yml"
    local family_rules="$(advisory_rules_for "$family" | tr '\n' ' ')"

    ruby -ryaml -e '
      input, output, selected, rules = ARGV
      document = YAML.safe_load(File.read(input), permitted_classes: [], aliases: false)
      # Psych applies YAML 1.1 booleans and reads the unquoted enum `off` as
      # false. Restore the schema-v2 semantic-mode spelling explicitly.
      document["semanticMode"] = "off"
      settings = document.fetch("advanced").fetch("ruleSettings")
      rules.split.each do |rule|
        settings.fetch(rule)["enabled"] = (rule == selected)
      end
      File.write(output, YAML.dump(document))
    ' "$base_configuration" "$derived_configuration" "$selected_rule" "$family_rules"

    print -r -- "$derived_configuration"
}

file_sha256() {
    shasum -a 256 "$1" | awk '{ print $1 }'
}

acceptance_signature() {
    local configuration="$1"
    local verifier="$2"
    print -nr -- \
        "$PINNED_COMMIT|$(file_sha256 "$STRICTSWIFT_BINARY")|$(file_sha256 "$configuration")|$(file_sha256 "$verifier")" |
        shasum -a 256 |
        awk '{ print $1 }'
}

write_signature() {
    local signature_file="$1"
    local signature="$2"
    local temporary_file="${signature_file}.tmp.$$"
    print -r -- "$signature" > "$temporary_file"
    mv -f -- "$temporary_file" "$signature_file"
}

if [[ $# -lt 1 || $# -gt 2 ]]; then
    print -u2 "usage: $0 /absolute/path/to/strictswift [all|deterministic|advisory|advisory:FAMILY|advisory:architecture:RULE]"
    exit 64
fi

readonly STRICTSWIFT_BINARY="$1"
readonly ACCEPTANCE_MODE="${2:-all}"
if [[ ! -x "$STRICTSWIFT_BINARY" ]]; then
    print -u2 "strictswift binary is not executable: $STRICTSWIFT_BINARY"
    exit 66
fi
case "$ACCEPTANCE_MODE" in
    all|deterministic|advisory|advisory:concurrency|advisory:architecture|\
    advisory:performance|advisory:security|advisory:testing) ;;
    advisory:architecture:*)
        selected_rule="${ACCEPTANCE_MODE#advisory:architecture:}"
        advisory_rules_for architecture | grep -Fxq -- "$selected_rule" || {
            print -u2 "invalid architecture advisory rule: $selected_rule"
            exit 64
        }
        ;;
    *) print -u2 "invalid acceptance mode: $ACCEPTANCE_MODE"; exit 64 ;;
esac

# Never contend with the actively developed app. This reads the process table only.
if northstar_work_is_active; then
    print -u2 "Northstar compilation is active; acceptance deferred without touching the repository."
    exit 75
fi

if [[ -n "${NORTHSTAR_ACCEPTANCE_SNAPSHOT:-}" ]]; then
    case "$NORTHSTAR_ACCEPTANCE_SNAPSHOT" in
        /private/tmp/strictswift-northstar.*) ;;
        *) print -u2 "resume snapshot must be an explicit /private/tmp/strictswift-northstar.* directory"; exit 64 ;;
    esac
    readonly SNAPSHOT_DIRECTORY="${NORTHSTAR_ACCEPTANCE_SNAPSHOT:A}"
    if [[ ! -d "$SNAPSHOT_DIRECTORY" ||
          ! -f "$SNAPSHOT_DIRECTORY/.strictswift-pinned-commit" ||
          "$(<"$SNAPSHOT_DIRECTORY/.strictswift-pinned-commit")" != "$PINNED_COMMIT" ]]; then
        print -u2 "resume snapshot is missing or does not match pinned commit $PINNED_COMMIT"
        exit 66
    fi
    readonly SNAPSHOT_WAS_CREATED=0
else
    # The only Northstar repository operations: read one commit object and archive it.
    git -C "$NORTHSTAR_REPOSITORY" cat-file -e "$PINNED_COMMIT^{commit}"
    readonly SNAPSHOT_DIRECTORY="$(mktemp -d /private/tmp/strictswift-northstar.XXXXXX)"
    readonly SNAPSHOT_WAS_CREATED=1
    git -C "$NORTHSTAR_REPOSITORY" archive "$PINNED_COMMIT" | tar -x -C "$SNAPSHOT_DIRECTORY"
    print -r -- "$PINNED_COMMIT" > "$SNAPSHOT_DIRECTORY/.strictswift-pinned-commit"
fi

cleanup() {
    if [[ "${KEEP_NORTHSTAR_SNAPSHOT:-1}" != "1" ]]; then
        case "$SNAPSHOT_DIRECTORY" in
            /private/tmp/strictswift-northstar.*) command rm -rf -- "$SNAPSHOT_DIRECTORY" ;;
            *) print -u2 "refusing to remove unexpected snapshot path: $SNAPSHOT_DIRECTORY" ;;
        esac
    else
        print "Preserved snapshot: $SNAPSHOT_DIRECTORY"
        print "Resume with: NORTHSTAR_ACCEPTANCE_SNAPSHOT=$SNAPSHOT_DIRECTORY $ACCEPTANCE_SCRIPT $STRICTSWIFT_BINARY $ACCEPTANCE_MODE"
    fi
}
trap cleanup EXIT INT TERM

if northstar_work_is_active; then
    print -u2 "Northstar compilation began while preparing the snapshot; acceptance deferred."
    exit 75
fi

cd "$SNAPSHOT_DIRECTORY"
zmodload zsh/datetime

run_guarded_analysis() {
    local label="$1"
    local stdout_path="$2"
    local stderr_path="$3"
    shift 3

    nice -n 10 "$STRICTSWIFT_BINARY" "$@" > "$stdout_path" 2> "$stderr_path" &
    local analysis_pid=$!

    while kill -0 "$analysis_pid" 2>/dev/null; do
        if northstar_work_is_active; then
            kill -TERM "$analysis_pid" 2>/dev/null || true
            wait "$analysis_pid" 2>/dev/null || true
            print -u2 "Northstar compilation began during $label; StrictSwift stopped and acceptance deferred."
            return 75
        fi
        sleep 1
    done

    if ! wait "$analysis_pid"; then
        print -u2 "StrictSwift $label failed."
        return 1
    fi
}

run_deterministic_acceptance() {
    local report="$SNAPSHOT_DIRECTORY/strictswift-northstar.json"
    local stderr_path="$SNAPSHOT_DIRECTORY/strictswift-northstar.stderr"
    local timing_file="$SNAPSHOT_DIRECTORY/strictswift-northstar.time"
    local signature_file="$SNAPSHOT_DIRECTORY/strictswift-northstar.signature"
    local verifier="$STRICTSWIFT_REPOSITORY/Scripts/verify-northstar-deterministic-report.rb"
    local expected_signature="$(acceptance_signature "$ACCEPTANCE_CONFIGURATION" "$verifier")"

    if [[ -s "$report" && -s "$timing_file" && -s "$signature_file" &&
          "$(<"$signature_file")" == "$expected_signature" ]] &&
       ruby "$verifier" \
           "$report" "$SNAPSHOT_DIRECTORY" >/dev/null; then
        print "Reusing verified deterministic report: $report"
        return
    fi

    local start_time="$EPOCHREALTIME"
    run_guarded_analysis \
        "deterministic acceptance" \
        "$report" \
        "$stderr_path" \
        ci Sources \
        --config "$ACCEPTANCE_CONFIGURATION" \
        --profile apple-app \
        --format json \
        --semantic off \
        --fail-on-error false
    local elapsed_seconds="$(( EPOCHREALTIME - start_time ))"
    print -r -- "$elapsed_seconds" > "$timing_file"

    if ! awk -v actual="$elapsed_seconds" 'BEGIN { exit !(actual <= 30.0) }'; then
        print -u2 "Northstar cold analysis took ${elapsed_seconds}s; release gate is 30s."
        return 1
    fi
    ruby "$verifier" "$report" "$SNAPSHOT_DIRECTORY"
    write_signature "$signature_file" "$expected_signature"
}

run_advisory_family() {
    local family="$1"

    # Whole-project architecture rules can be expensive and Northstar work may
    # start at any time. Checkpoint each rule independently so a deferred run
    # resumes from signed, verified reports rather than restarting the family.
    if [[ "$family" == "architecture" ]]; then
        local rule
        for rule in "${(@f)$(advisory_rules_for "$family")}"; do
            run_advisory_rule "$family" "$rule"
        done
        return
    fi

    local configuration="$(advisory_configuration_for "$family")"
    local report="$SNAPSHOT_DIRECTORY/strictswift-northstar-advisory-$family.json"
    local stderr_path="$SNAPSHOT_DIRECTORY/strictswift-northstar-advisory-$family.stderr"
    local signature_file="$SNAPSHOT_DIRECTORY/strictswift-northstar-advisory-$family.signature"
    local verifier="$STRICTSWIFT_REPOSITORY/Scripts/verify-northstar-advisory-report.rb"
    local expected_signature="$(acceptance_signature "$configuration" "$verifier")"

    if [[ -s "$report" && -s "$signature_file" &&
          "$(<"$signature_file")" == "$expected_signature" ]] &&
       ruby "$verifier" \
           "$report" "$SNAPSHOT_DIRECTORY" "$family" >/dev/null; then
        print "Reusing verified $family advisory report: $report"
        return
    fi

    run_guarded_analysis \
        "$family advisory sampling" \
        "$report" \
        "$stderr_path" \
        check Sources Tests \
        --config "$configuration" \
        --profile apple-app \
        --format json \
        --semantic off \
        --no-cache \
        --no-violation-cache \
        --fail-on-error false
    ruby "$verifier" "$report" "$SNAPSHOT_DIRECTORY" "$family"
    write_signature "$signature_file" "$expected_signature"
}

run_advisory_rule() {
    local family="$1"
    local rule="$2"
    local configuration="$(derive_advisory_rule_configuration "$family" "$rule")"
    local report="$SNAPSHOT_DIRECTORY/strictswift-northstar-advisory-$family-$rule.json"
    local stderr_path="$SNAPSHOT_DIRECTORY/strictswift-northstar-advisory-$family-$rule.stderr"
    local signature_file="$SNAPSHOT_DIRECTORY/strictswift-northstar-advisory-$family-$rule.signature"
    local verifier="$STRICTSWIFT_REPOSITORY/Scripts/verify-northstar-advisory-report.rb"
    local expected_signature="$(acceptance_signature "$configuration" "$verifier")"

    if [[ -s "$report" && -s "$signature_file" &&
          "$(<"$signature_file")" == "$expected_signature" ]] &&
       ruby "$verifier" \
           "$report" "$SNAPSHOT_DIRECTORY" "$family" "$rule" >/dev/null; then
        print "Reusing verified $family/$rule advisory report: $report"
        return
    fi

    run_guarded_analysis \
        "$family/$rule advisory sampling" \
        "$report" \
        "$stderr_path" \
        check Sources Tests \
        --config "$configuration" \
        --profile apple-app \
        --format json \
        --semantic off \
        --no-cache \
        --no-violation-cache \
        --fail-on-error false
    ruby "$verifier" "$report" "$SNAPSHOT_DIRECTORY" "$family" "$rule"
    write_signature "$signature_file" "$expected_signature"
}

case "$ACCEPTANCE_MODE" in
    all)
        run_deterministic_acceptance
        for family in "${ADVISORY_FAMILIES[@]}"; do run_advisory_family "$family"; done
        ;;
    deterministic)
        run_deterministic_acceptance
        ;;
    advisory)
        for family in "${ADVISORY_FAMILIES[@]}"; do run_advisory_family "$family"; done
        ;;
    advisory:architecture:*)
        run_advisory_rule architecture "${ACCEPTANCE_MODE#advisory:architecture:}"
        ;;
    advisory:*)
        run_advisory_family "${ACCEPTANCE_MODE#advisory:}"
        ;;
esac

print "Northstar acceptance snapshot: $SNAPSHOT_DIRECTORY"
if [[ -s "$SNAPSHOT_DIRECTORY/strictswift-northstar.time" ]]; then
    print "Northstar cold analysis: $(<"$SNAPSHOT_DIRECTORY/strictswift-northstar.time")s"
fi
print "Set KEEP_NORTHSTAR_SNAPSHOT=0 only when the disposable snapshot should be removed."
