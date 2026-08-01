# CLAUDE.md

SwiftAssist is the v3 successor to StrictSwift. Use [AGENTS.md](AGENTS.md) as
the canonical repository instruction file; it documents the current analyser,
workspace-intelligence, transformation, verification, rebrand-compatibility and
validation contracts.

Do not infer source-write authority from a finding. Use `swiftassist inspect`
for bounded evidence-labelled context, `swiftassist transform plan` for
read-only planning, and only an explicitly approved `swiftassist transform
apply` for transactional mutation. The build plugin remains read-only.
