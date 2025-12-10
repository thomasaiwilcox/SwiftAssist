# StrictSwift Configuration Guide

Complete YAML configuration schema reference for StrictSwift analysis.

**Last Updated:** December 2025  
**Version:** 1.0

---

## Table of Contents

- [Quick Start](#quick-start)
- [Configuration File](#configuration-file)
- [Profiles](#profiles)
- [Rules Configuration](#rules-configuration)
- [Advanced Settings](#advanced-settings)
- [Semantic Analysis](#semantic-analysis)
- [Baseline Management](#baseline-management)
- [Path Configuration](#path-configuration)
- [Autofix Configuration](#autofix-configuration)
- [Performance Tuning](#performance-tuning)
- [Complete Schema Reference](#complete-schema-reference)
- [Examples](#examples)

---

## Quick Start

### Minimal Configuration

```yaml
# .strictswift.yml
profile: critical-core
```

This uses the default `critical-core` profile with no customizations.

### Typical Configuration

```yaml
# .strictswift.yml
profile: server-default

include:
  - Sources/
  - Tests/

exclude:
  - Tests/Fixtures/
  - .build/
  - Pods/

rules:
  force_unwrap:
    severity: error
  god_class:
    max_lines: 600
```

---

## Configuration File

### File Location

StrictSwift searches for configuration in this order:

1. `.strictswift.yml` (current directory)
2. `.strictswift.yaml` (current directory)
3. `strictswift.yml` (current directory)
4. `.strictswift.yml` (parent directories, up to home)
5. `~/.strictswift.yml` (home directory)

### File Format

Configuration uses YAML format with the following top-level keys:

```yaml
# Profile selection
profile: critical-core

# Rules configuration
rules:
  # Rule settings here

# Baseline for suppression
baseline:
  enabled: true
  path: .strictswift-baseline.json

# Path inclusion/exclusion
include: []
exclude: []

# Performance settings
maxJobs: 8

# Advanced features
advanced:
  # Advanced settings here

# Semantic analysis
semanticMode: basic
semanticStrict: false
```

---

## Profiles

Profiles provide pre-configured rule sets for different use cases.

### Available Profiles

#### critical-core

**Use Case:** Core business logic, libraries, security-critical code  
**Strictness:** Very High  
**Focus:** Safety, correctness, zero crashes

```yaml
profile: critical-core
```

**Enabled Rules:**
- All safety rules at `error` severity
- All concurrency rules at `error` severity
- All security rules at `error` severity
- Memory management rules at `warning`
- Architectural rules at `warning`
- Complexity rules at `warning`
- Performance rules at `suggestion`
- Testing rules at `warning`

**Typical Violations:** 0-5 per 1000 LOC  
**CI Behavior:** Fail on any error  
**Autofix:** Safe fixes only

---

#### server-default

**Use Case:** Server-side Swift, backend services  
**Strictness:** High  
**Focus:** Reliability, performance, concurrency

```yaml
profile: server-default
```

**Enabled Rules:**
- Safety rules at `error`
- Concurrency rules at `error` (critical for servers)
- Security rules at `error`
- Performance rules at `warning` (important for servers)
- Architectural rules at `warning`
- Memory management rules at `warning`
- Complexity rules at `suggestion`
- Testing rules at `warning`

**Typical Violations:** 5-15 per 1000 LOC  
**CI Behavior:** Fail on error  
**Autofix:** Safe and suggested fixes

---

#### library-strict

**Use Case:** Public libraries, frameworks, SDKs  
**Strictness:** Very High  
**Focus:** API safety, stability, documentation

```yaml
profile: library-strict
```

**Enabled Rules:**
- All safety rules at `error`
- All concurrency rules at `error`
- All security rules at `error`
- Architectural rules at `error` (API design critical)
- Memory management rules at `error`
- Complexity rules at `warning`
- Performance rules at `warning`
- Testing rules at `error` (high test coverage required)
- Documentation rules at `error`

**Typical Violations:** 0-3 per 1000 LOC  
**CI Behavior:** Fail on any violation  
**Autofix:** Safe fixes only, careful review required

---

#### app-relaxed

**Use Case:** Application code, rapid prototyping  
**Strictness:** Medium  
**Focus:** Balance between safety and development speed

```yaml
profile: app-relaxed
```

**Enabled Rules:**
- Critical safety rules at `error` (force unwrap, force cast, force try)
- Concurrency rules at `warning`
- Security rules at `error`
- Memory management rules at `suggestion`
- Architectural rules at `suggestion`
- Complexity rules at `suggestion`
- Performance rules at `suggestion`
- Testing rules at `suggestion`

**Typical Violations:** 20-50 per 1000 LOC  
**CI Behavior:** Fail on error only  
**Autofix:** All confidence levels allowed

---

#### rust-inspired (Beta)

**Use Case:** Experimental maximum safety profile  
**Strictness:** Maximum  
**Focus:** Rust-like safety guarantees

```yaml
profile: rust-inspired
```

**Enabled Rules:**
- All rules at maximum severity
- Strict ownership semantics
- Exhaustive pattern matching required
- Zero unsafe operations
- Complete error handling

**Warning:** This profile is experimental and may produce many violations in existing codebases.

---

### Profile Customization

You can customize any profile:

```yaml
profile: server-default

# Override specific rules
rules:
  force_unwrap:
    severity: error  # Stricter than profile default
  god_class:
    max_lines: 800  # More relaxed than profile default
    enabled: false  # Disable entirely
```

---

## Rules Configuration

### Global Rule Settings

```yaml
rules:
  # Enable/disable all rules
  enabled: true
  
  # Default severity for all rules
  severity: warning  # error, warning, suggestion
  
  # Exclude test files globally
  exclude_test_files: false
```

### Per-Rule Configuration

Each rule can be configured individually:

```yaml
rules:
  rule_name:
    enabled: true/false
    severity: error/warning/suggestion
    exclude_test_files: true/false
    # Rule-specific options
```

### Rule-Specific Options

Different rules support different configuration options:

#### Threshold-Based Rules

```yaml
rules:
  god_class:
    enabled: true
    severity: warning
    max_lines: 500
    max_dependencies: 15
    exclude_protocols: true
    exclude_test_files: true
  
  cyclomatic_complexity:
    enabled: true
    severity: warning
    threshold: 10
    count_guard_statements: false
  
  nesting_depth:
    enabled: true
    severity: warning
    max_depth: 4
  
  function_length:
    enabled: true
    severity: warning
    max_lines: 50
    exclude_comments: true
    exclude_blank_lines: true
  
  optional-chaining-depth:
    enabled: true
    severity: warning
    max_depth: 3
```

#### Pattern-Based Rules

```yaml
rules:
  hardcoded_secrets:
    enabled: true
    severity: error
    patterns:
      - api[_-]?key
      - secret
      - password
      - token
      - bearer
      - client[_-]?id
      - private[_-]?key
    exclude_patterns:
      - test[_-]?key
      - dummy[_-]?token
  
  sql_injection_pattern:
    enabled: true
    severity: error
    check_string_interpolation: true
    safe_methods: [executeParameterized, preparedStatement]
  
  unimplemented-code:
    enabled: true
    severity: warning
    patterns: [TODO, FIXME, XXX, HACK, OPTIMIZE]
    exclude_test_files: true
```

#### Security Rules

```yaml
rules:
  insecure_crypto:
    enabled: true
    severity: error
    banned_algorithms:
      - MD5
      - SHA1
      - DES
      - 3DES
      - RC4
    allow_in_tests: true
  
  sensitive_logging:
    enabled: true
    severity: error
    sensitive_patterns:
      - password
      - token
      - secret
      - ssn
      - social[_-]?security
      - credit[_-]?card
      - api[_-]?key
    redaction_required: true
```

#### Memory Management Rules

```yaml
rules:
  weak_delegate:
    enabled: true
    severity: warning
    autofixConfidence: safe
    delegate_patterns:
      - delegate
      - dataSource
      - handler
      - observer
    require_class_protocol: true
  
  notification_observer:
    enabled: true
    severity: warning
    require_removal: true
    track_notification_center: true
  
  resource_leak:
    enabled: true
    severity: warning
    track_resources:
      - FileHandle
      - Database
      - URLSession
      - DispatchQueue
      - OperationQueue
```

#### Concurrency Rules

```yaml
rules:
  data_race:
    enabled: true
    severity: error
    require_sendable: true
    check_global_state: true
  
  mainactor_blocking:
    enabled: true
    severity: warning
    threshold_ms: 16  # One frame at 60fps
    exclude_ui_lifecycle: false
  
  async_test_timeout:
    enabled: true
    severity: warning
    default_timeout: 5.0
    max_timeout: 30.0
```

#### Architectural Rules

```yaml
rules:
  layered_dependencies:
    enabled: true
    severity: error
    layers:
      - name: UI
        patterns: [Views/, ViewControllers/, UI/]
        depends_on: [Domain, Presentation]
        cannot_depend_on: [Data, Infrastructure]
      
      - name: Domain
        patterns: [Domain/, Models/, UseCases/]
        depends_on: []
        cannot_depend_on: [UI, Data]
      
      - name: Data
        patterns: [Data/, Repositories/, Network/]
        depends_on: [Domain]
        cannot_depend_on: [UI, Presentation]
  
  foundation-in-core:
    enabled: true
    severity: warning
    core_paths:
      - Domain/
      - Core/
      - Models/
    allowed_imports:
      - Swift
      - SwiftUI  # If using SwiftUI in domain
  
  circular_dependency:
    enabled: true
    severity: error
    max_cycle_length: 3
    check_protocols: true
```

#### Testing Rules

```yaml
rules:
  flaky_test_pattern:
    enabled: true
    severity: warning
    detect_patterns:
      - random_values
      - timing_dependencies
      - date_dependencies
      - order_dependencies
  
  test_isolation:
    enabled: true
    severity: warning
    detect_shared_state: true
    detect_singletons: true
  
  assertion_coverage:
    enabled: true
    severity: warning
    min_assertions: 1
    exclude_setup_teardown: true
```

#### Performance Rules

```yaml
rules:
  large-value-type:
    enabled: true
    severity: warning
    max_bytes: 128
    exclude_frozen_structs: false
  
  arc_churn:
    enabled: true
    severity: suggestion
    threshold: 10
    track_hot_paths: true
  
  protocol-existential:
    enabled: true
    severity: suggestion
    suggest_generics: true
```

#### SwiftUI Rules

```yaml
rules:
  swiftui-stateobject-init:
    enabled: true
    severity: warning
    require_private: true
  
  swiftui-view-body-complexity:
    enabled: true
    severity: warning
    max_views: 10
    max_depth: 3
    suggest_extract_views: true
```

---

## Advanced Settings

### Enhanced Rules

```yaml
advanced:
  # Enable graph-based enhanced rules
  useEnhancedRules: true
  
  # Parallel analysis
  parallelAnalysis: true
  
  # Result caching
  cacheResults: true
  cacheDirectory: .strictswift-cache/
  
  # File size limits
  maxFileSizeKB: 100
  skipLargeFiles: true
  
  # Complexity thresholds
  maxFunctionComplexity: 10
  maxNestingDepth: 4
  maxTypeComplexity: 50
```

### Graph-Based Rules

When `useEnhancedRules: true`, these rules become available:

```yaml
rules:
  # Enhanced architectural analysis
  circular_dependency_graph:
    enabled: true
    severity: error
    max_graph_depth: 10
  
  enhanced_god_class:
    enabled: true
    severity: warning
    coupling_threshold: 20
  
  enhanced_layered_dependencies:
    enabled: true
    severity: error
  
  # Enhanced concurrency analysis
  non_sendable_capture_graph:
    enabled: true
    severity: warning
    analyze_closure_graph: true
  
  # Coupling metrics
  coupling_metrics:
    enabled: true
    severity: suggestion
    report_afferent: true
    report_efferent: true
  
  # Health scoring
  architectural_health:
    enabled: true
    severity: suggestion
    min_score: 70
```

### Performance Tuning

```yaml
advanced:
  # Parallel jobs (default: processor count)
  maxJobs: 8
  
  # Memory limits
  maxMemoryMB: 2048
  
  # Timeout per file
  fileTimeoutSeconds: 30
  
  # Incremental analysis
  incrementalAnalysis: true
  
  # Skip unchanged files
  skipUnchanged: true
```

---

## Semantic Analysis

Semantic analysis provides type information for more accurate rule checking.

### Modes

```yaml
# Global semantic mode
semanticMode: basic  # none, basic, full

# Fail if semantic mode can't be satisfied
semanticStrict: false
```

#### none

No semantic analysis. Fastest, but less accurate.

```yaml
semanticMode: none
```

#### basic

Basic type resolution without full compilation.

```yaml
semanticMode: basic
```

**Provides:**
- Type names
- Basic type relationships
- Import resolution

**Good for:** Most rules, reasonable speed

#### full

Complete semantic analysis with full type checking.

```yaml
semanticMode: full
semanticStrict: true
```

**Provides:**
- Full type information
- Protocol conformances
- Generic constraints
- Cross-module references

**Good for:** Dead code detection, architectural analysis  
**Cost:** Slower, requires valid project

### Per-Rule Semantic Modes

Override semantic mode for specific rules:

```yaml
semanticMode: basic  # Global default

perRuleSemanticModes:
  dead-code: full  # Needs full analysis
  circular_dependency_graph: full
  enhanced_god_class: full
  actor_isolation: basic
  data_race: basic

perRuleSemanticStrict:
  dead-code: true  # Fail if can't get full analysis
  circular_dependency_graph: false  # Degrade gracefully
```

---

## Baseline Management

Baselines suppress known violations for gradual adoption.

### Basic Baseline

```yaml
baseline:
  enabled: true
  path: .strictswift-baseline.json
  updateOnFix: true
```

### Baseline Options

```yaml
baseline:
  # Enable baseline
  enabled: true
  
  # Baseline file location
  path: .strictswift-baseline.json
  
  # Update baseline when fixes applied
  updateOnFix: true
  
  # Baseline expiration
  expirationDays: 90
  warnOnExpiration: true
  
  # Per-rule baseline
  perRuleEnabled:
    force_unwrap: false  # Don't baseline force unwraps
    hardcoded_secrets: false  # Don't baseline secrets
    data_race: false  # Don't baseline data races
  
  # Baseline metadata
  includeMetadata: true
  trackAuthor: true
  trackDate: true
```

### Creating a Baseline

```bash
# Create baseline from current violations
strictswift baseline create Sources/

# Update existing baseline
strictswift baseline update Sources/

# Show baseline stats
strictswift baseline stats
```

### Baseline File Format

```json
{
  "version": "1.0",
  "created": "2025-12-10T10:00:00Z",
  "violations": [
    {
      "rule": "force_unwrap",
      "file": "Sources/MyFile.swift",
      "line": 42,
      "column": 10,
      "hash": "abc123def456",
      "author": "developer@example.com",
      "date": "2025-12-10"
    }
  ]
}
```

---

## Path Configuration

### Include Paths

```yaml
include:
  - Sources/
  - Tests/
  - MyModule/Sources/
  
  # Glob patterns
  - "**/*.swift"
  - "Sources/**/*.swift"
```

### Exclude Paths

```yaml
exclude:
  # Build artifacts
  - .build/
  - .swiftpm/
  - build/
  
  # Dependencies
  - Pods/
  - Carthage/
  - .package/
  
  # Test fixtures
  - Tests/Fixtures/
  - Tests/Resources/
  
  # Generated code
  - Generated/
  - "**/*.generated.swift"
  
  # Specific files
  - Sources/LegacyCode.swift
```

### Path Patterns

Supports glob patterns:

- `**/*.swift` - All Swift files recursively
- `Sources/**/*.swift` - Swift files under Sources
- `Tests/**/Mock*.swift` - Mock files in Tests
- `*.generated.swift` - Generated files
- `!Tests/` - Exclude Tests directory

---

## Autofix Configuration

### Global Autofix Settings

```yaml
autofix:
  # Enable autofixes
  enabled: true
  
  # Confidence threshold
  minConfidence: safe  # safe, suggested, experimental
  
  # Backup before fixing
  createBackups: true
  backupDirectory: .strictswift-backups/
  
  # Formatting after fix
  formatAfterFix: true
  
  # Batch size
  maxFilesPerBatch: 50
```

### Per-Rule Autofix

```yaml
rules:
  force_unwrap:
    autofixConfidence: safe
    autofixEnabled: true
  
  force_try:
    autofixConfidence: safe
    autofixEnabled: true
  
  actor-reentrancy-issue:
    autofixConfidence: suggested
    autofixEnabled: true
  
  dead-code:
    autofixConfidence: suggested
    autofixEnabled: false  # Review before removing
```

### Confidence Levels

**safe**: High confidence, safe to auto-apply
```yaml
autofixConfidence: safe
```

**suggested**: Medium confidence, review recommended
```yaml
autofixConfidence: suggested
```

**experimental**: Low confidence, manual review required
```yaml
autofixConfidence: experimental
```

---

## Performance Tuning

### Fast Configuration (CI)

```yaml
profile: critical-core
maxJobs: 16
semanticMode: none  # Skip semantic analysis
advanced:
  parallelAnalysis: true
  cacheResults: true
  skipLargeFiles: true
  maxFileSizeKB: 50
  incrementalAnalysis: true
```

### Thorough Configuration (Pre-release)

```yaml
profile: library-strict
maxJobs: 4
semanticMode: full
semanticStrict: true
advanced:
  useEnhancedRules: true
  parallelAnalysis: false  # Sequential for accuracy
  cacheResults: false
```

### Incremental Analysis

```yaml
advanced:
  incrementalAnalysis: true
  cacheDirectory: .strictswift-cache/
  
  # Track file changes
  trackFileHashes: true
  
  # Skip unchanged files
  skipUnchanged: true
  
  # Cache expiration
  cacheExpirationHours: 24
```

---

## Complete Schema Reference

### Root Schema

```yaml
# Profile selection (required)
profile: string  # critical-core, server-default, library-strict, app-relaxed, rust-inspired

# Rules configuration (optional)
rules:
  enabled: boolean
  severity: string  # error, warning, suggestion
  exclude_test_files: boolean
  [rule_name]:
    # Per-rule config

# Baseline configuration (optional)
baseline:
  enabled: boolean
  path: string
  updateOnFix: boolean
  expirationDays: integer
  warnOnExpiration: boolean
  perRuleEnabled: {[rule_name]: boolean}
  includeMetadata: boolean
  trackAuthor: boolean
  trackDate: boolean

# Path configuration (optional)
include: [string]
exclude: [string]

# Performance (optional)
maxJobs: integer  # default: processor count

# Advanced settings (optional)
advanced:
  useEnhancedRules: boolean
  parallelAnalysis: boolean
  cacheResults: boolean
  cacheDirectory: string
  maxFileSizeKB: integer
  skipLargeFiles: boolean
  maxFunctionComplexity: integer
  maxNestingDepth: integer
  maxTypeComplexity: integer
  incrementalAnalysis: boolean
  skipUnchanged: boolean
  trackFileHashes: boolean
  cacheExpirationHours: integer
  maxMemoryMB: integer
  fileTimeoutSeconds: integer

# Semantic analysis (optional)
semanticMode: string  # none, basic, full
semanticStrict: boolean
perRuleSemanticModes: {[rule_name]: string}
perRuleSemanticStrict: {[rule_name]: boolean}

# Autofix configuration (optional)
autofix:
  enabled: boolean
  minConfidence: string  # safe, suggested, experimental
  createBackups: boolean
  backupDirectory: string
  formatAfterFix: boolean
  maxFilesPerBatch: integer
```

---

## Examples

### iOS App Configuration

```yaml
profile: app-relaxed

include:
  - Sources/
  - App/

exclude:
  - Tests/
  - Pods/
  - "**/*.generated.swift"

rules:
  force_unwrap:
    severity: error
  weak-self-capture:
    severity: error
    autofixEnabled: true
  main-thread-ui:
    severity: error
  god_class:
    max_lines: 800  # Allow larger view controllers

maxJobs: 8
semanticMode: basic
```

### Server-Side Swift Configuration

```yaml
profile: server-default

include:
  - Sources/
  - Tests/

exclude:
  - .build/
  - Tests/Fixtures/

rules:
  data_race:
    severity: error
  mainactor_blocking:
    severity: warning
    threshold_ms: 10
  performance:
    enabled: true
    severity: warning

advanced:
  useEnhancedRules: true
  parallelAnalysis: true

maxJobs: 16
semanticMode: basic
```

### Library Configuration

```yaml
profile: library-strict

include:
  - Sources/

exclude:
  - Tests/
  - Examples/

rules:
  # Zero force operations
  force_unwrap:
    severity: error
  force_try:
    severity: error
  force-cast:
    severity: error
  
  # Public API requirements
  deprecated-api:
    severity: error
  versioned-type:
    severity: error
  
  # High quality code
  god_class:
    max_lines: 300
    max_dependencies: 10
  cyclomatic_complexity:
    threshold: 8
  
  # Testing required
  assertion_coverage:
    severity: error
    min_assertions: 2

advanced:
  useEnhancedRules: true

semanticMode: full
semanticStrict: true
```

### Gradual Adoption Configuration

```yaml
profile: critical-core

include:
  - Sources/

exclude:
  - Sources/Legacy/  # Old code, skip for now
  - Tests/

# Use baseline for existing violations
baseline:
  enabled: true
  path: .strictswift-baseline.json
  updateOnFix: true
  expirationDays: 60
  perRuleEnabled:
    # Don't baseline critical issues
    force_unwrap: false
    force_try: false
    hardcoded_secrets: false
    data_race: false

rules:
  # Start with critical rules only
  force_unwrap:
    severity: error
  force_try:
    severity: error
  hardcoded_secrets:
    severity: error
  
  # Relaxed for now, tighten later
  god_class:
    severity: suggestion
  cyclomatic_complexity:
    severity: suggestion

maxJobs: 8
```

### CI Configuration

```yaml
profile: server-default

include:
  - Sources/

exclude:
  - Tests/Fixtures/
  - .build/

# Fast mode for CI
maxJobs: 16
semanticMode: none  # Skip for speed

advanced:
  parallelAnalysis: true
  cacheResults: true
  incrementalAnalysis: true
  skipLargeFiles: true
  maxFileSizeKB: 50

# Fail on errors only
rules:
  enabled: true
  severity: warning
  
  # Critical rules as errors
  force_unwrap:
    severity: error
  force_try:
    severity: error
  data_race:
    severity: error
  hardcoded_secrets:
    severity: error
```

### Pre-Commit Hook Configuration

```yaml
profile: critical-core

# Only check staged files
include:
  - "**/*.swift"

# Fast checks only
semanticMode: none
maxJobs: 4

advanced:
  incrementalAnalysis: true

rules:
  # Quick safety checks
  force_unwrap:
    severity: error
  force_try:
    severity: error
  force-cast:
    severity: error
  hardcoded_secrets:
    severity: error
  print_in_production:
    severity: warning
    autofixEnabled: true
  
  # Skip slow rules
  god_class:
    enabled: false
  dead-code:
    enabled: false
  circular_dependency_graph:
    enabled: false
```

---

## Validation

### Validate Configuration

```bash
# Check configuration syntax
strictswift config validate

# Show effective configuration
strictswift config show

# Test configuration on files
strictswift check Sources/ --dry-run --verbose
```

### Configuration Errors

Common configuration errors:

```yaml
# ❌ Invalid profile
profile: invalid-profile
# Error: Unknown profile. Valid: critical-core, server-default, library-strict, app-relaxed, rust-inspired

# ❌ Invalid severity
rules:
  force_unwrap:
    severity: high
# Error: Invalid severity. Valid: error, warning, suggestion

# ❌ Invalid rule name
rules:
  invalid_rule_name:
    enabled: true
# Error: Unknown rule: invalid_rule_name

# ❌ Type mismatch
rules:
  god_class:
    max_lines: "500"  # Should be integer
# Error: Expected integer, got string
```

---

## Additional Resources

- **README.md** - Installation and quick start
- **Documentation/RuleReference.md** - Complete rule documentation
- **Documentation/Integration.md** - IDE and CI/CD setup
- **RulesRoadmap.md** - Rule implementation status

---

**Questions or Issues?**  
- GitHub Issues: https://github.com/yourusername/StrictSwift/issues
- Discussions: https://github.com/yourusername/StrictSwift/discussions
