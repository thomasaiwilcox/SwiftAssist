# StrictSwift Integration Guide

Complete guide for integrating StrictSwift with IDEs, editors, and CI/CD pipelines.

**Last Updated:** December 2025  
**Version:** 1.0

---

## Table of Contents

- [IDE Integration](#ide-integration)
  - [Xcode](#xcode)
  - [VS Code](#vs-code)
  - [AppCode](#appcode)
  - [Neovim/Vim](#neovimvim)
- [CI/CD Integration](#cicd-integration)
  - [GitHub Actions](#github-actions)
  - [GitLab CI](#gitlab-ci)
  - [Jenkins](#jenkins)
  - [Bitrise](#bitrise)
  - [CircleCI](#circleci)
- [Git Hooks](#git-hooks)
  - [Pre-commit](#pre-commit)
  - [Pre-push](#pre-push)
  - [Commit Message Validation](#commit-message-validation)
- [Build System Integration](#build-system-integration)
  - [Swift Package Manager](#swift-package-manager)
  - [Xcode Build Phases](#xcode-build-phases)
  - [CocoaPods](#cocoapods)
  - [Carthage](#carthage)
- [LSP Integration](#lsp-integration)
- [Output Formats](#output-formats)
- [Best Practices](#best-practices)

---

## IDE Integration

### Xcode

#### Method 1: Build Phase (Recommended)

Add StrictSwift as a build phase to get inline warnings and errors.

**Setup:**

1. Select your target in Xcode
2. Go to **Build Phases**
3. Click **+** → **New Run Script Phase**
4. Rename to "StrictSwift Analysis"
5. Add script:

```bash
# StrictSwift Analysis
if which strictswift >/dev/null; then
    strictswift check "${SRCROOT}" \
        --format xcode \
        --config "${SRCROOT}/.strictswift.yml" \
        || true  # Don't fail build, just show warnings
else
    echo "warning: StrictSwift not installed. Run: brew install strictswift"
fi
```

**Advanced Options:**

```bash
# Fail build on errors
strictswift check "${SRCROOT}" \
    --format xcode \
    --severity error \
    --exit-code

# Only check modified files
if [ -n "${GIT_COMMIT_RANGE}" ]; then
    FILES=$(git diff --name-only --diff-filter=d "${GIT_COMMIT_RANGE}" | grep "\.swift$" || true)
    if [ -n "${FILES}" ]; then
        echo "${FILES}" | xargs strictswift check --format xcode
    fi
fi

# Use baseline to suppress existing violations
strictswift check "${SRCROOT}" \
    --format xcode \
    --baseline .strictswift-baseline.json
```

**Configuration:**

```yaml
# .strictswift.yml
profile: app-relaxed

include:
  - Sources/
  - App/

exclude:
  - Pods/
  - "**/*.generated.swift"

# Show as warnings in Xcode
rules:
  force_unwrap:
    severity: error  # Shows as error
  god_class:
    severity: warning  # Shows as warning
  cyclomatic_complexity:
    severity: suggestion  # Shows as note
```

#### Method 2: External Build Tool

Configure StrictSwift as an external build tool:

1. Xcode → Preferences → Behaviors
2. Create new behavior "Run StrictSwift"
3. **Run** script:

```bash
#!/bin/bash
osascript -e 'tell application "Terminal" to do script "cd $PROJECT_DIR && strictswift check Sources/ --format terminal"'
```

4. Assign keyboard shortcut (e.g., ⌘⇧S)

#### Method 3: Custom Target

Create a dedicated analysis target:

1. File → New → Target → Aggregate
2. Name: "StrictSwift Analysis"
3. Add Run Script Phase:

```bash
strictswift check "${SRCROOT}" --format xcode --exit-code
```

4. Build this target to run analysis

**Output Example:**

```
/Path/To/Project/Sources/MyFile.swift:42:10: error: Force unwrap detected [force_unwrap]
/Path/To/Project/Sources/MyFile.swift:105:5: warning: Class exceeds line threshold (520 > 500) [god_class]
```

---

### VS Code

#### Extension Installation

Install the StrictSwift VS Code extension:

1. Open VS Code
2. Extensions (⇧⌘X)
3. Search "StrictSwift"
4. Click Install

Or install from VSIX:

```bash
code --install-extension strictswift-vscode-1.0.0.vsix
```

#### Configuration

Create `.vscode/settings.json`:

```json
{
  "strictswift.enable": true,
  "strictswift.configFile": "${workspaceFolder}/.strictswift.yml",
  "strictswift.onSave": true,
  "strictswift.onType": false,
  "strictswift.severity": {
    "error": "error",
    "warning": "warning",
    "suggestion": "info"
  },
  "strictswift.autofix.onSave": true,
  "strictswift.autofix.confidence": "safe",
  "strictswift.lintOnOpen": true,
  "strictswift.trace.server": "off"
}
```

#### Commands

Available commands (⇧⌘P):

- **StrictSwift: Lint Current File** - Analyze open file
- **StrictSwift: Lint Workspace** - Analyze entire workspace
- **StrictSwift: Fix All Auto-fixable** - Apply safe autofixes
- **StrictSwift: Clear Diagnostics** - Clear all violations
- **StrictSwift: Restart LSP Server** - Restart language server
- **StrictSwift: Show Output** - Show extension logs

#### Autofix on Save

Enable automatic fixes on save:

```json
{
  "strictswift.autofix.onSave": true,
  "strictswift.autofix.confidence": "safe",
  "strictswift.autofix.rules": [
    "force_unwrap",
    "force_try",
    "weak-self-capture",
    "print_in_production"
  ]
}
```

#### Inline Diagnostics

Violations appear as inline diagnostics:

![VS Code Inline Diagnostic](images/vscode-diagnostic.png)

- Red squiggles: Errors
- Yellow squiggles: Warnings
- Blue dots: Suggestions

#### Code Actions

Quick fixes available via lightbulb icon (⌘.):

- Apply autofix
- Suppress violation with comment
- Add to baseline
- View rule documentation

#### Task Integration

Add to `.vscode/tasks.json`:

```json
{
  "version": "2.0.0",
  "tasks": [
    {
      "label": "StrictSwift Check",
      "type": "shell",
      "command": "strictswift",
      "args": [
        "check",
        "${workspaceFolder}",
        "--format",
        "json"
      ],
      "problemMatcher": {
        "owner": "strictswift",
        "fileLocation": "absolute",
        "pattern": {
          "regexp": "^(.*):(\\d+):(\\d+):\\s+(error|warning|suggestion):\\s+(.*)\\[(.*)\\]$",
          "file": 1,
          "line": 2,
          "column": 3,
          "severity": 4,
          "message": 5,
          "code": 6
        }
      },
      "group": {
        "kind": "test",
        "isDefault": true
      }
    }
  ]
}
```

---

### AppCode

StrictSwift integrates with AppCode via external tool configuration.

#### Setup

1. Preferences → Tools → External Tools
2. Click **+** to add tool
3. Configure:

```
Name: StrictSwift Check
Program: strictswift
Arguments: check $FilePath$ --format terminal
Working directory: $ProjectFileDir$
```

4. Click OK

#### Keyboard Shortcut

1. Preferences → Keymap
2. Search "StrictSwift Check"
3. Right-click → Add Keyboard Shortcut
4. Assign shortcut (e.g., ⌥⇧S)

#### File Watcher (Real-time)

1. Preferences → Tools → File Watchers
2. Click **+** → **<custom>**
3. Configure:

```
Name: StrictSwift
File type: Swift
Scope: Project Files
Program: strictswift
Arguments: check $FilePath$ --format checkstyle
Output paths to refresh: $FilePath$
Working directory: $ProjectFileDir$
```

---

### Neovim/Vim

#### ALE Integration

Add to `.vimrc` or `init.vim`:

```vim
" StrictSwift integration with ALE
let g:ale_linters = {
\   'swift': ['strictswift']
\}

let g:ale_swift_strictswift_executable = 'strictswift'
let g:ale_swift_strictswift_options = 'check --format json'
let g:ale_swift_strictswift_use_global = 1

" Autofix on save
let g:ale_fixers = {
\   'swift': ['strictswift']
\}
let g:ale_fix_on_save = 1
```

#### Syntastic Integration

Add to `.vimrc`:

```vim
" StrictSwift integration with Syntastic
let g:syntastic_swift_checkers = ['strictswift']
let g:syntastic_swift_strictswift_exec = 'strictswift'
let g:syntastic_swift_strictswift_args = 'check --format checkstyle'
```

#### Manual Command

Add custom command:

```vim
" Run StrictSwift on current file
command! StrictSwift !strictswift check % --format terminal
```

---

## CI/CD Integration

### GitHub Actions

#### Basic Workflow

Create `.github/workflows/strictswift.yml`:

```yaml
name: StrictSwift Analysis

on:
  push:
    branches: [main, develop]
  pull_request:
    branches: [main, develop]

jobs:
  analyze:
    name: StrictSwift Analysis
    runs-on: macos-latest
    
    steps:
      - name: Checkout code
        uses: actions/checkout@v4
      
      - name: Setup Swift
        uses: swift-actions/setup-swift@v1
        with:
          swift-version: '5.9'
      
      - name: Install StrictSwift
        run: |
          brew tap yourusername/strictswift
          brew install strictswift
      
      - name: Run StrictSwift
        run: |
          strictswift check Sources/ \
            --format github-actions \
            --exit-code
      
      - name: Upload results
        if: always()
        uses: actions/upload-artifact@v3
        with:
          name: strictswift-results
          path: strictswift-report.json
```

#### Advanced Workflow with Caching

```yaml
name: StrictSwift Analysis

on:
  push:
    branches: [main, develop]
  pull_request:
    branches: [main, develop]

jobs:
  analyze:
    name: StrictSwift Analysis
    runs-on: macos-latest
    
    steps:
      - name: Checkout code
        uses: actions/checkout@v4
        with:
          fetch-depth: 0  # Full history for baseline
      
      - name: Setup Swift
        uses: swift-actions/setup-swift@v1
        with:
          swift-version: '5.9'
      
      - name: Cache StrictSwift
        uses: actions/cache@v3
        with:
          path: |
            ~/.strictswift-cache
            .strictswift-cache
          key: strictswift-${{ runner.os }}-${{ hashFiles('**/*.swift') }}
          restore-keys: |
            strictswift-${{ runner.os }}-
      
      - name: Install StrictSwift
        run: |
          brew tap yourusername/strictswift
          brew install strictswift
      
      - name: Run StrictSwift
        run: |
          strictswift check Sources/ \
            --format github-actions \
            --baseline .strictswift-baseline.json \
            --exit-code \
            --max-jobs 4
        env:
          STRICTSWIFT_CACHE_DIR: .strictswift-cache
      
      - name: Generate Report
        if: always()
        run: |
          strictswift check Sources/ \
            --format json \
            --output strictswift-report.json
      
      - name: Upload Report
        if: always()
        uses: actions/upload-artifact@v3
        with:
          name: strictswift-results
          path: strictswift-report.json
      
      - name: Comment on PR
        if: github.event_name == 'pull_request'
        uses: actions/github-script@v6
        with:
          script: |
            const fs = require('fs');
            const report = JSON.parse(fs.readFileSync('strictswift-report.json', 'utf8'));
            const summary = `## StrictSwift Analysis
            
            - Errors: ${report.summary.errors}
            - Warnings: ${report.summary.warnings}
            - Suggestions: ${report.summary.suggestions}
            
            ${report.summary.errors > 0 ? '❌ Analysis failed' : '✅ Analysis passed'}`;
            
            github.rest.issues.createComment({
              issue_number: context.issue.number,
              owner: context.repo.owner,
              repo: context.repo.repo,
              body: summary
            });
```

#### Incremental Analysis (PR only)

Analyze only changed files in PRs:

```yaml
- name: Get changed files
  id: changed-files
  uses: tj-actions/changed-files@v40
  with:
    files: |
      **/*.swift

- name: Run StrictSwift on changed files
  if: steps.changed-files.outputs.any_changed == 'true'
  run: |
    echo "${{ steps.changed-files.outputs.all_changed_files }}" | \
      xargs strictswift check --format github-actions --exit-code
```

---

### GitLab CI

Create `.gitlab-ci.yml`:

```yaml
stages:
  - analyze

strictswift:
  stage: analyze
  image: swift:5.9
  before_script:
    # Install StrictSwift
    - apt-get update && apt-get install -y curl
    - curl -L https://github.com/yourusername/strictswift/releases/latest/download/strictswift-linux.tar.gz | tar xz
    - mv strictswift /usr/local/bin/
  script:
    - strictswift check Sources/ --format gitlab-ci --exit-code
  artifacts:
    reports:
      codequality: strictswift-report.json
    paths:
      - strictswift-report.json
    expire_in: 30 days
  cache:
    key: strictswift-${CI_COMMIT_REF_SLUG}
    paths:
      - .strictswift-cache/
  only:
    - branches
    - merge_requests
```

#### With Code Quality Report

```yaml
strictswift:
  stage: analyze
  image: swift:5.9
  before_script:
    - apt-get update && apt-get install -y curl
    - curl -L https://github.com/yourusername/strictswift/releases/latest/download/strictswift-linux.tar.gz | tar xz
    - mv strictswift /usr/local/bin/
  script:
    - strictswift check Sources/ --format gitlab-codequality --output gl-code-quality-report.json
  artifacts:
    reports:
      codequality: gl-code-quality-report.json
  allow_failure: true
```

---

### Jenkins

Create `Jenkinsfile`:

```groovy
pipeline {
    agent {
        label 'macos'
    }
    
    stages {
        stage('Setup') {
            steps {
                sh 'brew install strictswift'
            }
        }
        
        stage('Analyze') {
            steps {
                sh '''
                    strictswift check Sources/ \
                        --format checkstyle \
                        --output strictswift-results.xml
                '''
            }
        }
        
        stage('Report') {
            steps {
                recordIssues(
                    tool: checkStyle(pattern: 'strictswift-results.xml'),
                    qualityGates: [[threshold: 1, type: 'TOTAL', unstable: false]]
                )
            }
        }
    }
    
    post {
        always {
            archiveArtifacts artifacts: 'strictswift-results.xml', fingerprint: true
        }
    }
}
```

#### Parallel Analysis

```groovy
stage('Analyze') {
    parallel {
        stage('Safety Rules') {
            steps {
                sh 'strictswift check Sources/ --rules-category safety --format checkstyle --output safety.xml'
            }
        }
        stage('Concurrency Rules') {
            steps {
                sh 'strictswift check Sources/ --rules-category concurrency --format checkstyle --output concurrency.xml'
            }
        }
        stage('Architecture Rules') {
            steps {
                sh 'strictswift check Sources/ --rules-category architecture --format checkstyle --output architecture.xml'
            }
        }
    }
}
```

---

### Bitrise

Add step to `bitrise.yml`:

```yaml
workflows:
  primary:
    steps:
      - activate-ssh-key@4: {}
      - git-clone@8: {}
      
      - script@1:
          title: Install StrictSwift
          inputs:
            - content: |
                #!/bin/bash
                brew tap yourusername/strictswift
                brew install strictswift
      
      - script@1:
          title: Run StrictSwift Analysis
          inputs:
            - content: |
                #!/bin/bash
                set -ex
                strictswift check Sources/ \
                  --format json \
                  --output $BITRISE_DEPLOY_DIR/strictswift-report.json \
                  --exit-code
      
      - deploy-to-bitrise-io@2:
          inputs:
            - deploy_path: $BITRISE_DEPLOY_DIR/strictswift-report.json
```

---

### CircleCI

Create `.circleci/config.yml`:

```yaml
version: 2.1

jobs:
  analyze:
    macos:
      xcode: 15.0.0
    steps:
      - checkout
      
      - restore_cache:
          keys:
            - strictswift-v1-{{ checksum ".strictswift.yml" }}
            - strictswift-v1-
      
      - run:
          name: Install StrictSwift
          command: |
            brew tap yourusername/strictswift
            brew install strictswift
      
      - run:
          name: Run Analysis
          command: |
            strictswift check Sources/ \
              --format junit \
              --output test-results/strictswift.xml \
              --exit-code
      
      - save_cache:
          key: strictswift-v1-{{ checksum ".strictswift.yml" }}
          paths:
            - .strictswift-cache
      
      - store_test_results:
          path: test-results
      
      - store_artifacts:
          path: test-results/strictswift.xml

workflows:
  version: 2
  analyze:
    jobs:
      - analyze
```

---

## Git Hooks

### Pre-commit

Analyze staged files before commit.

#### Using pre-commit Framework

Install `pre-commit`:

```bash
pip install pre-commit
```

Create `.pre-commit-config.yaml`:

```yaml
repos:
  - repo: local
    hooks:
      - id: strictswift
        name: StrictSwift Analysis
        entry: strictswift check --format terminal --exit-code
        language: system
        types: [swift]
        pass_filenames: true
        stages: [commit]
```

Install hook:

```bash
pre-commit install
```

#### Manual Hook

Create `.git/hooks/pre-commit`:

```bash
#!/bin/bash

# Get staged Swift files
STAGED_FILES=$(git diff --cached --name-only --diff-filter=ACM | grep "\.swift$")

if [ -z "$STAGED_FILES" ]; then
    exit 0
fi

# Run StrictSwift on staged files
echo "Running StrictSwift analysis..."
echo "$STAGED_FILES" | xargs strictswift check \
    --format terminal \
    --severity error \
    --exit-code

EXIT_CODE=$?

if [ $EXIT_CODE -ne 0 ]; then
    echo ""
    echo "❌ StrictSwift analysis failed. Commit aborted."
    echo "To commit anyway, use: git commit --no-verify"
    exit 1
fi

echo "✅ StrictSwift analysis passed"
exit 0
```

Make executable:

```bash
chmod +x .git/hooks/pre-commit
```

#### Fast Pre-commit (Safety Only)

Check only critical rules for speed:

```bash
#!/bin/bash

STAGED_FILES=$(git diff --cached --name-only --diff-filter=ACM | grep "\.swift$")

if [ -z "$STAGED_FILES" ]; then
    exit 0
fi

echo "Running fast StrictSwift checks..."
echo "$STAGED_FILES" | xargs strictswift check \
    --rules force_unwrap,force_try,force-cast,hardcoded_secrets \
    --format terminal \
    --exit-code

if [ $? -ne 0 ]; then
    echo "❌ Critical issues found. Commit aborted."
    exit 1
fi

echo "✅ Fast checks passed"
exit 0
```

---

### Pre-push

Analyze all changes before push.

Create `.git/hooks/pre-push`:

```bash
#!/bin/bash

# Get branch being pushed
BRANCH=$(git rev-parse --abbrev-ref HEAD)
REMOTE_BRANCH="$1/$BRANCH"

# Get commits being pushed
if git rev-parse --verify "$REMOTE_BRANCH" >/dev/null 2>&1; then
    RANGE="$REMOTE_BRANCH..HEAD"
else
    # First push of branch
    RANGE="HEAD"
fi

# Get changed files in commits
CHANGED_FILES=$(git diff --name-only --diff-filter=ACM "$RANGE" | grep "\.swift$")

if [ -z "$CHANGED_FILES" ]; then
    echo "No Swift files changed"
    exit 0
fi

echo "Running StrictSwift analysis on changed files..."
echo "$CHANGED_FILES" | xargs strictswift check \
    --format terminal \
    --exit-code

if [ $? -ne 0 ]; then
    echo ""
    echo "❌ StrictSwift analysis failed. Push aborted."
    echo "To push anyway, use: git push --no-verify"
    exit 1
fi

echo "✅ StrictSwift analysis passed"
exit 0
```

Make executable:

```bash
chmod +x .git/hooks/pre-push
```

---

### Commit Message Validation

Add violation count to commit message:

Create `.git/hooks/prepare-commit-msg`:

```bash
#!/bin/bash

COMMIT_MSG_FILE=$1
COMMIT_SOURCE=$2

# Skip if amending or message provided
if [ "$COMMIT_SOURCE" = "message" ] || [ "$COMMIT_SOURCE" = "commit" ]; then
    exit 0
fi

# Run analysis
RESULT=$(strictswift check Sources/ --format summary 2>&1)
ERRORS=$(echo "$RESULT" | grep -o "[0-9]* errors" | grep -o "[0-9]*")
WARNINGS=$(echo "$RESULT" | grep -o "[0-9]* warnings" | grep -o "[0-9]*")

# Append to commit message
if [ -n "$ERRORS" ] || [ -n "$WARNINGS" ]; then
    echo "" >> "$COMMIT_MSG_FILE"
    echo "StrictSwift: $ERRORS errors, $WARNINGS warnings" >> "$COMMIT_MSG_FILE"
fi
```

---

## Build System Integration

### Swift Package Manager

Add to `Package.swift`:

```swift
// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MyPackage",
    products: [
        .library(name: "MyPackage", targets: ["MyPackage"]),
    ],
    targets: [
        .target(name: "MyPackage"),
        .testTarget(
            name: "MyPackageTests",
            dependencies: ["MyPackage"]
        ),
        
        // StrictSwift plugin
        .plugin(
            name: "StrictSwiftPlugin",
            capability: .buildTool(),
            dependencies: ["StrictSwiftCLI"]
        ),
    ]
)
```

Create `Plugins/StrictSwiftPlugin/plugin.swift`:

```swift
import PackagePlugin

@main
struct StrictSwiftPlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) async throws -> [Command] {
        let inputFiles = target.sourceModule?.sourceFiles.map(\.path) ?? []
        
        return [
            .prebuildCommand(
                displayName: "StrictSwift Analysis",
                executable: try context.tool(named: "strictswift").path,
                arguments: [
                    "check",
                    target.directory,
                    "--format", "xcode"
                ],
                outputFilesDirectory: context.pluginWorkDirectory
            )
        ]
    }
}
```

---

### Xcode Build Phases

See [Xcode Integration](#xcode) above for build phase setup.

---

### CocoaPods

Add to `Podfile`:

```ruby
# Podfile
post_install do |installer|
  # Run StrictSwift after pod install
  system("strictswift check Pods/ --format terminal || true")
end
```

---

### Carthage

Add script in project that uses Carthage dependencies:

```bash
#!/bin/bash
# scripts/analyze-carthage.sh

strictswift check Carthage/Checkouts/ \
    --format terminal \
    --severity warning
```

---

## LSP Integration

StrictSwift provides a Language Server Protocol implementation for real-time analysis.

### Starting LSP Server

```bash
# Start LSP server
strictswift lsp

# With custom config
strictswift lsp --config .strictswift.yml

# With logging
strictswift lsp --log-file strictswift-lsp.log --log-level debug
```

### Editor Configuration

#### VS Code

The StrictSwift extension automatically manages the LSP server.

#### Neovim (nvim-lspconfig)

Add to `init.lua`:

```lua
local lspconfig = require('lspconfig')

lspconfig.strictswift.setup{
  cmd = { 'strictswift', 'lsp' },
  filetypes = { 'swift' },
  root_dir = lspconfig.util.root_pattern('.strictswift.yml', '.git'),
  settings = {
    strictswift = {
      configFile = '.strictswift.yml',
      onSave = true,
    }
  }
}
```

#### Emacs (lsp-mode)

Add to `.emacs` or `init.el`:

```elisp
(require 'lsp-mode)

(add-to-list 'lsp-language-id-configuration '(swift-mode . "swift"))

(lsp-register-client
 (make-lsp-client
  :new-connection (lsp-stdio-connection '("strictswift" "lsp"))
  :major-modes '(swift-mode)
  :server-id 'strictswift
  :initialization-options '((configFile . ".strictswift.yml"))))
```

---

## Output Formats

StrictSwift supports multiple output formats for different tools.

### Terminal (Human-Readable)

```bash
strictswift check Sources/ --format terminal
```

**Output:**
```
Sources/MyFile.swift:42:10: error: Force unwrap detected [force_unwrap]
    let name = user.name!
               ~~~~~~~~~^

Sources/MyFile.swift:105:1: warning: Class exceeds line threshold (520 > 500) [god_class]
class MassiveViewController: UIViewController {
^

Summary: 1 error, 1 warning, 0 suggestions in 25 files
```

---

### JSON

```bash
strictswift check Sources/ --format json --output report.json
```

**Output:**
```json
{
  "version": "1.0",
  "timestamp": "2025-12-10T10:00:00Z",
  "summary": {
    "files": 25,
    "errors": 1,
    "warnings": 1,
    "suggestions": 0
  },
  "violations": [
    {
      "rule": "force_unwrap",
      "severity": "error",
      "message": "Force unwrap detected",
      "file": "Sources/MyFile.swift",
      "line": 42,
      "column": 10,
      "length": 10,
      "code": "let name = user.name!"
    }
  ]
}
```

---

### Xcode

```bash
strictswift check Sources/ --format xcode
```

**Output:**
```
/Path/To/Project/Sources/MyFile.swift:42:10: error: Force unwrap detected [force_unwrap]
/Path/To/Project/Sources/MyFile.swift:105:1: warning: Class exceeds line threshold [god_class]
```

---

### Checkstyle XML

```bash
strictswift check Sources/ --format checkstyle --output checkstyle.xml
```

**Output:**
```xml
<?xml version="1.0" encoding="UTF-8"?>
<checkstyle version="1.0">
  <file name="Sources/MyFile.swift">
    <error line="42" column="10" severity="error" message="Force unwrap detected" source="force_unwrap"/>
    <error line="105" column="1" severity="warning" message="Class exceeds line threshold" source="god_class"/>
  </file>
</checkstyle>
```

---

### JUnit XML

```bash
strictswift check Sources/ --format junit --output junit.xml
```

**Output:**
```xml
<?xml version="1.0" encoding="UTF-8"?>
<testsuites>
  <testsuite name="strictswift" tests="25" failures="2" errors="1">
    <testcase classname="Sources.MyFile" name="force_unwrap">
      <failure message="Force unwrap detected" type="error">
        Line 42: let name = user.name!
      </failure>
    </testcase>
  </testsuite>
</testsuites>
```

---

### GitHub Actions

```bash
strictswift check Sources/ --format github-actions
```

**Output:**
```
::error file=Sources/MyFile.swift,line=42,col=10::Force unwrap detected [force_unwrap]
::warning file=Sources/MyFile.swift,line=105,col=1::Class exceeds line threshold [god_class]
```

---

### GitLab CI

```bash
strictswift check Sources/ --format gitlab-ci
```

**Output (stdout):**
```
Sources/MyFile.swift:42: error: Force unwrap detected [force_unwrap]
```

---

### GitLab Code Quality

```bash
strictswift check Sources/ --format gitlab-codequality --output gl-code-quality-report.json
```

**Output:**
```json
[
  {
    "description": "Force unwrap detected",
    "severity": "major",
    "fingerprint": "abc123def456",
    "location": {
      "path": "Sources/MyFile.swift",
      "lines": {
        "begin": 42
      }
    }
  }
]
```

---

## Best Practices

### Incremental Adoption

1. **Start with Baseline**
```bash
# Create baseline of existing violations
strictswift baseline create Sources/ --output .strictswift-baseline.json

# Only show new violations
strictswift check Sources/ --baseline .strictswift-baseline.json
```

2. **Enable Rules Gradually**
```yaml
# .strictswift.yml - Week 1
profile: app-relaxed
rules:
  force_unwrap:
    severity: error
```

```yaml
# .strictswift.yml - Week 2
profile: app-relaxed
rules:
  force_unwrap:
    severity: error
  force_try:
    severity: error
  weak-self-capture:
    severity: warning
```

3. **Fix by Priority**
```bash
# Fix critical issues first
strictswift check Sources/ --severity error

# Then warnings
strictswift check Sources/ --severity warning

# Finally suggestions
strictswift check Sources/ --severity suggestion
```

### Performance Optimization

1. **Parallel Analysis**
```yaml
maxJobs: 16  # Use all CPU cores
advanced:
  parallelAnalysis: true
```

2. **Cache Results**
```yaml
advanced:
  cacheResults: true
  cacheDirectory: .strictswift-cache/
  incrementalAnalysis: true
```

3. **Skip Large Files**
```yaml
advanced:
  skipLargeFiles: true
  maxFileSizeKB: 50
```

4. **Analyze Changed Files Only (CI)**
```bash
# Only check files changed in PR
git diff --name-only origin/main...HEAD | \
  grep "\.swift$" | \
  xargs strictswift check --format github-actions
```

### CI Optimization

1. **Fast Feedback**
```yaml
# CI: Fast safety checks only
profile: critical-core
semanticMode: none
rules:
  enabled: false  # Disable all
  force_unwrap:
    enabled: true
  force_try:
    enabled: true
  hardcoded_secrets:
    enabled: true
```

2. **Detailed Nightly Builds**
```yaml
# Nightly: Full analysis
profile: library-strict
semanticMode: full
advanced:
  useEnhancedRules: true
```

### Developer Experience

1. **Auto-fix on Save**
```json
{
  "strictswift.autofix.onSave": true,
  "strictswift.autofix.confidence": "safe"
}
```

2. **Selective Analysis**
```bash
# Only analyze specific categories
strictswift check Sources/ --category safety,concurrency

# Only specific rules
strictswift check Sources/ --rules force_unwrap,weak-self-capture
```

3. **Explain Violations**
```bash
# Get detailed explanation
strictswift explain force_unwrap

# Show examples
strictswift explain force_unwrap --examples
```

---

## Troubleshooting

### Common Issues

**Issue: "StrictSwift not found"**
```bash
# Verify installation
which strictswift

# Reinstall
brew reinstall strictswift
```

**Issue: "Configuration file not found"**
```bash
# Show effective config
strictswift config show

# Validate config
strictswift config validate
```

**Issue: "Analysis too slow"**
```yaml
# Optimize configuration
maxJobs: 16
semanticMode: none
advanced:
  incrementalAnalysis: true
  skipLargeFiles: true
```

**Issue: "Too many violations"**
```bash
# Use baseline
strictswift baseline create Sources/

# Or start with relaxed profile
echo "profile: app-relaxed" > .strictswift.yml
```

---

## Additional Resources

- **README.md** - Installation and quick start
- **Documentation/RuleReference.md** - Complete rule documentation
- **Documentation/Configuration.md** - Full YAML reference
- **RulesRoadmap.md** - Rule implementation status
- **.github/copilot-rules-reference.md** - AI agent guide

---

**Questions or Issues?**  
- GitHub Issues: https://github.com/yourusername/StrictSwift/issues
- Discussions: https://github.com/yourusername/StrictSwift/discussions
