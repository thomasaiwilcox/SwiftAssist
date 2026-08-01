# SA-SCENARIO-13 — Correct SwiftUI state ownership

Status: executable evidence milestone. Backing recipe: `correct-swiftui-state-ownership@1`.

The registered recipe is read-only and cannot emit operations. The decision packet names source of
truth, creation site, lifetime owner, identity persistence, child mutation
rights, and environmental ownership. Property wrappers are lifecycle contracts,
not interchangeable spellings.

Initial implementation is valuable as read-only context. Mutation additionally
requires admitted SwiftUI shapes, exact identity, preview/runtime fixtures, and
a lifecycle-specific verifier.

Normative contract: [SA-SCENARIO-13](../../../swiftassist-executable-scenario-library-proposal-v0.1.md#sa-scenario-13--correct-swiftui-state-ownership).
