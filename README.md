# StrictSwift

A comprehensive static analysis tool for Swift 6+ that enforces safety, architecture, and code quality rules. Originally inspired by Rust's safety-first approach, StrictSwift has evolved into a full-featured Swift linter with semantic analysis, cross-file dependency tracking, and AI agent integration.

> ⚠️ **BETA (v0.1.0)**
> 
> StrictSwift is in beta. While extensively tested (787+ tests), it may contain bugs. The `fix` command modifies your source files.
>
> **Before using:**
> 1. **Use version control** - Always have uncommitted changes backed up
> 2. **Test on a branch first** - Create a feature branch before running fixes
> 3. **Review all changes** - Use `--dry-run` before applying fixes
>
> Backups are created automatically in `.strictswift-backup/` before fixes.

## What It Does

StrictSwift analyzes your Swift code for:

- **Safety Issues** - Force unwraps, force casts, swallowed errors, fatal errors
- **Concurrency Problems** - Data races, actor isolation violations, non-Sendable captures
- **Memory Risks** - Retain cycles, escaping references, resource leaks
- **Architecture Smells** - God classes, circular dependencies, layer violations
- **Complexity** - Long functions, deep nesting, high cyclomatic complexity
- **Performance** - Allocations in loops, large struct copies, regex compilation in loops
- **Security** - Hardcoded secrets, SQL injection patterns, insecure crypto
- **SwiftUI Best Practices** - State management, view complexity
- **Testing Quality** - Async test timeouts, test isolation, flaky test patterns

## Key Features

- **73 Production Rules** across 8 categories
- **14 Auto-fix Rules** with configurable confidence levels (`.safe`, `.suggested`, `.experimental`)
- **Semantic Analysis** - SourceKit-powered type resolution (macOS, optional on Linux)
- **Cross-file Analysis** - Global symbol graph for dependency and dead code detection
- **Incremental Caching** - Only re-analyzes changed files (enabled by default)
- **AI Agent Mode** - Structured JSON output for GitHub Copilot, Cursor, Claude, etc.
- **Automatic Fixes** - Safe fixes with backup and undo support
- **Comment Suppressions** - `// strictswift:ignore <rule>` to suppress specific violations
- **Learning System** - Improves accuracy based on your feedback over time
- **Baseline Support** - Adopt gradually on existing codebases
- **CI/CD Integration** - GitHub Actions, GitLab CI, Jenkins support

## Installation

### Build from Source

```bash
git clone https://github.com/thomasaiwilcox/StrictSwift.git
cd StrictSwift
swift build -c release
sudo cp .build/release/strictswift /usr/local/bin/
```

### Verify Installation

```bash
strictswift --version
```

### Homebrew (coming soon)

```bash
brew install strictswift
```

## Quick Start

```bash
# Analyze your code
strictswift check Sources/

# Preview fixes (safe - doesn't modify files)
strictswift fix Sources/ --dry-run

# Apply high-confidence fixes only
strictswift fix Sources/ --safe-only

# Apply all available fixes
strictswift fix Sources/

# Undo last fix operation (restores from backup)
strictswift fix --undo

# For CI (returns exit code 1 if violations found)
strictswift ci Sources/
```

## Rules Overview

StrictSwift includes **73 rules** with **14 offering automatic fixes**. Rules are organized into 8 categories:

### Safety Rules (15 rules, 7 with autofix)

Rules that prevent runtime crashes and unsafe operations.

| Rule ID | Description | Autofix |
|---------|-------------|---------|
| `force_unwrap` | Detects force unwrapping (`!`) of optionals that can crash | ✅ Safe |
| `force_try` | Detects `try!` that crashes instead of handling errors | ✅ Safe |
| `force-cast` | Detects force casting (`as!`) that can crash at runtime | ✅ Safe |
| `dynamic-cast` | Flags unsafe dynamic casting patterns | ❌ |
| `fatal_error` | Flags the use of `fatalError()` in production code | ❌ |
| `swallowed_error` | Detects silently ignored errors (e.g., `try?` without nil handling) | ✅ Safe |
| `concealed-error` | Detects errors that are caught but not properly handled or logged | ❌ |
| `try-optional-usage` | Warns about `try?` usage that may hide important errors | ❌ |
| `mutable_static` | Flags mutable static/global state for thread safety concerns | ❌ |
| `resource_leak` | Detects resources like file handles that aren't properly closed | ✅ Safe |
| `print_in_production` | Flags `print()` statements that should use proper logging | ✅ Safe |
| `unimplemented-code` | Detects placeholder implementations (`fatalError()`, `// TODO`) | ❌ |
| `deprecated-api` | Flags usage of deprecated APIs with available replacements | ❌ |
| `unsafe-documentation` | Detects `// unsafe:` comments indicating risky code sections | ❌ |
| `unowned-capture` | Flags unsafe use of `unowned` captures in closures | ❌ |

**Examples:**

```swift
// ❌ force_unwrap - can crash
let name = user.name!

// ✅ Fixed with autofix
let name = user.name ?? "Unknown"

// ❌ force_try - crashes on error
let data = try! JSONDecoder().decode(Model.self, from: json)

// ✅ Fixed with autofix
let data = try? JSONDecoder().decode(Model.self, from: json)
```

### Concurrency Rules (13 rules, 3 with autofix)

Swift 6 concurrency safety - data races, actor isolation, Sendable violations.

| Rule ID | Description | Autofix |
|---------|-------------|---------|
| `data_race` | Detects unsafe shared mutable state across concurrency boundaries | ❌ |
| `non_sendable_capture` | Flags closures/tasks capturing non-Sendable types | ❌ |
| `non_sendable_capture_graph` | Advanced Sendable violation analysis using reference graph | ❌ |
| `actor_isolation` | Detects violations of actor isolation guarantees | ❌ |
| `mainactor_blocking` | Flags long-running synchronous code on MainActor | ❌ |
| `main-thread-ui` | Ensures UI updates happen on the main thread | ❌ |
| `unstructured_task` | Warns about `Task {}` without structured concurrency | ❌ |
| `task-detached` | Flags `Task.detached` that bypasses structured concurrency | ❌ |
| `fire-and-forget-task` | Detects fire-and-forget Task patterns that may fail silently | ✅ Safe |
| `unowned_async` | Detects unsafe `unowned` references in async contexts | ✅ Suggested |
| `actor-reentrancy-issue` | Detects actor reentrancy where state changes around suspension | ✅ Suggested |
| `critical-section-await` | Flags await calls inside critical sections (deadlock risk) | ❌ |

**Examples:**

```swift
// ❌ fire-and-forget-task - ignores errors
Task {
    await fetchData()
}

// ✅ Fixed with autofix
let _ = Task {
    await fetchData()
}

// ❌ actor-reentrancy-issue
actor Counter {
    var value = 0
    func increment() async {
        let old = value  // State snapshot
        await Task.yield()
        value = old + 1  // Reentrancy risk!
    }
}

// ✅ Fixed with autofix - extract property to local
actor Counter {
    var value = 0
    func increment() async {
        let localValue = self.value
        let old = localValue
        await Task.yield()
        value = old + 1
    }
}
```

### Memory Management Rules (6 rules, 3 with autofix)

Prevent retain cycles, memory leaks, and reference safety issues.

| Rule ID | Description | Autofix |
|---------|-------------|---------|
| `weak_delegate` | Ensures delegates use `weak` to avoid retain cycles | ✅ Safe |
| `weak-self-capture` | Flags missing `[weak self]` in escaping closures | ✅ Safe |
| `escaping_reference` | Flags strong captures without weak/unowned | ❌ |
| `exclusive_access` | Detects violations of exclusive memory access rules | ❌ |
| `notification_observer` | Flags NSNotificationCenter observers not removed | ❌ |
| `combine_retain_cycle` | Detects retain cycles in Combine pipelines | ✅ Safe |

**Examples:**

```swift
// ❌ weak-self-capture
UIView.animate(withDuration: 0.3) {
    self.view.alpha = 0
}

// ✅ Fixed with autofix
UIView.animate(withDuration: 0.3) { [weak self] in
    self?.view.alpha = 0
}

// ❌ weak_delegate
class MyViewController {
    var delegate: MyDelegate  // Strong reference!
}

// ✅ Fixed with autofix
class MyViewController {
    weak var delegate: MyDelegate?
}
```

### Architectural Rules (16 rules, 1 with autofix)

Enforce clean architecture, reduce coupling, prevent structural decay.

| Rule ID | Description | Autofix |
|---------|-------------|---------|
| `god_class` | Flags classes/structs with too many lines or responsibilities | ❌ |
| `enhanced_god_class` | Enhanced god class detection with dependency analysis | ❌ |
| `god_class_enhanced` | Advanced god class detection using multiple metrics | ❌ |
| `circular_dependency` | Detects circular type dependencies violating clean architecture | ❌ |
| `circular_dependency_graph` | Advanced circular dependency detection using graph analysis | ❌ |
| `layered_dependencies` | Enforces one-way dependencies between architectural layers | ❌ |
| `enhanced_layered_dependencies` | Enhanced layer validation with custom layer definitions | ❌ |
| `module_boundary` | Ensures proper module encapsulation, avoids implementation leakage | ❌ |
| `global_state` | Detects global mutable state that should be injected | ❌ |
| `dead-code` | Identifies unused functions, properties, and types | ✅ Suggested |
| `coupling_metrics` | Measures and reports coupling between types | ❌ |
| `architectural_health` | Comprehensive architectural health score | ❌ |
| `import_direction` | Validates import direction follows architectural layers | ❌ |
| `foundation-in-core` | Flags Foundation imports in core business logic | ❌ |
| `versioned-type` | Ensures public APIs are properly versioned | ❌ |
| `swiftui-stateobject-init` | Detects @StateObject without private access control | ❌ |

**Note on dead-code detection:** Uses static analysis and may have false positives for code accessed via reflection, protocol witnesses, or across module boundaries. Always verify before deletion.

### Complexity Rules (5 rules)

Keep code readable and maintainable by limiting complexity.

| Rule ID | Description | Autofix |
|---------|-------------|---------|
| `cyclomatic_complexity` | Flags functions with too many conditional branches | ❌ |
| `nesting_depth` | Warns about excessive nesting (use `guard`, early returns) | ❌ |
| `function_length` | Flags functions exceeding maximum line count | ❌ |
| `optional-chaining-depth` | Detects excessive optional chaining reducing readability | ❌ |
| `swiftui-view-body-complexity` | Flags complex SwiftUI view body properties | ❌ |

**Examples:**

```swift
// ❌ cyclomatic_complexity: 12 branches (threshold: 10)
func processOrder(_ order: Order) {
    if order.isPaid {
        if order.isShipped {
            // ... 10 more conditionals
        }
    }
}

// ✅ Better - extract methods, reduce branches
func processOrder(_ order: Order) {
    guard order.isPaid else { return }
    guard order.isShipped else { return }
    processPayment(order)
}
```

### Performance Rules (12 rules, 1 with autofix)

Identify performance bottlenecks and inefficient patterns.

| Rule ID | Description | Autofix |
|---------|-------------|---------|
| `repeated_allocation` | Detects allocations in loops (array appending without capacity) | ❌ |
| `large_struct_copy` | Flags large structs being copied by value | ❌ |
| `large-value-type` | Detects value types exceeding recommended size | ❌ |
| `regex_compilation_in_loop` | Detects regex compiled repeatedly in loops | ❌ |
| `string_concatenation_loop` | Warns about inefficient string concatenation in loops | ✅ Safe |
| `arc_churn` | Flags excessive retain/release traffic from poor ARC hygiene | ❌ |
| `annotation-aware-allocation` | Allocation tracking with `@noalloc` annotation support | ❌ |
| `container-in-loop` | Detects container creation inside loops | ❌ |
| `copy-on-write` | Ensures proper CoW semantics for custom collection types | ❌ |
| `deterministic-code` | Flags non-deterministic code patterns | ❌ |
| `protocol-existential` | Detects expensive protocol existential usage | ❌ |

**Examples:**

```swift
// ❌ string_concatenation_loop
var result = ""
for item in items {
    result += item.description  // Quadratic time!
}

// ✅ Fixed with autofix
var result = items.map { $0.description }.joined()
```

### Security Rules (4 rules)

Detect security vulnerabilities and unsafe patterns.

| Rule ID | Description | Autofix |
|---------|-------------|---------|
| `hardcoded_secrets` | Detects API keys, tokens, passwords hardcoded in source | ❌ |
| `sql_injection_pattern` | Warns about string interpolation in SQL queries | ❌ |
| `insecure_crypto` | Detects deprecated or weak cryptographic APIs | ❌ |
| `sensitive_logging` | Flags logging of sensitive data (passwords, tokens) | ❌ |

**Examples:**

```swift
// ❌ hardcoded_secrets
let apiKey = "sk_live_1234567890abcdef"

// ✅ Better
let apiKey = ProcessInfo.processInfo.environment["API_KEY"]!

// ❌ sql_injection_pattern
let query = "SELECT * FROM users WHERE name = '\(username)'"

// ✅ Better - use parameterized queries
let query = "SELECT * FROM users WHERE name = ?"
```

### Testing Rules (4 rules)

Improve test quality and reduce flakiness.

| Rule ID | Description | Autofix |
|---------|-------------|---------|
| `async_test_timeout` | Ensures async tests have timeouts to prevent hanging | ❌ |
| `flaky_test_pattern` | Detects common flaky test patterns (random values, timing) | ❌ |
| `test_isolation` | Flags tests that share mutable state | ❌ |
| `assertion_coverage` | Warns about tests missing assertions | ❌ |

**Examples:**

```swift
// ❌ async_test_timeout - no timeout
func testFetch() async {
    let data = await api.fetch()
    XCTAssertNotNil(data)
}

// ✅ Better
func testFetch() async {
    await fulfillment(timeout: 5.0) {
        let data = await api.fetch()
        XCTAssertNotNil(data)
    }
}
```

## Auto-fix System

StrictSwift includes automatic fixes for 14 rules with configurable confidence levels:

### Confidence Levels

- **`.safe`** (default): High-confidence fixes that are almost always correct. Applied with `--safe-only`.
- **`.suggested`**: Medium-confidence fixes that may need manual review.
- **`.experimental`**: Low-confidence fixes for testing only.

### Configuring Auto-fix Confidence

In `.strictswift.yml`:

```yaml
rules:
  force-cast:
    autofixConfidence: safe  # safe, suggested, or experimental

  actor-reentrancy-issue:
    autofixConfidence: suggested  # Requires manual verification
```

### Using the Fix Command

```bash
# Preview all fixes (safe, doesn't modify files)
strictswift fix Sources/ --dry-run

# Apply only high-confidence (.safe) fixes
strictswift fix Sources/ --safe-only

# Apply all available fixes (safe + suggested)
strictswift fix Sources/

# Show unified diff of changes
strictswift fix Sources/ --diff

# Restore files from backup
strictswift fix --undo
```

### Backup System

StrictSwift automatically creates backups in `.strictswift-backup/` before applying any fixes. Backups are timestamped and can be restored with `--undo`.

## Configuration

Create `.strictswift.yml` in your project root:

```yaml
# Profile: critical-core, server-default, library-strict, app-relaxed
profile: server-default

# Exclude paths
exclude:
  - "Tests/**"
  - "Generated/**"
  - "*.generated.swift"

# Enable cross-file analysis (requires more memory)
useEnhancedRules: false

# Rule category settings
rules:
  safety:
    enabled: true
    severity: error
  
  concurrency:
    enabled: true
    severity: error
  
  complexity:
    enabled: true
    severity: warning
  
  # Per-rule configuration
  force-cast:
    enabled: true
    severity: error
    autofixConfidence: safe
  
  cyclomatic_complexity:
    enabled: true
    severity: warning
    maxComplexity: 10
  
  function_length:
    enabled: true
    severity: warning
    maxLength: 50
  
  dead-code:
    enabled: true
    severity: warning
    autofixConfidence: suggested

# Fine-tune thresholds
advanced:
  thresholds:
    maxCyclomaticComplexity: 10
    maxMethodLength: 50
    maxNestingDepth: 4
    maxGodClassLines: 500
    maxGodClassDependencies: 15
```

### Configuration Profiles

| Profile | Description | Use Case |
|---------|-------------|----------|
| **critical-core** | Errors for concurrency, architecture, safety rules | Core libraries, shared frameworks |
| **server-default** | Balanced productivity and safety | Server-side Swift, backend services |
| **library-strict** | API stability and safety focus | Public Swift packages |
| **app-relaxed** | Light checks for UI code | iOS/macOS apps with rapid iteration |

## Suppressing Violations

Use comments to suppress specific violations:

```swift
// Suppress on next line
// strictswift:ignore force_unwrap
let value = optional!

// Suppress multiple rules
// strictswift:ignore force_unwrap, print_in_production
print(user.name!)

// Suppress with reason (recommended)
// strictswift:ignore force_unwrap -- Guaranteed non-nil by API contract
let value = optional!

// Suppress a block
// strictswift:ignore-start force_unwrap
let a = x!
let b = y!
// strictswift:ignore-end

// Suppress entire file
// strictswift:ignore-file dead-code
```

## CLI Commands

### check - Analyze files

```bash
strictswift check <path> [options]

Options:
  --format <format>       human, json, agent (default: human)
  --profile <profile>     Analysis profile
  --config <path>         Configuration file path
  --no-cache              Disable incremental caching
  --min-severity <level>  Filter: error, warning, info, hint
  --learning              Enable learning system
  --verbose               Show debug output
  --context-lines <n>     Context lines in agent format (default: 3)
```

### fix - Apply automatic fixes

```bash
strictswift fix <path> [options]

Options:
  --dry-run               Preview without applying changes
  --safe-only             Only apply high-confidence (.safe) fixes
  --diff                  Show unified diff of changes
  --undo                  Restore files from backup
```

### ci - CI/CD integration

```bash
strictswift ci <path> [options]

Returns exit code 1 if violations found (errors only by default).

Options:
  --fail-on <level>       Fail on: error, warning, info (default: error)
  --format <format>       Output format (default: human)
```

### baseline - Adopt gradually

```bash
strictswift baseline <path>

Create baseline file of existing violations. Future runs only report new violations.
```

### explain - Get rule details

```bash
strictswift explain <rule-id>

Show detailed explanation, rationale, and examples for a rule.
```

### feedback - Improve accuracy

```bash
strictswift feedback <violation-id> used    # True positive
strictswift feedback <violation-id> unused  # False positive

Helps learning system improve accuracy over time.
```

## CI/CD Integration

### GitHub Actions

```yaml
name: StrictSwift

on: [push, pull_request]

jobs:
  strictswift:
    runs-on: macos-latest
    steps:
      - uses: actions/checkout@v4
      
      - name: Install Swift
        uses: swift-actions/setup-swift@v2
      
      - name: Install StrictSwift
        run: |
          git clone https://github.com/thomasaiwilcox/StrictSwift.git
          cd StrictSwift
          swift build -c release
          sudo cp .build/release/strictswift /usr/local/bin/
      
      - name: Run StrictSwift
        run: strictswift ci Sources/ --format json > strictswift-report.json
      
      - name: Upload Report
        if: always()
        uses: actions/upload-artifact@v4
        with:
          name: strictswift-report
          path: strictswift-report.json
```

### GitLab CI

```yaml
strictswift:
  image: swift:latest
  stage: test
  script:
    - git clone https://github.com/thomasaiwilcox/StrictSwift.git
    - cd StrictSwift && swift build -c release && cd ..
    - StrictSwift/.build/release/strictswift ci Sources/
  artifacts:
    reports:
      junit: strictswift-report.json
```

### Jenkins

```groovy
pipeline {
    agent any
    stages {
        stage('StrictSwift') {
            steps {
                sh '''
                    git clone https://github.com/thomasaiwilcox/StrictSwift.git
                    cd StrictSwift
                    swift build -c release
                    .build/release/strictswift ci ../Sources/
                '''
            }
        }
    }
}
```

## IDE Integration

### Xcode Build Phase

Add a Run Script phase to your Xcode target:

```bash
if which strictswift >/dev/null; then
  strictswift check "${SRCROOT}" --format xcode
else
  echo "warning: StrictSwift not installed"
fi
```

This runs StrictSwift during build and shows violations in Xcode's issue navigator.

### VS Code Extension

1. Build the LSP server:
   ```bash
   swift build -c release --product strictswift-lsp
   sudo cp .build/release/strictswift-lsp /usr/local/bin/
   ```

2. Install extension from `Editors/vscode/` directory

3. Configure in `settings.json`:
   ```json
   {
     "strictswift.lsp.path": "/usr/local/bin/strictswift-lsp",
     "strictswift.lsp.trace": "verbose"
   }
   ```

### Command-line Watch Mode

Use `fswatch` or similar tools for continuous feedback:

```bash
fswatch -o Sources/ | xargs -n1 -I{} strictswift check Sources/
```

## AI Agent Integration

StrictSwift outputs structured JSON perfect for AI coding assistants like GitHub Copilot, Cursor, Claude:

```bash
strictswift check Sources/ --format agent --context-lines 3
```

**Output includes:**
- File paths and line numbers
- Violation descriptions and severity
- Fix suggestions with precise edit coordinates (start/end line, start/end column)
- Source code context (configurable lines before/after)
- Autofix availability and confidence levels

See [`.github/copilot-instructions.md`](.github/copilot-instructions.md) for recommended AI system prompts when working with StrictSwift.

## Cross-File Analysis

Enable with `useEnhancedRules: true` for advanced analysis:

- **Dead code detection** - Finds unused functions, types, and variables across files
- **Circular dependency detection** - DFS-based cycle detection in type graph
- **Coupling metrics** - Afferent/efferent coupling and instability analysis
- **Layered dependencies** - Validates architectural boundaries

**Memory requirements:** Cross-file analysis builds a global symbol graph. For large codebases (1000+ files), allocate more RAM.

**Note on dead code detection:** Uses static analysis and may have false positives for:
- Code accessed via reflection or dynamic dispatch
- Protocol witnesses and synthesized members  
- Functions called across module boundaries
- Properties accessed via `self.propertyName` in complex expressions

Always verify suggestions before deleting code. Use `--min-severity warning` to filter to higher-confidence results.

## Limitations

- **Semantic analysis requires SourceKit** - On macOS, requires Xcode. On Linux, requires Swift toolchain with SourceKit.
- **Cross-file analysis uses memory** - Large codebases may need more RAM with `useEnhancedRules: true`.
- **Some rules have false positives** - Use the learning system or comment suppressions to handle them.
- **Fix command is conservative** - Not all violations have automatic fixes.
- **Placeholder defaults in autofixes** - Some fixes use `<#default#>` placeholders that require manual replacement before code compiles.

## Troubleshooting

### Semantic analysis not working

```bash
strictswift check Sources/ --verbose  # Check SourceKit status
xcode-select --install                 # Ensure Xcode CLI tools (macOS)
```

### Cache issues

```bash
strictswift check Sources/ --clear-cache
```

### Fix broke something

```bash
strictswift fix --undo  # Restore from backup
git checkout .          # Or restore from git
```

### High memory usage

```yaml
# Disable cross-file analysis
useEnhancedRules: false
```

### Too many false positives

```bash
# Enable learning system
strictswift check Sources/ --learning

# Report false positives
strictswift feedback <violation-id> unused
```

## Files Created

| File | Purpose | Commit? |
|------|---------|---------|
| `.strictswift.yml` | Configuration | ✅ Yes |
| `.strictswift-baseline.json` | Known violations baseline | ✅ Yes |
| `.strictswift-cache/` | Analysis cache | ❌ No |
| `.strictswift-backup/` | Pre-fix backups | ❌ No |
| `.strictswift-learned.json` | Learning system data | ⚠️ Optional |
| `.strictswift-last-run.json` | Last run metadata | ❌ No |

**Add to `.gitignore`:**

```gitignore
.strictswift-cache/
.strictswift-backup/
.strictswift-last-run.json
```

## Development

```bash
# Run tests (787+ tests, 100% pass rate)
swift test

# Release build
swift build -c release

# Dogfood StrictSwift on itself
.build/debug/strictswift check Sources/

# Run specific test
swift test --filter StrictSwiftTests.ForceUnwrapRuleTests
```

## Contributing

See [`CONTRIBUTING.md`](CONTRIBUTING.md) for guidelines on:
- Adding new rules
- Writing tests
- Submitting pull requests
- Code style requirements

## Documentation

- [Rule Reference](Documentation/RuleReference.md) - Detailed documentation for all 73 rules
- [Configuration Guide](Documentation/Configuration.md) - Complete configuration reference
- [Integration Guide](Documentation/Integration.md) - IDE and CI/CD setup
- [Implementation Plan](IMPLEMENTATION_PLAN.md) - Development history and roadmap
- [Rules Roadmap](RulesRoadmap.md) - Rule implementation progress

## License

MIT License - see [LICENSE](LICENSE) for details.

## Acknowledgments

- Inspired by Rust's safety principles and SwiftLint's approach
- Built with SwiftSyntax and SourceKit
- Thanks to all contributors and early adopters

---

**Questions? Issues?** Open an issue on [GitHub](https://github.com/thomasaiwilcox/StrictSwift/issues).
