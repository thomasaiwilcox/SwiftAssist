# GitHub Copilot instructions for SwiftAssist v3

SwiftAssist combines an evidence-tiered analyser with read-only repository
intelligence and an explicitly authorised deterministic Transformation Engine.
Follow [AGENTS.md](../AGENTS.md) as the canonical repository contract.

Use `swiftassist check --format agent` for findings and inspect `evidence`,
`provenance`, `gateable`, capabilities and skipped rules. Advisory findings do
not gate. Missing semantic/compiler/index/project evidence causes abstention.

Use `swiftassist inspect ... --format agent` for bounded repository context.
Syntax-derived references and relationships are conservative leads, not proof
of complete semantic identity.

Never treat a finding or `fix` suggestion as transformation authority. For
multi-file or generated work, create a schema-1 intent, run `swiftassist
transform plan`, resolve its typed decisions, and require every stable approval
ID before `transform apply`. Do not print or manually copy blob content unless a
specific operation must be inspected.

The SwiftPM/Xcode plugin analyses only and must never mutate source.

Canonical registries:

- [RuleReference.generated.md](../Documentation/RuleReference.generated.md)
- [TransformationReference.generated.md](../Documentation/TransformationReference.generated.md)

Do not copy rule or recipe counts into instructions.
