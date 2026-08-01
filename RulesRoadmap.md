# Rules Roadmap (historical v1 inventory)

This document preserves the pre-v2 inventory. Its counts and completion claims are not the v2 public contract. Use `Documentation/RuleReference.generated.md` for the live executable registry.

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
| `force-unwrap` | Force Unwrap Detection | Safety | ✅ Safe | 1 | ✅ |
| `force-try` | Force Try Detection | Safety | ✅ Safe | 1 | ✅ |
| `force-cast` | Force Cast Detection | Safety | ✅ Safe | 7 | ✅ |
| `fatal-error` | Fatal Error Detection | Safety | ❌ | 2 | ✅ |
| `swallowed-error` | Swallowed Error Detection | Safety | ✅ Safe | 2 | ✅ |
| `concealed-error` | Concealed Error Detection | Safety | ❌ | 9 | ✅ |
| `try-optional-usage` | Try-Optional Usage Warning | Safety | ❌ | 6 | ✅ |
| `mutable-static` | Mutable Static State Detection | Safety | ❌ | 3 | ✅ |
| `resource-leak` | Resource Leak Detection | Safety | ✅ Safe | 3 | ✅ |
| `print-in-production` | Print Statement Detection | Safety | ✅ Safe | 3 | ✅ |
| `unimplemented-code` | Unimplemented Code Detection | Safety | ❌ | 7 | ✅ |
| `deprecated-api` | Deprecated API Usage | Safety | ❌ | 8 | ✅ |
| `unsafe-documentation` | Unsafe Code Documentation | Safety | ❌ | 7 | ✅ |
| `unowned-capture` | Unowned Capture Detection | Safety | ❌ | 6 | ✅ |
| `dynamic-cast` | Dynamic Cast Warning | Safety | ❌ | 6 | ✅ |
| `data-race` | Data Race Detection | Concurrency | ❌ | 1 | ✅ |
| `non-sendable-capture` | Non-Sendable Capture Detection | Concurrency | ❌ | 2 | ✅ |
| `non-sendable-capture` | Non-Sendable Capture (Graph Analysis) | Concurrency | ❌ | 5 | ✅ |
| `actor-isolation` | Actor Isolation Violation Detection | Concurrency | ❌ | 2 | ✅ |
| `main-actor-blocking` | MainActor Blocking Detection | Concurrency | ❌ | 3 | ✅ |
| `main-thread-ui` | Main Thread UI Update Enforcement | Concurrency | ❌ | 6 | ✅ |
| `unstructured-task` | Unstructured Task Warning | Concurrency | ❌ | 3 | ✅ |
| `task-detached` | Task.detached Usage Warning | Concurrency | ❌ | 6 | ✅ |
| `fire-and-forget-task` | Fire-and-Forget Task Detection | Concurrency | ✅ Safe | 8 | ✅ |
| `unowned-async` | Unowned Reference in Async Context | Concurrency | ✅ Suggested | 4 | ✅ |
| `actor-reentrancy-issue` | Actor Reentrancy Issue Detection | Concurrency | ✅ Suggested | 9 | ✅ |
| `critical-section-await` | Critical Section Await Detection | Concurrency | ❌ | 6 | ✅ |
| `weak-delegate` | Weak Delegate Enforcement | Memory | ✅ Safe | 2 | ✅ |
| `weak-self-capture` | Weak Self Capture Enforcement | Memory | ✅ Safe | 8 | ✅ |
| `escaping-reference` | Escaping Reference Detection | Memory | ❌ | 2 | ✅ |
| `exclusive-access` | Exclusive Access Violation Detection | Memory | ❌ | 3 | ✅ |
| `notification-observer` | Notification Observer Leak Detection | Memory | ❌ | 3 | ✅ |
| `combine-retain-cycle` | Combine Retain Cycle Detection | Memory | ✅ Safe | 4 | ✅ |
| `god-class` | God Class Detection | Architecture | ❌ | 1 | ✅ |
| `god-class` | Enhanced God Class Detection | Architecture | ❌ | 5 | ✅ |
| `god-class` | Advanced God Class Detection | Architecture | ❌ | 5 | ✅ |
| `circular-dependency` | Circular Dependency Detection | Architecture | ❌ | 2 | ✅ |
| `circular-dependency` | Circular Dependency (Graph Analysis) | Architecture | ❌ | 5 | ✅ |
| `layered-dependencies` | Layered Dependencies Enforcement | Architecture | ❌ | 3 | ✅ |
| `layered-dependencies` | Enhanced Layered Dependencies | Architecture | ❌ | 5 | ✅ |
| `module-boundary` | Module Boundary Enforcement | Architecture | ❌ | 3 | ✅ |
| `global-state` | Global State Detection | Architecture | ❌ | 3 | ✅ |
| `dead-code` | Dead Code Detection | Architecture | ✅ Suggested | 5 | ✅ |
| `coupling-metrics` | Coupling Metrics Analysis | Architecture | ❌ | 4 | ✅ |
| `architectural-health` | Architectural Health Score | Architecture | ❌ | 5 | ✅ |
| `import-direction` | Import Direction Validation | Architecture | ❌ | 6 | ✅ |
| `foundation-in-core` | Foundation in Core Detection | Architecture | ❌ | 6 | ✅ |
| `versioned-type` | Public API Versioning | Architecture | ❌ | 6 | ✅ |
| `swiftui-stateobject-init` | SwiftUI StateObject Access Control | Architecture | ❌ | 10 | ✅ |
| `cyclomatic-complexity` | Cyclomatic Complexity Analysis | Complexity | ❌ | 1 | ✅ |
| `nesting-depth` | Nesting Depth Analysis | Complexity | ❌ | 2 | ✅ |
| `function-length` | Function Length Analysis | Complexity | ❌ | 2 | ✅ |
| `optional-chaining-depth` | Optional Chaining Depth Analysis | Complexity | ❌ | 9 | ✅ |
| `swiftui-view-body-complexity` | SwiftUI View Body Complexity | Complexity | ❌ | 10 | ✅ |
| `repeated-allocation` | Repeated Allocation Detection | Performance | ❌ | 3 | ✅ |
| `large-struct-copy` | Large Struct Copy Detection | Performance | ❌ | 3 | ✅ |
| `large-value-type` | Large Value Type Detection | Performance | ❌ | 6 | ✅ |
| `regex-compilation-in-loop` | Regex Compilation in Loop Detection | Performance | ❌ | 3 | ✅ |
| `string-concatenation-loop` | String Concatenation in Loop | Performance | ✅ Safe | 3 | ✅ |
| `arc-churn` | ARC Churn Detection | Performance | ❌ | 4 | ✅ |
| `annotation-aware-allocation` | Annotation-Aware Allocation Tracking | Performance | ❌ | 5 | ✅ |
| `container-in-loop` | Container Creation in Loop | Performance | ❌ | 6 | ✅ |
| `copy-on-write` | Copy-on-Write Semantics Validation | Performance | ❌ | 6 | ✅ |
| `deterministic-code` | Non-Deterministic Code Detection | Performance | ❌ | 7 | ✅ |
| `protocol-existential` | Protocol Existential Detection | Performance | ❌ | 7 | ✅ |
| `hardcoded-secrets` | Hardcoded Secrets Detection | Security | ❌ | 3 | ✅ |
| `sql-injection-pattern` | SQL Injection Pattern Detection | Security | ❌ | 3 | ✅ |
| `insecure-crypto` | Insecure Crypto Detection | Security | ❌ | 3 | ✅ |
| `sensitive-logging` | Sensitive Data Logging Detection | Security | ❌ | 3 | ✅ |
| `async-test-timeout` | Async Test Timeout Enforcement | Testing | ❌ | 4 | ✅ |
| `flaky-test-pattern` | Flaky Test Pattern Detection | Testing | ❌ | 4 | ✅ |
| `test-isolation` | Test Isolation Validation | Testing | ❌ | 4 | ✅ |
| `assertion-coverage` | Test Assertion Coverage | Testing | ❌ | 5 | ✅ |

---

## Rules by Phase

### Phase 1: Foundation (6 rules)
Core safety and architectural rules to establish the foundation.

- `force-unwrap` - Safety
- `force-try` - Safety
- `data-race` - Concurrency
- `god-class` - Architecture
- `cyclomatic-complexity` - Complexity

**Status**: ✅ Complete | **Tests**: 780+

### Phase 2: Core Safety (7 rules)
Essential memory and concurrency safety rules.

- `swallowed-error` - Safety
- `fatal-error` - Safety
- `weak-delegate` - Memory
- `escaping-reference` - Memory
- `non-sendable-capture` - Concurrency
- `actor-isolation` - Concurrency
- `circular-dependency` - Architecture
- `nesting-depth` - Complexity
- `function-length` - Complexity

**Status**: ✅ Complete | **Tests**: 780+

### Phase 3: Production Readiness (13 rules)
Security, performance, and additional safety rules.

- `mutable-static` - Safety
- `resource-leak` - Safety (autofix: ✅)
- `print-in-production` - Safety (autofix: ✅)
- `main-actor-blocking` - Concurrency
- `unstructured-task` - Concurrency
- `exclusive-access` - Memory
- `notification-observer` - Memory
- `layered-dependencies` - Architecture
- `module-boundary` - Architecture
- `global-state` - Architecture
- `repeated-allocation` - Performance
- `large-struct-copy` - Performance
- `regex-compilation-in-loop` - Performance
- `string-concatenation-loop` - Performance (autofix: ✅)
- `hardcoded-secrets` - Security
- `sql-injection-pattern` - Security
- `insecure-crypto` - Security
- `sensitive-logging` - Security

**Status**: ✅ Complete | **Tests**: 780+

### Phase 4: Advanced Analysis (5 rules)
Testing and advanced concurrency rules.

- `unowned-async` - Concurrency (autofix: ✅)
- `combine-retain-cycle` - Memory (autofix: ✅)
- `coupling-metrics` - Architecture
- `arc-churn` - Performance
- `async-test-timeout` - Testing
- `flaky-test-pattern` - Testing
- `test-isolation` - Testing

**Status**: ✅ Complete | **Tests**: 780+

### Phase 5: Cross-File Analysis (7 rules)
Graph-based dependency and architectural analysis.

- `non-sendable-capture` - Concurrency
- `circular-dependency` - Architecture
- `god-class` - Architecture
- `god-class` - Architecture
- `layered-dependencies` - Architecture
- `dead-code` - Architecture (autofix: ✅)
- `annotation-aware-allocation` - Performance
- `architectural-health` - Architecture
- `assertion-coverage` - Testing

**Status**: ✅ Complete | **Tests**: 780+

### Phase 6: Comprehensive Coverage (10 rules)
Additional safety, concurrency, and architecture rules.

- `try-optional-usage` - Safety
- `unowned-capture` - Safety
- `dynamic-cast` - Safety
- `main-thread-ui` - Concurrency
- `task-detached` - Concurrency
- `critical-section-await` - Concurrency
- `import-direction` - Architecture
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

1. `force-unwrap` - Converts `value!` to `value ?? defaultValue` or optional binding
2. `force-try` - Converts `try!` to `try?` or proper error handling
3. `force-cast` - Converts `as!` to `as? ?? <#default#>`
4. `swallowed-error` - Adds proper error handling to `try?` usage
5. `resource-leak` - Adds resource cleanup in defer blocks
6. `print-in-production` - Replaces `print()` with logging APIs
7. `string-concatenation-loop` - Uses `joined()` instead of `+=`
8. `weak-delegate` - Adds `weak` modifier to delegate properties
9. `weak-self-capture` - Inserts `[weak self]` in closure capture lists
10. `fire-and-forget-task` - Wraps Task with `let _ =` to acknowledge intent
11. `combine-retain-cycle` - Adds `[weak self]` to Combine operators

### Suggested Confidence (3 rules)
Medium-confidence fixes that may need manual review.

1. `unowned-async` - Converts `unowned` to `weak` in async contexts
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
- `force-unwrap` ✅ - Force unwrap detection
- `force-try` ✅ - Force try detection
- `force-cast` ✅ - Force cast detection
- `fatal-error` - fatalError usage
- `swallowed-error` ✅ - Silent error suppression
- `resource-leak` ✅ - Resource leak detection
- `print-in-production` ✅ - Print statement detection

**Medium Priority**:
- `concealed-error` - Improperly handled errors
- `try-optional-usage` - try? misuse
- `mutable-static` - Mutable global state
- `unimplemented-code` - Placeholder code
- `deprecated-api` - Deprecated API usage
- `unsafe-documentation` - Unsafe code markers
- `unowned-capture` - Unsafe unowned captures
- `dynamic-cast` - Dynamic casting patterns

### Concurrency (13 rules, 3 with autofix)
Swift 6 concurrency safety and best practices.

**High Priority**:
- `data-race` - Data race detection
- `non-sendable-capture` - Sendable violations
- `actor-isolation` - Actor isolation breaches
- `actor-reentrancy-issue` ✅ - Actor reentrancy bugs
- `fire-and-forget-task` ✅ - Unhandled Task errors

**Medium Priority**:
- `main-actor-blocking` - MainActor blocking
- `main-thread-ui` - UI thread safety
- `unstructured-task` - Unstructured concurrency
- `task-detached` - Task.detached usage
- `unowned-async` ✅ - Async unowned references
- `critical-section-await` - Deadlock risks
- `non-sendable-capture` - Advanced Sendable analysis

### Memory (6 rules, 3 with autofix)
Memory management and retain cycle prevention.

**High Priority**:
- `weak-delegate` ✅ - Delegate retain cycles
- `weak-self-capture` ✅ - Closure retain cycles
- `combine-retain-cycle` ✅ - Combine retain cycles
- `escaping-reference` - Escaping strong references

**Medium Priority**:
- `exclusive-access` - Exclusive access violations
- `notification-observer` - Observer leaks

### Architecture (16 rules, 1 with autofix)
Clean architecture and maintainability.

**High Priority**:
- `god-class` - God class detection
- `circular-dependency` - Circular dependencies
- `layered-dependencies` - Layer violations
- `dead-code` ✅ - Unused code

**Medium Priority**:
- `module-boundary` - Module encapsulation
- `global-state` - Global state usage
- `coupling-metrics` - Coupling analysis
- `architectural-health` - Health scoring
- `god-class` - Enhanced god class detection
- `god-class` - Advanced god class detection
- `circular-dependency` - Graph-based cycle detection
- `layered-dependencies` - Enhanced layer validation
- `import-direction` - Import direction validation
- `foundation-in-core` - Foundation in core detection
- `versioned-type` - API versioning
- `swiftui-stateobject-init` - SwiftUI state management

### Complexity (5 rules)
Code readability and maintainability metrics.

- `cyclomatic-complexity` - Branch complexity
- `nesting-depth` - Nesting depth
- `function-length` - Function length
- `optional-chaining-depth` - Optional chaining complexity
- `swiftui-view-body-complexity` - SwiftUI view complexity

### Performance (12 rules, 1 with autofix)
Performance optimization and efficiency.

**High Priority**:
- `repeated-allocation` - Repeated allocations
- `string-concatenation-loop` ✅ - Inefficient string building
- `regex-compilation-in-loop` - Regex compilation overhead
- `arc-churn` - ARC overhead

**Medium Priority**:
- `large-struct-copy` - Large value copies
- `large-value-type` - Large value types
- `annotation-aware-allocation` - Allocation tracking
- `container-in-loop` - Container creation overhead
- `copy-on-write` - CoW semantics
- `deterministic-code` - Non-deterministic patterns
- `protocol-existential` - Protocol existential overhead

### Security (4 rules)
Security vulnerability detection.

- `hardcoded-secrets` - Hardcoded credentials
- `sql-injection-pattern` - SQL injection risks
- `insecure-crypto` - Weak cryptography
- `sensitive-logging` - Sensitive data exposure

### Testing (4 rules)
Test quality and reliability.

- `async-test-timeout` - Async test timeouts
- `flaky-test-pattern` - Flaky test detection
- `test-isolation` - Test isolation
- `assertion-coverage` - Assertion coverage

---

## Configuration Profiles

StrictSwift provides 4 built-in profiles with different severity mappings:

### critical
Strictest profile for core libraries and frameworks.

- Safety rules: **error**
- Concurrency rules: **error**
- Memory rules: **error**
- Architecture rules: **warning**
- Complexity rules: **warning**
- Performance rules: **info**
- Security rules: **error**
- Testing rules: **warning**

### server
Balanced profile for server-side Swift (recommended default).

- Safety rules: **error**
- Concurrency rules: **error**
- Memory rules: **error**
- Architecture rules: **warning**
- Complexity rules: **warning**
- Performance rules: **warning**
- Security rules: **error**
- Testing rules: **warning**

### library
API stability focus for public Swift packages.

- Safety rules: **error**
- Concurrency rules: **error**
- Memory rules: **error**
- Architecture rules: **error**
- Complexity rules: **warning**
- Performance rules: **warning**
- Security rules: **error**
- Testing rules: **warning**

### apple-app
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
