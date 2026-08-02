# Trusted repository-owned recipes

SwiftAssist can load repository-specific transformation recipes from a signed
registry. Custom recipes are declarative, versioned, hash-bound, and
non-Turing-complete. They use the same typed intent validation, plan recreation,
protected-path checks, architecture budgets, shadow build/test, declared-diff
proof, recipe verifier, idempotence check, and atomic publication as built-ins.

Arbitrary Swift plugins, scripts, dynamic libraries, shell commands, network
hooks, and custom executable verifiers are not accepted by this format.

## Authority chain

```text
immutable opportunity assessment
        |
        v
SSH-signed reviewer candidate approval
        |
        v
declarative recipe + success/refusal scenario bundle
        |
        v
SSH-signed maintainer admission
        |
        v
SSH-signed, chained trusted registry publication
        |
        v
transform plan -> transform apply
```

No earlier artifact grants the authority of a later one. In particular, a
candidate approval does not install a recipe, and an admission record does not
make a recipe discoverable until a valid registry version publishes it.

## Trust policy

Create `.swiftassist/recipe-trust-policy.json` as strict JSON. Store only public
keys. Private keys, tokens, passphrases, environment dumps, and agent-visible
approval secrets must never be placed in this document.

```json
{
  "format": "swiftassist-recipe-trust-policy",
  "identities": [
    {
      "id": "architecture-review",
      "roles": ["reviewer"],
      "sshPublicKey": "ssh-ed25519 AAAA..."
    },
    {
      "id": "recipe-maintainer",
      "roles": ["maintainer"],
      "sshPublicKey": "ssh-ed25519 AAAA..."
    }
  ],
  "repositoryIdentity": "northstar-engineering",
  "requirements": {
    "admissionMaintainerSignatures": 1,
    "candidateReviewerSignatures": 1,
    "registryMaintainerSignatures": 1
  },
  "schema": 1
}
```

Thresholds require distinct configured identities with the relevant role.
Signatures use OpenSSH `ssh-keygen -Y` namespaces and bind canonical payload
bytes. A changed candidate, policy, manifest, scenario bundle, admission, or
registry payload invalidates its signatures.

Trust identities may declare validity and revocation dates. Opportunity
decisions additionally carry a signed expiry bounded by opportunity policy.
Candidate approval, admission, and registry payloads carry canonical decision
or publication timestamps. Key removal, rotation, or a policy change makes
artifacts bound to the earlier policy stale; recipe deprecation and revocation
remain separate signed registry transitions. A repository may also require the
current Git commit to pass `git verify-commit` before privileged CLI actions.

The `--signer` option takes `identity=SSH_PRIVATE_KEY_PATH` and may be repeated.
SwiftAssist passes the path to `ssh-keygen`; it does not copy private key bytes
into an artifact or report. SSH-agent or hardware-backed confirmation remains
outside the process when the configured key supports it.

## Scaffold through the transformation boundary

`opportunities scaffold` remains read-only. To create files, plan the admitted
`scaffold-declarative-recipe@1` recipe:

```yaml
schema: 1
format: swiftassist-transformation-intent
id: scaffold-selection-command
recipe: scaffold-declarative-recipe@1
candidateAssessmentSHA256: <canonical assessment SHA-256>
candidateApprovalSHA256: <SHA-256 of signed reviewer approval JSON>
candidate:
  id: northstar-selection-command
  version: 1
  title: Northstar selection command
  summary: Adds the exact reviewed command surfaces.
  transformationClass: T1-explicit-policy
```

```bash
swiftassist transform plan scaffold.yml --format agent
swiftassist transform apply \
  .swiftassist/runs/scaffold-selection-command/plan.json \
  --approve approved-candidate-assessment
```

Planning refuses with a typed gap until the approval exists beneath
`.swiftassist/opportunities/approvals`, validates against the current trust
policy, and binds the requested assessment. The recipe then creates four files beneath
`.swiftassist/recipes/packages/<recipe>@<version>/`. The manifest is marked
`incomplete: true`; the scenario set is empty. Neither can pass validation or
gain runtime authority until a maintainer completes the explicit TODOs.

## Declarative manifest

The package entry point is `recipe.json` with format
`swiftassist-declarative-recipe`, schema 1. It contains:

- the exact candidate-assessment SHA-256;
- a complete `TransformationDescriptor`;
- declared type/protocol introduction counts;
- 1–32 create or replace operation templates;
- explicit affected-symbol labels;
- strict bindings from declared intent paths to template tokens.

Every interpolation uses one of four encodings:

- `swift-identifier` validates a Swift identifier;
- `swift-string-literal` emits a quoted, escaped literal;
- `path-component` accepts one bounded component and may appear only in paths;
- `allowed-value` accepts only a value enumerated by the signed intent schema.

External operations may target only repository-relative, non-governance
`.swift` paths (never `.swiftassist` or `.strictswift`). Path
tokens cannot use source encodings, path-component values cannot enter source,
unknown or unused tokens are rejected, and unresolved tokens block planning.
T3, migration, refactor, executable custom-verifier, build-generated, unknown-
key, unbounded-operation, and compatibility-alias manifests are rejected.
Parse, build, test, and idempotence requirements must all be enabled in the
signed descriptor; repository policy cannot weaken those admission gates.

The only verifier identity accepted for this format is
`external-declarative-output`. It re-renders every admitted output independently
and checks exact bytes in the shadow workspace. The normal change-contract and
changed-code analysis checks remain additional gates.

## Scenario bundle

`Scenarios/scenario-set.json` uses format
`swiftassist-declarative-recipe-scenarios`, schema 1. It must include at least
one success and one refusal case. Each case binds a fixture, intent, expected
assessment, exact operation paths, and typed gap categories.

Validation copies every fixture into a disposable workspace and proves:

- exact recipe and intent identity;
- expected assessment, operations, and typed refusal gaps;
- shadow build and test success for successful cases;
- recipe-specific exact-output verification;
- declared diff and changed-code analysis;
- successful atomic apply;
- an empty, unblocked second plan for idempotence;
- zero operations plus typed gaps for refusal cases.

The scenario-bundle identity hashes every regular file's normalized relative
path and exact bytes. Symlinks, oversized files, and oversized bundles are
rejected.

```bash
swiftassist recipes validate \
  .swiftassist/recipes/packages/northstar-selection-command@1
```

## Approve, admit, and publish

Approve the exact immutable assessment with reviewer identities:

```bash
swiftassist opportunities approve <ASSESSMENT_ID_OR_SHA256> \
  --signer architecture-review=/path/to/reviewer-key
```

After the manifest and scenarios validate, create an immutable admission:

```bash
swiftassist recipes admit \
  .swiftassist/recipes/packages/northstar-selection-command@1 \
  --approval .swiftassist/opportunities/approvals/<assessment>-v1.json \
  --signer recipe-maintainer=/path/to/maintainer-key
```

Publish the admitted recipe:

```bash
swiftassist recipes publish \
  .swiftassist/recipes/packages/northstar-selection-command@1 \
  --approval .swiftassist/opportunities/approvals/<assessment>-v1.json \
  --admission .swiftassist/recipes/admissions/northstar-selection-command@1.json \
  --signer recipe-maintainer=/path/to/maintainer-key
```

The current registry is `.swiftassist/recipes/trusted-registry.json`. Every
publication also writes an immutable content-identified history document under
`.swiftassist/recipes/registry/`. Registry versions form a signed predecessor
chain back to version 1. Discovery rejects missing history, changed artifacts,
stale policy hashes, invalid signatures, unmet thresholds, duplicate recipe
identities, or changed scenario/admission/approval bindings. It never falls
back silently to built-ins when a configured registry is invalid.

`swiftassist transform recipes`, `explain-recipe`, `plan`, `apply`, managed
verification, suite planning, and opportunity evidence resolution all discover
the valid repository registry. The build plugin remains analysis-only.

## Deprecation and revocation

Published versions are immutable. Status changes create another signed registry
version and retain the package, admission, approval, and earlier registry
history:

```bash
swiftassist recipes deprecate northstar-selection-command@1 \
  --reason "Superseded by version 2." \
  --signer recipe-maintainer=/path/to/maintainer-key

swiftassist recipes revoke northstar-selection-command@1 \
  --reason "Verifier contract is insufficient for the admitted source shape." \
  --signer recipe-maintainer=/path/to/maintainer-key
```

Deprecated and revoked recipes are excluded from new planning. Existing saved
plans become stale because the executable registry fingerprint changes.
Revocation is terminal in the CLI; publish a corrected immutable recipe version
instead of reactivating it.

Use `swiftassist recipes registry` to verify the complete trust chain and list
the resulting executable registry.
