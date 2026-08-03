# SA-SCENARIO-02 — Add an enum case and expose switch consequences

Status: implemented. Backing recipe: `add-enum-case@1`.

The product request is to add one exact case to one exact enum. SwiftAssist may
write the declaration when switch uncertainty has an explicit review policy.
It reports syntax-derived default-less switches as manual extension points and
does not invent branch behavior, UI labels, filtering rules, or persistence raw
values.

The variants prove successful bounded addition, decisions-required without a
switch policy, explicit blocking, an idempotent exact existing case, and failed
shadow verification when an affected exhaustive switch is deliberately left
incomplete. Associated-value syntax is validated as one declaration and exact
case shape is rechecked by the recipe verifier.

Normative contract: [SA-SCENARIO-02](../../../swiftassist-executable-scenario-library-proposal-v0.1.md#sa-scenario-02--add-an-enum-case-and-expose-switch-consequences).
