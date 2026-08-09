# StrictSwift schema-v2 rule migration

Schema v2 is an intentional compatibility break. StrictSwift rejects v1 configuration, baselines, caches, and report schemas. Replace old rule IDs using this table; retired rules have no replacement.

| Previous rule ID | Schema-v2 rule ID | Disposition |
| --- | --- | --- |
| `actor-reentrancy-issue` | `actor-reentrancy-issue` | Unchanged; advisory |
| `actor_isolation` | `actor-isolation` | Renamed |
| `annotation-aware-allocation` | `repeated-allocation` | Consolidated |
| `arc_churn` | `arc-churn` | Renamed |
| `architectural_health` | — | Retired |
| `assertion_coverage` | `assertion-coverage` | Renamed |
| `async_test_timeout` | `async-test-timeout` | Renamed |
| `circular_dependency` | `circular-dependency` | Consolidated; requires explicit source-module mappings |
| `circular_dependency_graph` | `circular-dependency` | Consolidated; requires explicit source-module mappings |
| `combine_retain_cycle` | `combine-retain-cycle` | Renamed |
| `concealed-error` | `concealed-error` | Unchanged; advisory |
| `container-in-loop` | `container-in-loop` | Unchanged; advisory |
| `copy-on-write` | `copy-on-write` | Unchanged; advisory |
| `coupling_metrics` | `coupling-metrics` | Renamed |
| `critical-section-await` | `critical-section-await` | Unchanged; compiler-backed gate |
| `cyclomatic_complexity` | `cyclomatic-complexity` | Renamed; now an exact per-callable metric only |
| `data_race` | `data-race` | Renamed |
| `dead-code` | `dead-code` | Unchanged; advisory |
| `deprecated-api` | `deprecated-api` | Unchanged; compiler-backed gate that abstains without compiler evidence |
| `deterministic-code` | `deterministic-code` | Rewritten as test-only nondeterminism advice |
| `dynamic-cast` | `dynamic-cast` | Unchanged; advisory |
| `enhanced_god_class` | `god-class` | Consolidated |
| `enhanced_layered_dependencies` | `layered-dependencies` | Consolidated; rewritten as explicit configured layer policy |
| `escaping_reference` | `escaping-reference` | Renamed |
| `exclusive_access` | `exclusive-access` | Renamed; compiler evidence only, with the former syntax-heuristic options removed |
| `fatal_error` | `fatal-error` | Renamed |
| `fire-and-forget-task` | `fire-and-forget-task` | Unchanged; advisory |
| `flaky_test_pattern` | `flaky-test-pattern` | Renamed |
| `force-cast` | `force-cast` | Unchanged |
| `force_try` | `force-try` | Renamed |
| `force_unwrap` | `force-unwrap` | Renamed |
| `foundation-in-core` | `foundation-in-core` | Rewritten as explicit configured policy |
| `function_length` | `function-length` | Renamed; now exact physical callable span only |
| `global_state` | `global-state` | Renamed |
| `god_class` | `god-class` | Consolidated |
| `god_class_enhanced` | `god-class` | Consolidated |
| `hardcoded_secrets` | `hardcoded-secrets` | Renamed; advisory |
| `hot_path_validation` | `hot-path-validation` | Renamed; advisory |
| `import_direction` | `import-direction` | Renamed and restricted to explicit configured policy |
| `insecure_crypto` | `insecure-crypto` | Renamed; requires semantic declaration resolution |
| `large-value-type` | `large-value-type` | Unchanged; advisory |
| `large_struct_copy` | `large-value-type` | Consolidated |
| `layered_dependencies` | `layered-dependencies` | Consolidated; rewritten as explicit configured layer policy |
| `main-thread-ui` | `main-thread-ui` | Unchanged; compiler-backed gate |
| `mainactor_blocking` | `main-actor-blocking` | Renamed |
| `module_boundary` | `module-boundary` | Renamed; rewritten as explicit configured module policy |
| `mutable_static` | `mutable-static` | Renamed |
| `nesting_depth` | `nesting-depth` | Renamed; now exact per-callable control-flow nesting only |
| `non_sendable_capture` | `non-sendable-capture` | Consolidated |
| `non_sendable_capture_graph` | `non-sendable-capture` | Consolidated |
| `notification_observer` | — | Retired |
| `optional-chaining-depth` | `optional-chaining-depth` | Unchanged; rewritten as exact syntax-node counting |
| `print_in_production` | `print-in-production` | Renamed |
| `protocol-existential` | `protocol-existential` | Unchanged; advisory |
| `regex_compilation_in_loop` | `regex-compilation-in-loop` | Renamed |
| `repeated_allocation` | `repeated-allocation` | Renamed and consolidated |
| `resource_leak` | `resource-leak` | Renamed; advisory |
| `sensitive_logging` | `sensitive-logging` | Renamed; advisory |
| `sql_injection_pattern` | `sql-injection-pattern` | Renamed; advisory |
| `string_concatenation_loop` | `string-concatenation-loop` | Renamed; advisory |
| `swallowed_error` | `swallowed-error` | Renamed; advisory |
| `swiftui-stateobject-init` | — | Retired |
| `swiftui-view-body-complexity` | `swiftui-view-body-complexity` | Unchanged; advisory |
| `task-detached` | `task-detached` | Unchanged; advisory |
| `test_isolation` | `test-isolation` | Renamed; advisory |
| `try-optional-usage` | `try-optional-usage` | Unchanged; advisory |
| `unimplemented-code` | `unimplemented-code` | Unchanged |
| `unowned-capture` | `unowned-capture` | Unchanged; advisory |
| `unowned_async` | `unowned-async` | Renamed; advisory |
| `unsafe-documentation` | `unsafe-documentation` | Unchanged |
| `unstructured_task` | `unstructured-task` | Renamed; advisory |
| `versioned-type` | — | Retired |
| `weak-self-capture` | `weak-self-capture` | Unchanged; advisory |
| `weak_delegate` | `weak-delegate` | Renamed; advisory |

The registry emitted by `strictswift rules` is the source of truth for v2 identifiers, evidence tiers, capabilities, defaults, options, and fix policies.
