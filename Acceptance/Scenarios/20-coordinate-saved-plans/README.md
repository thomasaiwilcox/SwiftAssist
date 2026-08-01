# SA-SCENARIO-20 — Coordinate saved plans and suite planning

Status: implemented platform scenario. This is not a recipe.

The fixtures exercise same-project-root path and affected-symbol overlap,
non-overlapping plans, stale rejection after an earlier apply, dirty/untracked
shadow preservation, failed verification without publication, journal recovery,
and read-only suite planning across two fixture repositories.

The facility does not provide agent locks, scheduling, leases, cross-repository
symbol identity, merge resolution, or atomic multi-repository publication. Each
repository remains independently planned, verified, and applied.

Normative contract: [SA-SCENARIO-20](../../../swiftassist-executable-scenario-library-proposal-v0.1.md#sa-scenario-20--coordinate-saved-plans-and-suite-planning).
