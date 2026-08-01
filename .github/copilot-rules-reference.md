# StrictSwift v2 rules for coding agents

Use [the generated rule registry](../Documentation/RuleReference.generated.md) as the only current rule catalog. Use [the v2 migration table](../Documentation/RuleMigration-v2.md) only when translating an old ID.

Do not copy rule counts, defaults, or option names into this file. CI regenerates and verifies the authoritative catalog from the executable registry.

## Evidence contract

- A deterministic, gateable finding is a proven policy match and may fail CI at the configured severity.
- An advisory finding is a review lead. It cannot fail CI and must not be presented as proof of a defect.
- A skipped rule abstained because required evidence was unavailable. Do not infer that it passed or reconstruct its result with text matching.
- User-defined declarations whose names resemble standard-library or framework APIs are not equivalent to those APIs without resolution evidence.

## Edit contract

The v2 beta automatic allowlist is empty. Never apply a source change merely because a finding carries a structured suggestion. Ownership, weak/unowned capture, concurrency, error handling, lifecycle, resource, dead-code, security, and performance changes require human review and behavior-specific verification.

Run analysis with the lowercase executable:

```bash
strictswift check Sources --format agent
```
