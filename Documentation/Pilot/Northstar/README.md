# Northstar opportunity-ledger pilot kit

This directory is the repository-ready pilot configuration requested by the
proposal. Copy `opportunity-policy.yml` to
`.swiftassist/opportunity-policy.yml`, merge the AGENTS instructions through
normal Northstar review, declare a stable `.swiftassist/repository-identity`,
and create `.swiftassist/recipe-trust-policy.json` with the real SSH public keys
for the named reviewer and maintainer identities.

The pilot starts with near-fit gaps, not pre-approved candidate recipes. Run it
for roughly one month or a representative number of goals, then use:

```bash
swiftassist opportunities gaps
swiftassist opportunities value
swiftassist opportunities unresolved
swiftassist opportunities cluster
swiftassist opportunities compare --repository <another-authorised-checkout>
```

Review occurrence volume, duplicate suggestions, recording burden, evidence
completeness, bounded variants, correct non-recipe destinations, and missing
engine evidence. The kit deliberately contains no private key, signature,
Northstar source, pre-approved exemplar, or installed recipe. Actual Northstar
execution and evidence validation are deferred until separately authorised.
