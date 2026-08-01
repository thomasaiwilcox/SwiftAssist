# Contributing to SwiftAssist

Thank you for contributing to SwiftAssist.

## Development Setup

### Prerequisites

- Swift 6.0 or later
- Xcode 15.0+ (on macOS) or Swift 6.0+ toolchain
- Git

### Getting Started

1. Fork the repository
2. Clone your fork locally
   ```bash
   git clone https://github.com/your-username/SwiftAssist.git
   cd SwiftAssist
   ```

3. Create a feature branch
   ```bash
   git checkout -b feature/your-feature-name
   ```

4. Build the project
   ```bash
   swift build -c release --scratch-path /tmp/swiftassist-build
   ```

5. Run tests to ensure everything works
   ```bash
   Scripts/run-tests.sh
   ```

## Project Structure

```
SwiftAssist/
├── Sources/
│   ├── StrictSwiftCLI/          # SwiftAssist command-line source path
│   ├── StrictSwiftCore/         # SwiftAssistCore implementation source path
│   │   ├── AST/                 # SwiftSyntax abstractions
│   │   ├── Configuration/       # Configuration management
│   │   ├── Reporting/           # Output formatting
│   │   ├── Rules/               # Analysis rules
│   │   ├── Workspace/           # Shared repository snapshot and queries
│   │   └── Transformation/      # Recipes and campaign runtime
│   ├── StrictSwiftCoreCompatibility/ # Legacy module re-export
│   └── StrictSwiftLSP/          # Language server source path
├── Tests/
│   ├── Fixtures/               # Test files for analysis
│   └── StrictSwiftTests/       # Test suite
└── .github/                    # Issue, pull-request, and coding-agent guidance
```

## Adding New Rules

1. Create a new rule class in `Sources/StrictSwiftCore/Rules/`
2. Implement the `Rule` protocol
3. Add the rule to `RuleEngine.swift`
4. Write comprehensive tests in `Tests/StrictSwiftTests/IntegrationTests/`
5. Update documentation

### Rule Template

```swift
import Foundation
import SwiftSyntax

/// Description of what this rule detects
public final class YourRule: Rule {
    public var id: String { "your_rule_id" }
    public var name: String { "Your Rule Name" }
    public var description: String { "Detailed description" }
    public var category: RuleCategory { .safety }
    public var defaultSeverity: DiagnosticSeverity { .error }
    public var enabledByDefault: Bool { true }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        var violations: [Violation] = []
        let tree = sourceFile.tree

        let visitor = YourRuleVisitor(sourceFile: sourceFile)
        visitor.walk(tree)
        violations = visitor.violations

        return violations
    }

    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

private final class YourRuleVisitor: SyntaxAnyVisitor {
    let sourceFile: SourceFile
    var violations: [Violation] = []

    init(sourceFile: SourceFile) {
        self.sourceFile = sourceFile
        super.init(viewMode: .sourceAccurate)
    }

    public override func visitAny(_ node: Syntax) -> SyntaxVisitorContinueKind {
        // Your rule logic here
        return .visitChildren
    }
}
```

## Running Tests

### Run All Tests
```bash
Scripts/run-tests.sh
```

### Run Specific Test Suite
```bash
Scripts/run-tests.sh --filter YourRuleTests
```

### Run Tests with Verbose Output
```bash
Scripts/run-tests.sh --verbose
```

## Code Style

- Follow Swift API Design Guidelines
- Use meaningful variable and function names
- Add documentation comments for public APIs
- Keep lines under 120 characters
- Use trailing closures where appropriate

## Submitting Changes

1. Ensure all tests pass
2. Follow the commit message format (see below)
3. Create a pull request with a clear description
4. Link any relevant issues

## Commit Message Format

```
type(scope): description

[optional body]

Closes #issue
```

Types:
- `feat`: New feature
- `fix`: Bug fix
- `docs`: Documentation
- `style`: Code style
- `refactor`: Code refactoring
- `test`: Tests
- `chore`: Build process or auxiliary tool changes

Examples:
- `feat(rules): add rule for detecting force unwraps`
- `fix(cli): resolve crash when analyzing empty files`
- `docs(readme): update installation instructions`

## Release Process

GitHub-hosted release and CI automation is intentionally absent. Before a
release, run the complete test suite, an isolated release build, generated
documentation comparisons, the plugin-consumer checks, and
`Scripts/run-performance-gates.sh`. Release publication will be documented when
the replacement automation is designed.

## Getting Help

- Check existing [Issues](https://github.com/thomasaiwilcox/SwiftAssist/issues)
- Read the [Documentation](https://github.com/thomasaiwilcox/SwiftAssist)
- Join discussions in [Discussions](https://github.com/thomasaiwilcox/SwiftAssist/discussions)

## License

By contributing, you agree that your contributions will be licensed under the same license as the project.
