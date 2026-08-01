# Transformation Acceptance Contract

No recipe becomes automatic merely because its output parses or builds. An
automatic subcase must satisfy all of these gates on neutral fixtures and on a
separately authorised, disposable real-code acceptance snapshot:

1. Every semantic choice is represented by typed intent.
2. The central invariant has validation independent of the generated source.
3. Shuffled discovery and intent ordering produce byte-identical plans.
4. Replanning the transformed snapshot produces no operation.
5. Unsupported, ambiguous, macro-generated, conditionally compiled, protected,
   stale, tampered, symlinked, and path-escaping inputs abstain safely.
6. The observed shadow diff exactly equals the declared operation set.
7. Interrupted publication restores exact original bytes.
8. Machine-readable schemas and human/agent byte bounds remain compatible.
9. Performance and agent benchmark thresholds pass.
10. The adjudicated fixture set contains zero false automatic operations.

Equivalent campaigns additionally prove unchanged declaration, API, and
diagnostic surfaces where applicable. Additive campaigns prove exact additions
and no undeclared removal or signature drift. Migration campaigns include old
version fixtures, round trips, and explicit failure behavior. Managed generation
must reproduce exact bytes and report zero drift.

Real-product acceptance is read-only first. Export a pinned commit to a
disposable directory, run at reduced priority with workload guards, and retain
the source, plan, binary, registry, verifier, and evidence hashes with human
adjudication. SwiftAssist must not inspect or mutate an active product working
tree merely to gather acceptance evidence.
