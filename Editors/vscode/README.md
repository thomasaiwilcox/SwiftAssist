# SwiftAssist for VS Code

**SwiftAssist** provides evidence-tiered Swift analysis directly in VS Code, with deterministic diagnostics separated from advisory review leads.

## Features

### 🔴 Real-time Diagnostics
Get instant feedback on potential issues in your Swift code:
- **Memory Safety**: Force unwraps, force tries, retain cycles
- **Concurrency**: Data races, non-Sendable captures, actor isolation
- **Architecture**: Circular dependencies, god classes, layer violations
- **Code Quality**: Function length, nesting depth, complexity

### 💡 Review Guidance
Diagnostics include rule explanations and suggested remediation. Review-required suggestions are never applied as automatic editor actions.

### 📊 Rich Hover Information
Hover over any diagnostic to see:
- Rule explanation
- Severity and category
- Available fixes
- Related context

## Requirements

- **VS Code** 1.85.0 or later
- **Swift** 6.0 or later (for the LSP server)
- **SwiftAssist LSP Server** - See installation instructions below

## Installation

### From VS Code Marketplace
1. Open VS Code
2. Go to Extensions (⇧⌘X)
3. Search for "SwiftAssist"
4. Click Install

### Install the LSP Server

The extension requires the SwiftAssist LSP server to be installed:

```bash
# Clone the repository
git clone https://github.com/thomasaiwilcox/SwiftAssist.git
cd SwiftAssist

# Build the LSP server
swift build -c release --product swiftassist-lsp

# Copy to a location in your PATH (optional)
cp .build/release/swiftassist-lsp /usr/local/bin/
```

### Configure the Extension

If the LSP server is not in your PATH, configure its location:

1. Open Settings (⌘,)
2. Search for "SwiftAssist"
3. Set `swiftassist.serverPath` to the full path of the `swiftassist-lsp` executable

## Configuration

| Setting | Description | Default |
|---------|-------------|---------|
| `swiftassist.enable` | Enable/disable SwiftAssist | `true` |
| `swiftassist.serverPath` | Path to LSP server executable | `""` (searches PATH) |
| `swiftassist.profile` | Analysis profile (`standard`, `apple-app`, `server`, `library`, `critical`) | `"standard"` |
| `swiftassist.trace.server` | LSP trace level | `"off"` |

## Commands

- **SwiftAssist: Restart Language Server** - Restart the LSP server
- **SwiftAssist: Analyze Current File** - Run analysis on the current file

## Rules

SwiftAssist includes 73 rules across multiple categories. The generated [rule registry](../../Documentation/RuleReference.generated.md) is the canonical list.

### Safety
- `force-unwrap` - Avoid force unwrapping optionals
- `force-try` - Avoid force try expressions
- `fatal-error` - Avoid fatal error in production
- `print-in-production` - Remove debug print statements
- `swallowed-error` - Detect silently swallowed errors
- `resource-leak` - Detect potential resource leaks

### Concurrency
- `actor-isolation` - Proper actor isolation
- `data-race` - Potential data race detection
- `non-sendable-capture` - Non-Sendable types in concurrent contexts
- `unstructured-task` - Prefer structured concurrency

### Architecture
- `circular-dependency` - Detect circular module dependencies
- `god-class` - Detect overly large classes
- `layered-dependencies` - Enforce architectural layers
- `dead-code` - Detect unused code across files
- `module-boundary` - Enforce module boundaries
- `import-direction` - Enforce import direction rules

### Memory
- `combine-retain-cycle` - Detect potential Combine retain cycles
- `escaping-reference` - Unsafe escaping references
- `exclusive-access` - Potential exclusive access violations

### Complexity
- `cyclomatic-complexity` - Function complexity thresholds
- `function-length` - Maximum function length
- `nesting-depth` - Maximum nesting depth
- `file-fragmentation` - Detect source families split too finely

### Performance
- `arc-churn` - Detect excessive ARC operations
- `large-value-type` - Advise on potentially expensive large-value passing
- `repeated-allocation` - Detect allocations in loops
- `hot-path-validation` - Performance-critical path checks

### Graph-Enhanced Rules (opt-in)
Enable with `swiftassist.useEnhancedRules` in VS Code settings:
- `god-class` - Cross-file coupling analysis
- `coupling-metrics` - Afferent/efferent coupling metrics
- `circular-dependency` - DFS-based cycle detection
- `non-sendable-capture` - Symbol graph Sendable checking

## Contributing

Contributions are welcome! Please see our [Contributing Guide](https://github.com/thomasaiwilcox/SwiftAssist/blob/main/CONTRIBUTING.md).

## License

MIT License - see [LICENSE](https://github.com/thomasaiwilcox/SwiftAssist/blob/main/LICENSE)

## Links

- [GitHub Repository](https://github.com/thomasaiwilcox/SwiftAssist)
- [Issue Tracker](https://github.com/thomasaiwilcox/SwiftAssist/issues)
- [Changelog](https://github.com/thomasaiwilcox/SwiftAssist/blob/main/Editors/vscode/CHANGELOG.md)
