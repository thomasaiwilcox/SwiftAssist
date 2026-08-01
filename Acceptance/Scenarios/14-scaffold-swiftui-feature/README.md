# SA-SCENARIO-14 — Scaffold a cohesive SwiftUI feature slice

Status: implemented bounded v1. Backing recipe: `scaffold-swiftui-feature@1`.

The recipe receives explicit feature metadata, one action, an exact existing
domain command and ownership. It generates a single cohesive view/state-owner
file around an injected async action and does not invent domain behavior.

V1 budgets one file, two concrete types and zero protocols. Its verifier rejects
protocols, service locators, factories and repositories in the generated
surface; build/tests and exact managed regeneration gate publication.

Normative contract: [SA-SCENARIO-14](../../../swiftassist-executable-scenario-library-proposal-v0.1.md#sa-scenario-14--scaffold-a-cohesive-swiftui-feature-slice).
