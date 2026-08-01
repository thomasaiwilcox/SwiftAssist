# Deterministic file recomposition

SwiftAssist recomposition repairs physical over-decomposition without
redesigning a program. It moves complete top-level declarations and extension
blocks between files. It does not inline functions, remove protocols, rewrite
APIs, alter declaration bodies, or collapse target and source-role boundaries.

The objective is lower navigation cost with preserved responsibilities—not the
smallest possible file count.

Plan schema v1 records project-relative identities, target, Swift module,
source role and topology provenance, complete source snapshots and hashes,
declaration ranges, cohesion metrics, assessments, and content-addressed
create/replace/delete operations.

## Workflow

Planning is read-only unless `--output` is supplied:

```bash
swiftassist recompose plan Sources Tests --format human
swiftassist recompose plan Sources Tests --format json --output plan.json
swiftassist recompose explain FAMILY_ID --plan plan.json
```

Automatic families satisfy every structural predicate. Review families need an
explicit, repeatable approval:

```bash
swiftassist recompose apply plan.json \
  --approve REVIEW_FAMILY_ID \
  --proof-output proof.json
```

Use `--family FAMILY_ID` repeatedly to select a subset. With no `--family`,
`apply` selects every automatic family plus explicitly approved review
families. Approval authorizes only the cohesion decision; it never bypasses a
mechanical or verification gate.

Package resolution is disabled and every verification command runs inside the
host OS network sandbox unless `--allow-network-package-resolution` is
supplied. If the host cannot provide network isolation, verification abstains.
Built-in SwiftPM commands disable SwiftPM's inner subprocess sandbox while they
run inside SwiftAssist's outer network-denial sandbox. This avoids unsupported
nested sandboxing on macOS without relaxing the campaign's network boundary.

If the process is interrupted while publishing verified files, run:

```bash
swiftassist recompose recover
```

The recovery journal contains the exact original bytes, hashes, and file
permissions for the active campaign.

## Classification

| Assessment | Meaning |
| --- | --- |
| `automatic` | Exact local owner family; every hard predicate passed |
| `review` | Mechanically representable, but the responsibility or import decision needs approval |
| `protected` | Intentional boundary such as a conformance, platform split, generated source, protocol seam, or configured protection |
| `blocked` | Missing topology, unsafe path, source literal, collision, legal-header mismatch, size violation, or another failed hard gate |

Scores never authorize automatic application. Automatic eligibility is based
only on hard predicates.

Zero-configuration inference requires:

- an exact local root declaration in `Owner.swift`;
- at least three participating files;
- exact UpperCamelCase filename prefixes;
- extension-only fragments of that owner;
- one authoritative target and source role;
- no conformance, conditional/constrained extension, macro/generated/platform
  boundary, source-location literal, operator, precedence group, private-name
  collision, top-level collision, or differing legal header;
- identical exact import sets;
- an output below the configured file-length limit; and
- at least two fewer files to traverse.

Prefix clusters, sibling helper types, mixed-owner files, comment-only anchors,
and bounded partitions of very large owners remain review-only. An extension
of an owner not declared in the project is not grouped.

## Rendering contract

The existing canonical root remains the destination. Its bytes stay first.
Moved top-level items follow in normalized project-relative path order.

- Declaration cores, attributes, documentation, attached comments, bodies, and
  internal order remain byte-identical.
- Existing destination imports keep their order. Missing exact imports are
  appended in stable source-path order and exact duplicates are removed.
- Differing import sets require a configured `semantic-reference` command whose
  normalized before/after output is identical.
- One identical legal header is retained. Differing legal headers block.
- Only a small recognized vocabulary of obsolete file-layout prose may be
  removed. Legal text, documentation, rationale, and `MARK` comments remain.
- No repository-wide formatter runs.
- A source is deleted only when all of its top-level declarations move.

## Verification and proof

`apply` is one campaign. Any selected-family failure publishes nothing.

SwiftAssist binds the plan to the tool version, configuration, project root,
topology, every planned source hash, declaration ranges, operations, and output
hashes. It then:

1. creates a Git worktree plus exact dirty/untracked overlay, or a content copy
   for a non-Git project;
2. establishes the configured green baseline;
3. applies only declared operations in the shadow;
4. reparses changed files and checks output hashes;
5. compares byte-derived declaration surfaces;
6. builds and tests through SwiftPM or structured custom commands;
7. compares normalized compiler diagnostics;
8. compares public SwiftPM symbol graphs while ignoring source locations, or
   compares configured API-command output;
9. requires an external semantic-reference fingerprint when imports differ;
10. reruns SwiftAssist when required;
11. checks the complete workspace diff and replans to prove idempotence;
12. revalidates real-workspace hashes; and
13. publishes atomic file replacements under a persistent rollback journal.

Shadow overlays omit project metadata and regenerable dependency/build caches:
`.git`, `.build`, `.build-fresh`, `.audit-build`, `.swiftpm`, `DerivedData`,
`Carthage`, `Pods`, and `node_modules`. Source and other working-tree content,
including dirty and untracked files, remains part of the shadow snapshot.

The proof bundle records selected families, approvals and provenance, tool and
operating-system versions, command argv, output hashes, durations, checks,
skipped dimensions, before/after source snapshots, applied operation IDs, and
final status.

Custom verification is argv-based and never interpreted as a shell string:

```yaml
schema: 2
recomposition:
  verification:
    commands:
      - name: semantic-reference
        executable: Scripts/semantic-reference
        arguments:
          - --format
          - json
        workingDirectory: .
        timeoutSeconds: 900
```

The command receives `STRICTSWIFT_RECOMPOSITION_WORKSPACE` and
`STRICTSWIFT_RECOMPOSITION_PHASE` (`baseline` or `post-recomposition`) in its
environment.

## Configuration

```yaml
schema: 2
recomposition:
  inference: owner-and-name
  minimumFragments: 3
  maximumOutputLines: 1000
  rewriteLayoutComments: recognized-only
  protectedPaths:
    - Sources/Generated/**
  protectedSymbols:
    - CloudKitExecutor
  families:
    - id: task-menu-presentation
      target: TaskMan
      owner: WorkspaceTaskMenuPresentation
      destination: Sources/Workspace/WorkspaceTaskMenuPresentation.swift
      include:
        - Sources/Workspace/WorkspaceTaskMenuPresentation*.swift
      exclude:
        - Sources/Workspace/WorkspaceTaskMenuPresentation+Platform.swift
      policy: approved
  verification:
    requireBuild: true
    requireTests: true
    requireAPIStability: true
    requireStrictSwift: true
    allowMissingTests: false
```

Family policies are:

- `approved`: project-authored grouping eligible for normal planning;
- `protected`: never produce operations; and
- `enforce`: additionally emit deterministic `file-family-drift` findings
  while the configured family remains split.

Explicit configuration overrides inference, but cannot override path
containment, authoritative membership, mechanical safety, stale hashes, or
verification failures. A missing destination can be created only for an
explicit family when the project system can attest prospective source-root
membership; literal SwiftPM source roots are supported today. Existing
destinations may also use authoritative plugin/CLI or validated project
membership. A configured target name by itself is not membership proof.

Literal SwiftPM target descriptions are resolved without invoking the
compiler. Default target directories and literal custom `path`, `sources`, and
`exclude` values are authoritative. Dynamic or overlapping descriptions
abstain. SwiftPM and Xcode build-tool invocations supply exact target
membership. Filesystem-synchronized Xcode groups need no project-file
mutation; legacy explicit-membership `.pbxproj` files remain plan-only until a
structured project adapter is available and are never edited as text.

## Rules and build plugins

`file-fragmentation` is an enabled-by-default advisory project rule. Its agent
finding includes a typed recomposition packet and can never gate CI.

`file-family-drift` is deterministic and gateable only for top-level
recomposition families whose policy is `enforce`.

SwiftPM and Xcode build-tool plugin runs may report these findings. They never
invoke `recompose apply` or mutate source during a build.

The ordinary `fix` command remains a separate single-file system with the
SwiftAssist v3 automatic allowlist unchanged and empty.
