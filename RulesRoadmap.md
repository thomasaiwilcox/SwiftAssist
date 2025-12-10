# Rules Roadmap

This document provides a comprehensive reference of all implemented rules in StrictSwift, organized by development phase and implementation status.

## Overview

**Total Rules: 73** (100% implemented)
- **Safety**: 15 rules
- **Concurrency**: 13 rules  
- **Memory**: 6 rules
- **Architecture**: 16 rules
- **Complexity**: 5 rules
- **Performance**: 12 rules
- **Security**: 4 rules
- **Testing**: 4 rules

**Auto-fix Support**: 14 rules offer automatic fixes with configurable confidence levels

---

## Complete Rule Reference

| Rule ID | Name | Category | Autofix | Phase | Status |
|---------|------|----------|---------|-------|--------|
| `force_unwrap` | Force Unwrap Detection | Safety | ✅ Safe | 1 | ✅ |
| `force_try` | Force Try Detection | Safety | ✅ Safe | 1 | ✅ |
| `force-cast` | Force Cast Detection | Safety | ✅ Safe | 7 | ✅ |
| `fatal_error` | Fatal Error Detection | Safety | ❌ | 2 | ✅ |
| `swallowed_error` | Swallowed Error Detection | Safety | ✅ Safe | 2 | ✅ |
| `concealed-error` | Concealed Error Detection | Safety | ❌ | 9 | ✅ |
| `try-optional-usage` | Try-Optional Usage Warning | Safety | ❌ | 6 | ✅ |
| `mutable_static` | Mutable Static State Detection | Safety | ❌ | 3 | ✅ |
| `resource_leak` | Resource Leak Detection | Safety | ✅ Safe | 3 | ✅ |
| `print_in_production` | Print Statement Detection | Safety | ✅ Safe | 3 | ✅ |
| `unimplemented-code` | Unimplemented Code Detection | Safety | ❌ | 7 | ✅ |
| `deprecated-api` | Deprecated API Usage | Safety | ❌ | 8 | ✅ |
| `unsafe-documentation` | Unsafe Code Documentation | Safety | ❌ | 7 | ✅ |
| `unowned-capture` | Unowned Capture Detection | Safety | ❌ | 6 | ✅ |
| `dynamic-cast` | Dynamic Cast Warning | Safety | ❌ | 6 | ✅ |
| `data_race` | Data Race Detection | Concurrency | ❌ | 1 | ✅ |
| `non_sendable_capture` | Non-Sendable Capture Detection | Concurrency | ❌ | 2 | ✅ |
| `non_sendable_capture_graph` | Non-Sendable Capture (Graph Analysis) | Concurrency | ❌ | 5 | ✅ |
| `actor_isolation` | Actor Isolation Violation Detection | Concurrency | ❌ | 2 | ✅ |
| `mainactor_blocking` | MainActor Blocking Detection | Concurrency | ❌ | 3 | ✅ |
| `main-thread-ui` | Main Thread UI Update Enforcement | Concurrency | ❌ | 6 | ✅ |
| `unstructured_task` | Unstructured Task Warning | Concurrency | ❌ | 3 | ✅ |
| `task-detached` | Task.detached Usage Warning | Concurrency | ❌ | 6 | ✅ |
| `fire-and-forget-task` | Fire-and-Forget Task Detection | Concurrency | ✅ Safe | 8 | ✅ |
| `unowned_async` | Unowned Reference in Async Context | Concurrency | ✅ Suggested | 4 | ✅ |
| `actor-reentrancy-issue` | Actor Reentrancy Issue Detection | Concurrency | ✅ Suggested | 9 | ✅ |
| `critical-section-await` | Critical Section Await Detection | Concurrency | ❌ | 6 | ✅ |
| `weak_delegate` | Weak Delegate Enforcement | Memory | ✅ Safe | 2 | ✅ |
| `weak-self-capture` | Weak Self Capture Enforcement | Memory | ✅ Safe | 8 | ✅ |
| `escaping_reference` | Escaping Reference Detection | Memory | ❌ | 2 | ✅ |
| `exclusive_access` | Exclusive Access Violation Detection | Memory | ❌ | 3 | ✅ |
| `notification_observer` | Notification Observer Leak Detection | Memory | ❌ | 3 | ✅ |
| `combine_retain_cycle` | Combine Retain Cycle Detection | Memory | ✅ Safe | 4 | ✅ |
| `god_class` | God Class Detection | Architecture | ❌ | 1 | ✅ |
| `enhanced_god_class` | Enhanced God Class Detection | Architecture | ❌ | 5 | ✅ |
| `god_class_enhanced` | Advanced God Class Detection | Architecture | ❌ | 5 | ✅ |
| `circular_dependency` | Circular Dependency Detection | Architecture | ❌ | 2 | ✅ |
| `circular_dependency_graph` | Circular Dependency (Graph Analysis) | Architecture | ❌ | 5 | ✅ |
| `layered_dependencies` | Layered Dependencies Enforcement | Architecture | ❌ | 3 | ✅ |
| `enhanced_layered_dependencies` | Enhanced Layered Dependencies | Architecture | ❌ | 5 | ✅ |
| `module_boundary` | Module Boundary Enforcement | Architecture | ❌ | 3 | ✅ |
| `global_state` | Global State Detection | Architecture | ❌ | 3 | ✅ |
| `dead-code` | Dead Code Detection | Architecture | ✅ Suggested | 5 | ✅ |
| `coupling_metrics` | Coupling Metrics Analysis | Architecture | ❌ | 4 | ✅ |
| `architectural_health` | Architectural Health Score | Architecture | ❌ | 5 | ✅ |
| `import_direction` | Import Direction Validation | Architecture | ❌ | 6 | ✅ |
| `foundation-in-core` | Foundation in Core Detection | Architecture | ❌ | 6 | ✅ |
| `versioned-type` | Public API Versioning | Architecture | ❌ | 6 | ✅ |
| `swiftui-stateobject-init` | SwiftUI StateObject Access Control | Architecture | ❌ | 10 | ✅ |
| `cyclomatic_complexity` | Cyclomatic Complexity Analysis | Complexity | ❌ | 1 | ✅ |
| `nesting_depth` | Nesting Depth Analysis | Complexity | ❌ | 2 | ✅ |
| `function_length` | Function Length Analysis | Complexity | ❌ | 2 | ✅ |
| `optional-chaining-depth` | Optional Chaining Depth Analysis | Complexity | ❌ | 9 | ✅ |
| `swiftui-view-body-complexity` | SwiftUI View Body Complexity | Complexity | ❌ | 10 | ✅ |
| `repeated_allocation` | Repeated Allocation Detection | Performance | ❌ | 3 | ✅ |
| `large_struct_copy` | Large Struct Copy Detection | Performance | ❌ | 3 | ✅ |
| `large-value-type` | Large Value Type Detection | Performance | ❌ | 6 | ✅ |
| `regex_compilation_in_loop` | Regex Compilation in Loop Detection | Performance | ❌ | 3 | ✅ |
| `string_concatenation_loop` | String Concatenation in Loop | Performance | ✅ Safe | 3 | ✅ |
| `arc_churn` | ARC Churn Detection | Performance | ❌ | 4 | ✅ |
| `annotation-aware-allocation` | Annotation-Aware Allocation Tracking | Performance | ❌ | 5 | ✅ |
| `container-in-loop` | Container Creation in Loop | Performance | ❌ | 6 | ✅ |
| `copy-on-write` | Copy-on-Write Semantics Validation | Performance | ❌ | 6 | ✅ |
| `deterministic-code` | Non-Deterministic Code Detection | Performance | ❌ | 7 | ✅ |
| `protocol-existential` | Protocol Existential Detection | Performance | ❌ | 7 | ✅ |
| `hardcoded_secrets` | Hardcoded Secrets Detection | Security | ❌ | 3 | ✅ |
| `sql_injection_pattern` | SQL Injection Pattern Detection | Security | ❌ | 3 | ✅ |
| `insecure_crypto` | Insecure Crypto Detection | Security | ❌ | 3 | ✅ |
| `sensitive_logging` | Sensitive Data Logging Detection | Security | ❌ | 3 | ✅ |
| `async_test_timeout` | Async Test Timeout Enforcement | Testing | ❌ | 4 | ✅ |
| `flaky_test_pattern` | Flaky Test Pattern Detection | Testing | ❌ | 4 | ✅ |
| `test_isolation` | Test Isolation Validation | Testing | ❌ | 4 | ✅ |
| `assertion_coverage` | Test Assertion Coverage | Testing | ❌ | 5 | ✅ |

---

## Rules by Phase

### Phase 1: Foundation (6 rules)
Core safety and architectural rules to establish the foundation.

- `force_unwrap` - Safety
- `force_try` - Safety
- `data_race` - Concurrency
- `god_class` - Architecture
- `cyclomatic_complexity` - Complexity

**Status**: ✅ Complete | **Tests**: 780+

### Phase 2: Core Safety (7 rules)
Essential memory and concurrency safety rules.

- `swallowed_error` - Safety
- `fatal_error` - Safety
- `weak_delegate` - Memory
- `escaping_reference` - Memory
- `non_sendable_capture` - Concurrency
- `actor_isolation` - Concurrency
- `circular_dependency` - Architecture
- `nesting_depth` - Complexity
- `function_length` - Complexity

**Status**: ✅ Complete | **Tests**: 780+

### Phase 3: Production Readiness (13 rules)
Security, performance, and additional safety rules.

- `mutable_static` - Safety
- `resource_leak` - Safety (autofix: ✅)
- `print_in_production` - Safety (autofix: ✅)
- `mainactor_blocking` - Concurrency
- `unstructured_task` - Concurrency
- `exclusive_access` - Memory
- `notification_observer` - Memory
- `layered_dependencies` - Architecture
- `module_boundary` - Architecture
- `global_state` - Architecture
- `repeated_allocation` - Performance
- `large_struct_copy` - Performance
- `regex_compilation_in_loop` - Performance
- `string_concatenation_loop` - Performance (autofix: ✅)
- `hardcoded_secrets` - Security
- `sql_injection_pattern` - Security
- `insecure_crypto` - Security
- `sensitive_logging` - Security

**Status**: ✅ Complete | **Tests**: 780+

### Phase 4: Advanced Analysis (5 rules)
Testing and advanced concurrency rules.

- `unowned_async` - Concurrency (autofix: ✅)
- `combine_retain_cycle` - Memory (autofix: ✅)
- `coupling_metrics` - Architecture
- `arc_churn` - Performance
- `async_test_timeout` - Testing
- `flaky_test_pattern` - Testing
- `test_isolation` - Testing

**Status**: ✅ Complete | **Tests**: 780+

### Phase 5: Cross-File Analysis (7 rules)
Graph-based dependency and architectural analysis.

- `non_sendable_capture_graph` - Concurrency
- `circular_dependency_graph` - Architecture
- `enhanced_god_class` - Architecture
- `god_class_enhanced` - Architecture
- `enhanced_layered_dependencies` - Architecture
- `dead-code` - Architecture (autofix: ✅)
- `annotation-aware-allocation` - Performance
- `architectural_health` - Architecture
- `assertion_coverage` - Testing

**Status**: ✅ Complete | **Tests**: 780+

### Phase 6: Comprehensive Coverage (10 rules)
Additional safety, concurrency, and architecture rules.

- `try-optional-usage` - Safety
- `unowned-capture` - Safety
- `dynamic-cast` - Safety
- `main-thread-ui` - Concurrency
- `task-detached` - Concurrency
- `critical-section-await` - Concurrency
- `import_direction` - Architecture
- `foundation-in-core` - Architecture
- `versioned-type` - Architecture
- `large-value-type` - Performance
- `container-in-loop` - Performance
- `copy-on-write` - Performance

**Status**: ✅ Complete | **Tests**: 780+

### Phase 7: Universal Swift Rules (5 rules)
Rules applicable to all Swift projects.

- `unsafe-documentation` - Safety
- `unimplemented-code` - Safety
- `force-cast` - Safety (autofix: ✅)
- `deterministic-code` - Performance
- `protocol-existential` - Performance

**Status**: ✅ Complete | **Tests**: 780+

### Phase 8: High-Value Safety (3 rules)
High-impact safety rules with autofixes.

- `weak-self-capture` - Memory (autofix: ✅)
- `fire-and-forget-task` - Concurrency (autofix: ✅)
- `deprecated-api` - Safety

**Status**: ✅ Complete | **Tests**: 780+

### Phase 9: Advanced Safety & Concurrency (2 rules)
Complex safety and concurrency patterns.

- `concealed-error` - Safety
- `actor-reentrancy-issue` - Concurrency (autofix: ✅)
- `optional-chaining-depth` - Complexity

**Status**: ✅ Complete | **Tests**: 787

### Phase 10: SwiftUI & Production Readiness (2 rules)
SwiftUI-specific rules and final polish.

- `swiftui-stateobject-init` - Architecture
- `swiftui-view-body-complexity` - Complexity

**Autofixes Enhanced**: 4 rules from Phases 7-9 enhanced with autofixes
- `force-cast` - Safe confidence
- `weak-self-capture` - Safe confidence  
- `fire-and-forget-task` - Safe confidence
- `actor-reentrancy-issue` - Suggested confidence

**Status**: ✅ Complete | **Tests**: 787 (100% pass rate)

---

## Auto-fix Enabled Rules

14 rules offer automatic fixes with configurable confidence levels:

### Safe Confidence (9 rules)
High-confidence fixes that are almost always correct.

1. `force_unwrap` - Converts `value!` to `value ?? defaultValue` or optional binding
2. `force_try` - Converts `try!` to `try?` or proper error handling
3. `force-cast` - Converts `as!` to `as? ?? <#default#>`
4. `swallowed_error` - Adds proper error handling to `try?` usage
5. `resource_leak` - Adds resource cleanup in defer blocks
6. `print_in_production` - Replaces `print()` with logging APIs
7. `string_concatenation_loop` - Uses `joined()` instead of `+=`
8. `weak_delegate` - Adds `weak` modifier to delegate properties
9. `weak-self-capture` - Inserts `[weak self]` in closure capture lists
10. `fire-and-forget-task` - Wraps Task with `let _ =` to acknowledge intent
11. `combine_retain_cycle` - Adds `[weak self]` to Combine operators

### Suggested Confidence (3 rules)
Medium-confidence fixes that may need manual review.

1. `unowned_async` - Converts `unowned` to `weak` in async contexts
2. `actor-reentrancy-issue` - Extracts properties to local variables before await
3. `dead-code` - Removes unused code (may have false positives)

### Configuration Example

```yaml
rules:
  force-cast:
    enabled: true
    autofixConfidence: safe  # safe, suggested, or experimental
  
  actor-reentrancy-issue:
    enabled: true
    autofixConfidence: suggested  # Requires manual verification
  
  dead-code:
    enabled: true
    autofixConfidence: suggested  # Review before applying
```

---

## Rules by Category

### Safety (15 rules, 7 with autofix)
Focus on preventing runtime crashes and unsafe operations.

**High Priority**:
- `force_unwrap` ✅ - Force unwrap detection
- `force_try` ✅ - Force try detection
- `force-cast` ✅ - Force cast detection
- `fatal_error` - fatalError usage
- `swallowed_error` ✅ - Silent error suppression
- `resource_leak` ✅ - Resource leak detection
- `print_in_production` ✅ - Print statement detection

**Medium Priority**:
- `concealed-error` - Improperly handled errors
- `try-optional-usage` - try? misuse
- `mutable_static` - Mutable global state
- `unimplemented-code` - Placeholder code
- `deprecated-api` - Deprecated API usage
- `unsafe-documentation` - Unsafe code markers
- `unowned-capture` - Unsafe unowned captures
- `dynamic-cast` - Dynamic casting patterns

### Concurrency (13 rules, 3 with autofix)
Swift 6 concurrency safety and best practices.

**High Priority**:
- `data_race` - Data race detection
- `non_sendable_capture` - Sendable violations
- `actor_isolation` - Actor isolation breaches
- `actor-reentrancy-issue` ✅ - Actor reentrancy bugs
- `fire-and-forget-task` ✅ - Unhandled Task errors

**Medium Priority**:
- `mainactor_blocking` - MainActor blocking
- `main-thread-ui` - UI thread safety
- `unstructured_task` - Unstructured concurrency
- `task-detached` - Task.detached usage
- `unowned_async` ✅ - Async unowned references
- `critical-section-await` - Deadlock risks
- `non_sendable_capture_graph` - Advanced Sendable analysis

### Memory (6 rules, 3 with autofix)
Memory management and retain cycle prevention.

**High Priority**:
- `weak_delegate` ✅ - Delegate retain cycles
- `weak-self-capture` ✅ - Closure retain cycles
- `combine_retain_cycle` ✅ - Combine retain cycles
- `escaping_reference` - Escaping strong references

**Medium Priority**:
- `exclusive_access` - Exclusive access violations
- `notification_observer` - Observer leaks

### Architecture (16 rules, 1 with autofix)
Clean architecture and maintainability.

**High Priority**:
- `god_class` - God class detection
- `circular_dependency` - Circular dependencies
- `layered_dependencies` - Layer violations
- `dead-code` ✅ - Unused code

**Medium Priority**:
- `module_boundary` - Module encapsulation
- `global_state` - Global state usage
- `coupling_metrics` - Coupling analysis
- `architectural_health` - Health scoring
- `enhanced_god_class` - Enhanced god class detection
- `god_class_enhanced` - Advanced god class detection
- `circular_dependency_graph` - Graph-based cycle detection
- `enhanced_layered_dependencies` - Enhanced layer validation
- `import_direction` - Import direction validation
- `foundation-in-core` - Foundation in core detection
- `versioned-type` - API versioning
- `swiftui-stateobject-init` - SwiftUI state management

### Complexity (5 rules)
Code readability and maintainability metrics.

- `cyclomatic_complexity` - Branch complexity
- `nesting_depth` - Nesting depth
- `function_length` - Function length
- `optional-chaining-depth` - Optional chaining complexity
- `swiftui-view-body-complexity` - SwiftUI view complexity

### Performance (12 rules, 1 with autofix)
Performance optimization and efficiency.

**High Priority**:
- `repeated_allocation` - Repeated allocations
- `string_concatenation_loop` ✅ - Inefficient string building
- `regex_compilation_in_loop` - Regex compilation overhead
- `arc_churn` - ARC overhead

**Medium Priority**:
- `large_struct_copy` - Large value copies
- `large-value-type` - Large value types
- `annotation-aware-allocation` - Allocation tracking
- `container-in-loop` - Container creation overhead
- `copy-on-write` - CoW semantics
- `deterministic-code` - Non-deterministic patterns
- `protocol-existential` - Protocol existential overhead

### Security (4 rules)
Security vulnerability detection.

- `hardcoded_secrets` - Hardcoded credentials
- `sql_injection_pattern` - SQL injection risks
- `insecure_crypto` - Weak cryptography
- `sensitive_logging` - Sensitive data exposure

### Testing (4 rules)
Test quality and reliability.

- `async_test_timeout` - Async test timeouts
- `flaky_test_pattern` - Flaky test detection
- `test_isolation` - Test isolation
- `assertion_coverage` - Assertion coverage

---

## Configuration Profiles

StrictSwift provides 4 built-in profiles with different severity mappings:

### critical-core
Strictest profile for core libraries and frameworks.

- Safety rules: **error**
- Concurrency rules: **error**
- Memory rules: **error**
- Architecture rules: **warning**
- Complexity rules: **warning**
- Performance rules: **info**
- Security rules: **error**
- Testing rules: **warning**

### server-default
Balanced profile for server-side Swift (recommended default).

- Safety rules: **error**
- Concurrency rules: **error**
- Memory rules: **error**
- Architecture rules: **warning**
- Complexity rules: **warning**
- Performance rules: **warning**
- Security rules: **error**
- Testing rules: **warning**

### library-strict
API stability focus for public Swift packages.

- Safety rules: **error**
- Concurrency rules: **error**
- Memory rules: **error**
- Architecture rules: **error**
- Complexity rules: **warning**
- Performance rules: **warning**
- Security rules: **error**
- Testing rules: **warning**

### app-relaxed
Lighter checks for rapid UI development.

- Safety rules: **warning**
- Concurrency rules: **warning**
- Memory rules: **warning**
- Architecture rules: **info**
- Complexity rules: **info**
- Performance rules: **info**
- Security rules: **error**
- Testing rules: **info**

---

## Future Considerations

While all currently planned rules are implemented, potential future enhancements include:

### Deep Concurrency Analysis
- **False Sharing Detection** - Cache line contention analysis
- **Lock Inversion Detection** - Deadlock pattern analysis
- **Task Priority Inversion** - Priority inversion detection

### Advanced Patterns
- **Cognitive Complexity** - Mental effort measurement beyond cyclomatic
- **Interface/Implementation Drift** - Contract violation detection
- **Invariant Violation** - Class invariant breach detection

### Domain-Driven Design
- **Bounded Context Leaks** - DDD boundary enforcement
- **Ubiquitous Language** - Domain terminology compliance
- **Aggregate Root Violations** - DDD entity access patterns

### Memory Analysis
- **Temporal Memory Safety** - Use-after-free detection
- **Spatial Memory Safety** - Buffer overflow detection
- **Memory Leak Patterns** - Advanced leak detection

---

## Statistics

**Development Timeline**: 10 Phases  
**Total Rules**: 73 (100% implemented)  
**Auto-fix Rules**: 14 (19% of total)  
**Test Coverage**: 787 tests (100% pass rate)  
**Categories**: 8  
**Configuration Profiles**: 4

**Rule Distribution**:
- Architecture: 22% (16 rules)
- Safety: 21% (15 rules)
- Concurrency: 18% (13 rules)
- Performance: 16% (12 rules)
- Memory: 8% (6 rules)
- Complexity: 7% (5 rules)
- Security: 5% (4 rules)
- Testing: 5% (4 rules)

---

## Using This Reference

### Finding Rules

1. **By Name**: Use the Complete Rule Reference table
2. **By Category**: See Rules by Category section
3. **By Phase**: See Rules by Phase section
4. **With Autofix**: See Auto-fix Enabled Rules section

### Getting Rule Details

```bash
strictswift explain <rule-id>
```

### Configuring Rules

See [Documentation/Configuration.md](Documentation/Configuration.md) for detailed configuration options.

### Integration

See [Documentation/Integration.md](Documentation/Integration.md) for CI/CD and IDE setup.

---

**Last Updated**: Phase 10 Complete (December 2025)  
**Version**: v0.1.0 Beta
