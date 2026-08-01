# SA-SCENARIO-06 — Generate a deterministic state machine

Status: implemented. Backing recipe: `state-machine@1`.

The agent declares states, events, initial state, and every legal transition.
SwiftAssist validates unique names, declared endpoints, unique state/event
pairs, and reachability, then renders a stable managed transition function.
Unlisted pairs deliberately throw `InvalidTransition`; the recipe does not
require every Cartesian pair to be legal.

Variants cover success, unreachable state, duplicate transition, idempotence,
and managed drift. Product side effects remain handwritten extension work.

Normative contract: [SA-SCENARIO-06](../../../swiftassist-executable-scenario-library-proposal-v0.1.md#sa-scenario-06--generate-a-deterministic-state-machine).
