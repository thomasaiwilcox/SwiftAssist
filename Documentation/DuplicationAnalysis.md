# Repeated and similar code analysis

`code-duplication` is a project-scoped advisory rule. It identifies repeated
implementation regions that may deserve a shared abstraction, but it never
claims equivalence and never gates CI.

## Detection model

The analyzer compares complete function, initializer, accessor, and closure
bodies together with bounded statement windows. It first finds exact and
identifier/literal-renamed clones, then uses locality-sensitive structural
fingerprints to constrain fuzzy comparisons. Candidate pairs are aligned using
syntax, control-flow, call-surface, effect, and type evidence and are clustered
into one finding per clone group.

API and member names are not treated as renameable locals. Differences in
calls, literal policy, throwing/async behavior, mutation, actor isolation, or
module ownership appear as cautions rather than being hidden inside one score.

Production and test sources form separate comparison domains. Comparisons are
module-local unless `compareAcrossModules` is enabled. Generated and vendor
sources are excluded by default.

## Semantic degradation

Syntax-only analysis is always available. In hybrid or full semantic mode,
StrictSwift resolves candidate call sites after the cheap fingerprint pass and
uses SourceKit declaration USRs and fully qualified types as additional
evidence. Partial or unavailable resolution lowers confidence and is recorded
in `semanticResolutionCoverage` and `limitations`; the rule does not silently
pretend lexical names are semantic identities.

## Agent decision packet

Agent report schema v5 retains the typed `decisionPacket` on duplication
findings unchanged and includes source-role grouping. The packet contains:

- a content-derived clone-group ID and classification;
- every reported source range, module, role, symbol, and token count;
- independent syntax, structure, control-flow, call, and optional type scores;
- concrete differences, extraction signals, cautions, and limitations;
- a review disposition and validation guidance.

Agents should use these fields to prioritize investigation. Before extracting
shared code, they must inspect all occurrences, preserve evaluation order and
effects, choose an architecturally appropriate owner, and run tests covering
every enclosing symbol. StrictSwift deliberately supplies no automatic edit or
speculative shared API.

## Suppression

Suppress an intentionally independent occurrence with the standard syntax:

```swift
// strictswift:ignore code-duplication -- Separate policy must evolve independently.
performTenantSpecificValidation()
```

The suppressed occurrence is removed before groups are formed. If fewer than
two occurrences remain, no finding is emitted.
