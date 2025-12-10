# StrictSwift Rule Reference

Complete reference for all 73 rules with detailed descriptions, configuration options, and examples.

**Last Updated:** December 2025  
**Version:** 1.0

---

## Table of Contents

- [Safety Rules (15)](#safety-rules)
- [Concurrency Rules (13)](#concurrency-rules)
- [Memory Management Rules (6)](#memory-management-rules)
- [Architectural Rules (16)](#architectural-rules)
- [Complexity Rules (5)](#complexity-rules)
- [Performance Rules (12)](#performance-rules)
- [Security Rules (4)](#security-rules)
- [Testing Rules (4)](#testing-rules)
- [Configuration Reference](#configuration-reference)
- [Autofix System](#autofix-system)

---

## Safety Rules

### force_unwrap

**Category:** Safety  
**Default Severity:** Error  
**Autofix:** ✅ Safe  
**Enabled by Default:** Yes

**Description:**  
Detects force unwrapping (`!`) of optional values that can crash at runtime.

**Why This Matters:**  
Force unwraps cause immediate crashes if the value is nil. This is one of the most common sources of production crashes in Swift applications.

**Common Patterns:**
```swift
// ❌ Violations
let name = user.name!
let item = array[0]!
let value = dictionary["key"]!
let result = try! riskyOperation()
```

**How to Fix:**
```swift
// ✅ Guard with early return
guard let name = user.name else { return }
use(name)

// ✅ If-let binding
if let name = user.name {
    use(name)
}

// ✅ Nil coalescing
let name = user.name ?? "Unknown"

// ✅ Optional chaining
user.name?.isEmpty
```

**Autofix Behavior:**  
Converts `value!` to `value ?? <#default#>` with a placeholder for the default value.

**Configuration:**
```yaml
rules:
  force_unwrap:
    enabled: true
    severity: error
    exclude_test_files: false
```

**Related Rules:** `force_try`, `force-cast`, `swallowed_error`

---

### force_try

**Category:** Safety  
**Default Severity:** Error  
**Autofix:** ✅ Safe  
**Enabled by Default:** Yes

**Description:**  
Detects `try!` expressions that crash on errors instead of handling them properly.

**Why This Matters:**  
Using `try!` crashes the app when the operation throws an error. Proper error handling provides better user experience and helps diagnose issues.

**Common Patterns:**
```swift
// ❌ Violations
let data = try! JSONDecoder().decode(Model.self, from: json)
try! FileManager.default.removeItem(at: url)
let result = try! networkCall()
```

**How to Fix:**
```swift
// ✅ Optional try
if let data = try? JSONDecoder().decode(Model.self, from: json) {
    use(data)
}

// ✅ Do-catch
do {
    let data = try JSONDecoder().decode(Model.self, from: json)
    use(data)
} catch {
    logger.error("Decoding failed: \(error)")
    showError(error)
}

// ✅ Propagate error
func loadModel() throws -> Model {
    try JSONDecoder().decode(Model.self, from: json)
}
```

**Autofix Behavior:**  
Converts `try! expr` to `try? expr` for safer handling.

**Configuration:**
```yaml
rules:
  force_try:
    enabled: true
    severity: error
    exclude_test_files: true  # Allow in tests
```

**Related Rules:** `force_unwrap`, `swallowed_error`, `concealed-error`

---

### force-cast

**Category:** Safety  
**Default Severity:** Error  
**Autofix:** ✅ Safe  
**Enabled by Default:** Yes

**Description:**  
Detects force casting (`as!`) that can crash at runtime if the cast fails.

**Why This Matters:**  
Force casts crash when the type conversion fails. Conditional casting with `as?` provides a safe alternative.

**Common Patterns:**
```swift
// ❌ Violations
let vc = segue.destination as! DetailViewController
let number = value as! Int
let dict = jsonObject as! [String: Any]
```

**How to Fix:**
```swift
// ✅ Guard with conditional cast
guard let vc = segue.destination as? DetailViewController else { return }
use(vc)

// ✅ If-let with cast
if let number = value as? Int {
    process(number)
}

// ✅ Nil coalescing with default
let vc = segue.destination as? DetailViewController ?? defaultVC
```

**Autofix Behavior:**  
Converts `value as! Type` to `value as? Type ?? <#default#>` with placeholder.

**Configuration:**
```yaml
rules:
  force-cast:
    enabled: true
    severity: error
    autofixConfidence: safe  # safe, suggested, experimental
```

**Related Rules:** `force_unwrap`, `dynamic-cast`

---

### fatal_error

**Category:** Safety  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Detects use of `fatalError()` in production code.

**Why This Matters:**  
`fatalError()` intentionally crashes the app. Production code should handle errors gracefully rather than crashing.

**Common Patterns:**
```swift
// ❌ Violations
func processPayment() {
    fatalError("Not implemented")
}

default:
    fatalError("Unexpected case")
```

**How to Fix:**
```swift
// ✅ Throw error
func processPayment() throws {
    throw PaymentError.notImplemented
}

// ✅ Handle all cases
switch result {
case .success:
    handleSuccess()
case .failure:
    handleFailure()
}

// ✅ Precondition for programmer errors
precondition(array.count > 0, "Array must not be empty")
```

**Configuration:**
```yaml
rules:
  fatal_error:
    enabled: true
    severity: warning
    exclude_test_files: true
```

**Related Rules:** `force_unwrap`, `force_try`

---

### swallowed_error

**Category:** Safety  
**Default Severity:** Warning  
**Autofix:** ✅ Safe  
**Enabled by Default:** Yes

**Description:**  
Detects `try?` expressions where the error is silently ignored without checking the result.

**Why This Matters:**  
Silent error suppression makes debugging impossible and hides failures from users.

**Common Patterns:**
```swift
// ❌ Violations
try? saveToDatabase(data)  // Ignores failure
let _ = try? networkCall()  // Silent failure
```

**How to Fix:**
```swift
// ✅ Check result
if let result = try? saveToDatabase(data) {
    logger.info("Saved successfully")
} else {
    logger.error("Save failed")
    showErrorAlert()
}

// ✅ Do-catch for proper handling
do {
    try saveToDatabase(data)
} catch {
    logger.error("Save failed: \(error)")
    showErrorAlert(error)
}
```

**Autofix Behavior:**  
Wraps `try?` in an if-let that logs the failure case.

**Configuration:**
```yaml
rules:
  swallowed_error:
    enabled: true
    severity: warning
```

**Related Rules:** `concealed-error`, `force_try`

---

### concealed-error

**Category:** Safety  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Detects errors caught but not properly logged or handled.

**Why This Matters:**  
Empty catch blocks hide errors, making debugging and monitoring impossible.

**Common Patterns:**
```swift
// ❌ Violations
do {
    try performCriticalOperation()
} catch {
    // Silent failure
}

do {
    try fetchData()
} catch {
    print("Error")  // Insufficient logging
}
```

**How to Fix:**
```swift
// ✅ Log and handle
do {
    try performCriticalOperation()
} catch {
    logger.error("Operation failed", error: error)
    showUserError(error)
}

// ✅ Log and propagate
do {
    try performCriticalOperation()
} catch {
    logger.error("Critical failure", error: error)
    throw error
}
```

**Configuration:**
```yaml
rules:
  concealed-error:
    enabled: true
    severity: warning
    require_logging: true
```

**Related Rules:** `swallowed_error`, `sensitive_logging`

---

### try-optional-usage

**Category:** Safety  
**Default Severity:** Suggestion  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Warns about excessive use of `try?` in critical code paths.

**Why This Matters:**  
Overuse of `try?` can hide important errors. Critical operations should have explicit error handling.

**Configuration:**
```yaml
rules:
  try-optional-usage:
    enabled: true
    severity: suggestion
    threshold: 3  # Warn if more than 3 try? in function
```

---

### mutable_static

**Category:** Safety  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Detects mutable static or global variables (thread safety risk).

**Why This Matters:**  
Mutable global state creates data races and makes testing difficult.

**Common Patterns:**
```swift
// ❌ Violations
static var sharedInstance: Manager?
var globalCounter = 0
```

**How to Fix:**
```swift
// ✅ Actor for thread safety
actor Manager {
    static let shared = Manager()
}

// ✅ Immutable
static let shared = Manager()

// ✅ Thread-local
@ThreadLocal static var current: Context?
```

**Configuration:**
```yaml
rules:
  mutable_static:
    enabled: true
    severity: warning
```

---

### resource_leak

**Category:** Safety  
**Default Severity:** Warning  
**Autofix:** ✅ Safe  
**Enabled by Default:** Yes

**Description:**  
Detects unclosed resources like file handles and database connections.

**Why This Matters:**  
Resource leaks can exhaust system resources and cause crashes.

**Common Patterns:**
```swift
// ❌ Violations
let handle = FileHandle(forReadingAtPath: path)
// Forgot to close
```

**How to Fix:**
```swift
// ✅ Defer cleanup
let handle = FileHandle(forReadingAtPath: path)
defer { try? handle.close() }

// ✅ Use with closure
try withFileHandle(at: path) { handle in
    // Automatically closed
}
```

**Autofix Behavior:**  
Adds `defer { resource.close() }` after resource creation.

**Configuration:**
```yaml
rules:
  resource_leak:
    enabled: true
    severity: warning
    track_resources: [FileHandle, Database, URLSession]
```

---

### print_in_production

**Category:** Safety  
**Default Severity:** Warning  
**Autofix:** ✅ Safe  
**Enabled by Default:** Yes

**Description:**  
Flags `print()` statements in production code.

**Why This Matters:**  
`print()` bypasses logging infrastructure and can't be disabled in production.

**Common Patterns:**
```swift
// ❌ Violations
print("User logged in: \(username)")
print("Debug: \(data)")
```

**How to Fix:**
```swift
// ✅ Use proper logging
logger.info("User logged in: \(username)")
os_log("Data: %@", log: .default, type: .debug, data)

// ✅ Debug-only prints
#if DEBUG
print("Debug: \(data)")
#endif
```

**Autofix Behavior:**  
Converts `print(msg)` to `logger.info(msg)` or wraps in `#if DEBUG`.

**Configuration:**
```yaml
rules:
  print_in_production:
    enabled: true
    severity: warning
    exclude_test_files: true
```

---

### unimplemented-code

**Category:** Safety  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Detects TODO, FIXME, and placeholder implementations.

**Why This Matters:**  
Unfinished code shouldn't reach production.

**Common Patterns:**
```swift
// ❌ Violations
// TODO: Implement error handling
func process() {
    fatalError("Not implemented")
}
```

**Configuration:**
```yaml
rules:
  unimplemented-code:
    enabled: true
    severity: warning
    patterns: [TODO, FIXME, XXX, HACK]
```

---

### deprecated-api

**Category:** Safety  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Flags usage of deprecated APIs with available replacements.

**Configuration:**
```yaml
rules:
  deprecated-api:
    enabled: true
    severity: warning
```

---

### unsafe-documentation

**Category:** Safety  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Detects `// unsafe:` comments that require proper documentation.

**Why This Matters:**  
Unsafe code needs documentation explaining why it's necessary and what invariants must be maintained.

**Configuration:**
```yaml
rules:
  unsafe-documentation:
    enabled: true
    severity: warning
    require_rationale: true
```

---

### unowned-capture

**Category:** Safety  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Flags unsafe `unowned` captures in closures.

**Why This Matters:**  
`unowned` crashes if the object is deallocated. Use `weak` unless lifetime is guaranteed.

**Common Patterns:**
```swift
// ❌ Violation
networkManager.fetch { [unowned self] in
    self.process()  // Crashes if self deallocated
}
```

**How to Fix:**
```swift
// ✅ Use weak
networkManager.fetch { [weak self] in
    guard let self = self else { return }
    self.process()
}

// ✅ Use unowned only if lifetime guaranteed
timer = Timer.scheduledTimer { [unowned self] _ in
    self.update()  // OK if timer invalidated before dealloc
}
```

**Configuration:**
```yaml
rules:
  unowned-capture:
    enabled: true
    severity: warning
```

---

### dynamic-cast

**Category:** Safety  
**Default Severity:** Suggestion  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Warns about unsafe dynamic casting patterns.

**Configuration:**
```yaml
rules:
  dynamic-cast:
    enabled: true
    severity: suggestion
```

---

## Concurrency Rules

### data_race

**Category:** Concurrency  
**Default Severity:** Error  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Detects unsafe shared mutable state across concurrency boundaries.

**Why This Matters:**  
Data races cause crashes, corruption, and unpredictable behavior.

**Common Patterns:**
```swift
// ❌ Violation
class Counter {
    var count = 0  // Data race!
    func increment() {
        count += 1  // Unsafe from multiple threads
    }
}
```

**How to Fix:**
```swift
// ✅ Use actor
actor Counter {
    var count = 0
    func increment() {
        count += 1  // Safe - actor serialization
    }
}

// ✅ MainActor for UI
@MainActor
class ViewModel {
    var data: [Item] = []  // Safe on main thread
}
```

**Configuration:**
```yaml
rules:
  data_race:
    enabled: true
    severity: error
    require_sendable: true
```

**Related Rules:** `actor_isolation`, `non_sendable_capture`

---

### actor-reentrancy-issue

**Category:** Concurrency  
**Default Severity:** Warning  
**Autofix:** ✅ Suggested  
**Enabled by Default:** Yes

**Description:**  
Detects actor reentrancy issues where state may change around suspension points.

**Why This Matters:**  
Actor state can change during `await`, leading to using stale values.

**Common Patterns:**
```swift
// ❌ Violation
actor Counter {
    var value = 0
    func increment() async {
        let old = value
        await Task.yield()  // State may change!
        value = old + 1  // Uses stale value
    }
}
```

**How to Fix:**
```swift
// ✅ Extract before await (autofix provides)
actor Counter {
    var value = 0
    func increment() async {
        let localValue = self.value  // Capture first
        let old = localValue
        await Task.yield()
        value = old + 1
    }
}

// ✅ Avoid suspension in critical section
actor Counter {
    var value = 0
    func increment() {
        value += 1  // No suspension
    }
}
```

**Autofix Behavior:**  
Extracts actor property to local variable before first await.

**Configuration:**
```yaml
rules:
  actor-reentrancy-issue:
    enabled: true
    severity: warning
    autofixConfidence: suggested
```

**Related Rules:** `data_race`, `critical-section-await`

---

### fire-and-forget-task

**Category:** Concurrency  
**Default Severity:** Warning  
**Autofix:** ✅ Safe  
**Enabled by Default:** Yes

**Description:**  
Detects fire-and-forget Task patterns that may fail silently.

**Why This Matters:**  
Unhandled Tasks hide errors and provide no way to track completion.

**Common Patterns:**
```swift
// ❌ Violations
Task {
    await sendAnalytics()  // Errors ignored
}

func loadData() {
    Task {
        let data = await api.fetch()
        process(data)
    }
}
```

**How to Fix:**
```swift
// ✅ Acknowledge intent (autofix provides)
let _ = Task {
    await sendAnalytics()
}

// ✅ Store task reference
let task = Task {
    await sendAnalytics()
}
tasks.append(task)

// ✅ Use structured concurrency
async let analytics = sendAnalytics()
await analytics
```

**Autofix Behavior:**  
Wraps with `let _ = Task { }` to acknowledge fire-and-forget intent.

**Configuration:**
```yaml
rules:
  fire-and-forget-task:
    enabled: true
    severity: warning
    autofixConfidence: safe
```

**Related Rules:** `unstructured_task`, `task-detached`

---

### weak-self-capture

**Category:** Concurrency  
**Default Severity:** Warning  
**Autofix:** ✅ Safe  
**Enabled by Default:** Yes

**Description:**  
Detects missing `[weak self]` in escaping closures.

**Why This Matters:**  
Strong self captures cause retain cycles and memory leaks.

**Common Patterns:**
```swift
// ❌ Violations
networkManager.fetch { result in
    self.process(result)  // Retain cycle!
}

UIView.animate(withDuration: 0.3) {
    self.view.alpha = 0  // Retain cycle!
}
```

**How to Fix:**
```swift
// ✅ Autofix adds weak self
networkManager.fetch { [weak self] result in
    guard let self = self else { return }
    self.process(result)
}

UIView.animate(withDuration: 0.3) { [weak self] in
    self?.view.alpha = 0
}
```

**Autofix Behavior:**  
Inserts `[weak self]` into closure capture list.

**Configuration:**
```yaml
rules:
  weak-self-capture:
    enabled: true
    severity: warning
    autofixConfidence: safe
```

**Related Rules:** `weak_delegate`, `combine_retain_cycle`

---

### non_sendable_capture

**Category:** Concurrency  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Flags closures/tasks capturing non-Sendable types across isolation boundaries.

**Why This Matters:**  
Non-Sendable captures in concurrent contexts cause data races.

**Common Patterns:**
```swift
// ❌ Violation
class NonSendableData { var value = 0 }

Task {
    let data = NonSendableData()
    await someOperation()
    print(data.value)  // Non-Sendable in async context
}
```

**How to Fix:**
```swift
// ✅ Make type Sendable
final class SendableData: @unchecked Sendable {
    private let lock = NSLock()
    private var _value = 0
    var value: Int {
        lock.withLock { _value }
    }
}

// ✅ Use actor
actor DataManager {
    var value = 0
}
```

**Configuration:**
```yaml
rules:
  non_sendable_capture:
    enabled: true
    severity: warning
```

**Related Rules:** `data_race`, `actor_isolation`

---

### actor_isolation

**Category:** Concurrency  
**Default Severity:** Error  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Detects actor isolation violations (missing `await`).

**Why This Matters:**  
Accessing actor-isolated members without await bypasses actor protection.

**Common Patterns:**
```swift
// ❌ Violation
actor Counter {
    var value = 0
}

func update(counter: Counter) {
    counter.value += 1  // Missing await!
}
```

**How to Fix:**
```swift
// ✅ Add await
func update(counter: Counter) async {
    await counter.increment()
}
```

**Configuration:**
```yaml
rules:
  actor_isolation:
    enabled: true
    severity: error
```

---

### mainactor_blocking

**Category:** Concurrency  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Flags long-running synchronous code on MainActor.

**Why This Matters:**  
Blocking the main thread freezes the UI.

**Common Patterns:**
```swift
// ❌ Violation
@MainActor
func processLargeFile() {
    for item in millionItems {  // Blocks UI!
        process(item)
    }
}
```

**How to Fix:**
```swift
// ✅ Move to background
func processLargeFile() async {
    await Task.detached {
        for item in millionItems {
            process(item)
        }
    }.value
}
```

**Configuration:**
```yaml
rules:
  mainactor_blocking:
    enabled: true
    severity: warning
    threshold_ms: 16  # One frame at 60fps
```

---

### main-thread-ui

**Category:** Concurrency  
**Default Severity:** Error  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Ensures UI updates happen on the main thread.

**Configuration:**
```yaml
rules:
  main-thread-ui:
    enabled: true
    severity: error
```

---

### unstructured_task

**Category:** Concurrency  
**Default Severity:** Suggestion  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Warns about unstructured `Task {}` usage.

**Why This Matters:**  
Structured concurrency (async let, TaskGroup) provides better cancellation and error handling.

**Configuration:**
```yaml
rules:
  unstructured_task:
    enabled: true
    severity: suggestion
```

---

### task-detached

**Category:** Concurrency  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Flags `Task.detached` that bypasses structured concurrency.

**Configuration:**
```yaml
rules:
  task-detached:
    enabled: true
    severity: warning
```

---

### unowned_async

**Category:** Concurrency  
**Default Severity:** Error  
**Autofix:** ✅ Safe  
**Enabled by Default:** Yes

**Description:**  
Detects unsafe `unowned` captures in async contexts.

**Why This Matters:**  
`unowned` in async code is extremely dangerous - suspension points make lifetime unpredictable.

**Autofix Behavior:**  
Converts `[unowned self]` to `[weak self]`.

**Configuration:**
```yaml
rules:
  unowned_async:
    enabled: true
    severity: error
    autofixConfidence: safe
```

---

### critical-section-await

**Category:** Concurrency  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Flags `await` in critical sections (deadlock risk).

**Configuration:**
```yaml
rules:
  critical-section-await:
    enabled: true
    severity: warning
```

---

### non_sendable_capture_graph

**Category:** Concurrency  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** No (requires graph analysis)

**Description:**  
Advanced graph-based Sendable violation detection.

**Configuration:**
```yaml
advanced:
  useEnhancedRules: true
rules:
  non_sendable_capture_graph:
    enabled: true
    severity: warning
```

---

## Memory Management Rules

### weak_delegate

**Category:** Memory  
**Default Severity:** Warning  
**Autofix:** ✅ Safe  
**Enabled by Default:** Yes

**Description:**  
Detects delegate properties without `weak` modifier.

**Why This Matters:**  
Strong delegate references create retain cycles.

**Common Patterns:**
```swift
// ❌ Violation
class TableView {
    var delegate: TableViewDelegate  // Strong reference!
}

protocol TableViewDelegate {
    func didSelectRow(at index: Int)
}
```

**How to Fix:**
```swift
// ✅ Autofix adds weak
class TableView {
    weak var delegate: TableViewDelegate?
}

// ✅ Protocol must be class-bound
protocol TableViewDelegate: AnyObject {
    func didSelectRow(at index: Int)
}
```

**Autofix Behavior:**  
Adds `weak` modifier to delegate properties.

**Configuration:**
```yaml
rules:
  weak_delegate:
    enabled: true
    severity: warning
    autofixConfidence: safe
    delegate_patterns: [delegate, dataSource, handler]
```

**Related Rules:** `weak-self-capture`, `combine_retain_cycle`

---

### combine_retain_cycle

**Category:** Memory  
**Default Severity:** Warning  
**Autofix:** ✅ Safe  
**Enabled by Default:** Yes

**Description:**  
Detects retain cycles in Combine pipelines.

**Why This Matters:**  
Combine operators capturing self strongly create retain cycles.

**Common Patterns:**
```swift
// ❌ Violations
publisher
    .map { value in
        self.transform(value)  // Retain cycle!
    }
    .sink { value in
        self.handle(value)  // Retain cycle!
    }
```

**How to Fix:**
```swift
// ✅ Autofix adds weak self
publisher
    .map { [weak self] value in
        self?.transform(value)
    }
    .sink { [weak self] value in
        self?.handle(value)
    }
    .store(in: &cancellables)
```

**Autofix Behavior:**  
Inserts `[weak self]` into Combine operator closures.

**Configuration:**
```yaml
rules:
  combine_retain_cycle:
    enabled: true
    severity: warning
    autofixConfidence: safe
```

---

### escaping_reference

**Category:** Memory  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Flags strong captures in escaping closures without weak/unowned.

**Configuration:**
```yaml
rules:
  escaping_reference:
    enabled: true
    severity: warning
```

---

### exclusive_access

**Category:** Memory  
**Default Severity:** Error  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Detects exclusive memory access violations.

**Why This Matters:**  
Simultaneous access to memory violates Swift's exclusivity rules.

**Configuration:**
```yaml
rules:
  exclusive_access:
    enabled: true
    severity: error
```

---

### notification_observer

**Category:** Memory  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Flags NSNotificationCenter observers that aren't removed.

**Why This Matters:**  
Unreleased observers cause crashes and leaks.

**Common Patterns:**
```swift
// ❌ Violation
class MyViewController: UIViewController {
    override func viewDidLoad() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleNotification),
            name: .didBecomeActive,
            object: nil
        )
        // No removeObserver in deinit!
    }
}
```

**How to Fix:**
```swift
// ✅ Remove in deinit
deinit {
    NotificationCenter.default.removeObserver(self)
}

// ✅ Use block-based API with weak
var observer: NSObjectProtocol?
observer = NotificationCenter.default.addObserver(
    forName: .didBecomeActive,
    object: nil,
    queue: .main
) { [weak self] notification in
    self?.handleNotification(notification)
}
```

**Configuration:**
```yaml
rules:
  notification_observer:
    enabled: true
    severity: warning
```

---

## Architectural Rules

### god_class

**Category:** Architecture  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Detects classes exceeding size or dependency thresholds.

**Why This Matters:**  
Large classes are hard to maintain, test, and understand.

**Thresholds:**
- Lines: > 500
- Dependencies: > 15

**Common Patterns:**
```swift
// ❌ Violation (800 lines, 20 dependencies)
class MassiveViewController: UIViewController {
    let networkManager: NetworkManager
    let databaseManager: DatabaseManager
    let analyticsManager: AnalyticsManager
    // ... 17 more dependencies
    
    // ... 800 lines of code
}
```

**How to Fix:**
```swift
// ✅ Split responsibilities
class ProductViewController: UIViewController {
    let viewModel: ProductViewModel
    let coordinator: ProductCoordinator
    // 100 lines - UI only
}

class ProductViewModel {
    let repository: ProductRepository
    let analytics: AnalyticsService
    // 150 lines - business logic
}
```

**Configuration:**
```yaml
rules:
  god_class:
    enabled: true
    severity: warning
    max_lines: 500
    max_dependencies: 15
```

**Related Rules:** `enhanced_god_class`, `function_length`

---

### circular_dependency

**Category:** Architecture  
**Default Severity:** Error  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Detects circular type dependencies.

**Why This Matters:**  
Circular dependencies indicate tight coupling and cause initialization issues.

**Common Patterns:**
```swift
// ❌ Violation
class UserManager {
    var authManager: AuthManager
}
class AuthManager {
    var userManager: UserManager  // Circular!
}
```

**How to Fix:**
```swift
// ✅ Use protocol
protocol AuthDelegate: AnyObject {
    func didAuthenticate(user: User)
}

class UserManager: AuthDelegate {
    var authManager: AuthManager
}

class AuthManager {
    weak var delegate: AuthDelegate?
}
```

**Configuration:**
```yaml
rules:
  circular_dependency:
    enabled: true
    severity: error
```

---

### dead-code

**Category:** Architecture  
**Default Severity:** Warning  
**Autofix:** ✅ Suggested  
**Enabled by Default:** Yes

**Description:**  
Detects unused functions, properties, and types.

**Why This Matters:**  
Dead code bloats the codebase and increases maintenance burden.

**Common Patterns:**
```swift
// ❌ Violations
class MyClass {
    private func unusedHelper() {  // No callers
        // ...
    }
    
    private var unusedProperty = 0  // Never read
}
```

**How to Fix:**
```swift
// ✅ Remove unused code
class MyClass {
    // Only used members
}
```

**⚠️ Caveats:**  
May produce false positives for:
- Reflection/dynamic dispatch
- Protocol witnesses
- Cross-module usage
- `self.property` in complex expressions

**Autofix Behavior:**  
Suggests removal (review before applying).

**Configuration:**
```yaml
rules:
  dead-code:
    enabled: true
    severity: warning
    autofixConfidence: suggested
    min_severity: warning  # Filter false positives
    scope: [private, fileprivate, internal]
```

---

### layered_dependencies

**Category:** Architecture  
**Default Severity:** Error  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Enforces one-way layer dependencies.

**Why This Matters:**  
Proper layering prevents tight coupling and makes code maintainable.

**Layer Rules:**
- UI → Domain → Data (never upward)
- Presentation → Business Logic → Infrastructure

**Configuration:**
```yaml
rules:
  layered_dependencies:
    enabled: true
    severity: error
    layers:
      - name: UI
        patterns: [Views/, ViewControllers/]
        depends_on: [Domain]
      - name: Domain
        patterns: [Models/, UseCases/]
        depends_on: [Data]
      - name: Data
        patterns: [Repositories/, Network/]
        depends_on: []
```

---

### module_boundary

**Category:** Architecture  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Ensures proper module encapsulation.

**Configuration:**
```yaml
rules:
  module_boundary:
    enabled: true
    severity: warning
```

---

### global_state

**Category:** Architecture  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Detects global mutable state.

**Why This Matters:**  
Global state makes testing difficult and creates hidden dependencies.

**Configuration:**
```yaml
rules:
  global_state:
    enabled: true
    severity: warning
```

---

### circular_dependency_graph

**Category:** Architecture  
**Default Severity:** Error  
**Autofix:** ❌  
**Enabled by Default:** No (requires graph analysis)

**Description:**  
Graph-based circular dependency detection.

**Configuration:**
```yaml
advanced:
  useEnhancedRules: true
rules:
  circular_dependency_graph:
    enabled: true
    severity: error
```

---

### enhanced_god_class

**Category:** Architecture  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** No (requires graph analysis)

**Description:**  
Advanced god class detection with coupling metrics.

**Configuration:**
```yaml
advanced:
  useEnhancedRules: true
rules:
  enhanced_god_class:
    enabled: true
    severity: warning
```

---

### enhanced_layered_dependencies

**Category:** Architecture  
**Default Severity:** Error  
**Autofix:** ❌  
**Enabled by Default:** No

**Description:**  
Advanced layered architecture validation.

**Configuration:**
```yaml
rules:
  enhanced_layered_dependencies:
    enabled: true
    severity: error
```

---

### coupling_metrics

**Category:** Architecture  
**Default Severity:** Suggestion  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Measures type coupling (afferent/efferent).

**Configuration:**
```yaml
rules:
  coupling_metrics:
    enabled: true
    severity: suggestion
```

---

### architectural_health

**Category:** Architecture  
**Default Severity:** Suggestion  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Overall architectural health scoring.

**Configuration:**
```yaml
rules:
  architectural_health:
    enabled: true
    severity: suggestion
```

---

### import_direction

**Category:** Architecture  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Validates import direction conventions.

**Configuration:**
```yaml
rules:
  import_direction:
    enabled: true
    severity: warning
```

---

### foundation-in-core

**Category:** Architecture  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Flags Foundation imports in core logic.

**Why This Matters:**  
Core domain logic should be platform-independent.

**Configuration:**
```yaml
rules:
  foundation-in-core:
    enabled: true
    severity: warning
    core_paths: [Domain/, Core/]
```

---

### versioned-type

**Category:** Architecture  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Ensures API types have version markers.

**Configuration:**
```yaml
rules:
  versioned-type:
    enabled: true
    severity: warning
```

---

### swiftui-stateobject-init

**Category:** Architecture  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Detects @StateObject properties without private access control.

**Why This Matters:**  
@StateObject should be private to prevent external modification.

**Common Patterns:**
```swift
// ❌ Violation
struct MyView: View {
    @StateObject var viewModel = ViewModel()  // Should be private
}
```

**How to Fix:**
```swift
// ✅ Private StateObject
struct MyView: View {
    @StateObject private var viewModel = ViewModel()
}
```

**Configuration:**
```yaml
rules:
  swiftui-stateobject-init:
    enabled: true
    severity: warning
```

---

## Complexity Rules

### cyclomatic_complexity

**Category:** Complexity  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Detects functions with excessive branching.

**Why This Matters:**  
High complexity makes code hard to test and understand.

**Threshold:** > 10 branches

**Common Patterns:**
```swift
// ❌ Violation (complexity: 12)
func validateOrder(_ order: Order) -> Bool {
    if order.items.isEmpty { return false }
    if order.total < 0 { return false }
    if order.customer == nil { return false }
    if !order.isPaid { return false }
    if order.isShipped && !order.hasTracking { return false }
    // ... 7 more conditions
    return true
}
```

**How to Fix:**
```swift
// ✅ Extract validations
func validateOrder(_ order: Order) -> Bool {
    guard !order.items.isEmpty else { return false }
    guard order.total >= 0 else { return false }
    guard order.customer != nil else { return false }
    guard order.isPaid else { return false }
    return validateShipping(order)
}

func validateShipping(_ order: Order) -> Bool {
    guard order.isShipped else { return true }
    return order.hasTracking
}
```

**Configuration:**
```yaml
rules:
  cyclomatic_complexity:
    enabled: true
    severity: warning
    threshold: 10
```

---

### nesting_depth

**Category:** Complexity  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Detects excessive nesting depth.

**Why This Matters:**  
Deep nesting makes code hard to read.

**Threshold:** > 4 levels

**Common Patterns:**
```swift
// ❌ Violation (5 levels)
func process(data: Data?) {
    if let data = data {
        if data.count > 0 {
            if let parsed = parse(data) {
                if parsed.isValid {
                    if save(parsed) {  // Too deep!
                        notify()
                    }
                }
            }
        }
    }
}
```

**How to Fix:**
```swift
// ✅ Guard statements
func process(data: Data?) {
    guard let data = data, data.count > 0 else { return }
    guard let parsed = parse(data), parsed.isValid else { return }
    guard save(parsed) else { return }
    notify()
}
```

**Configuration:**
```yaml
rules:
  nesting_depth:
    enabled: true
    severity: warning
    max_depth: 4
```

---

### function_length

**Category:** Complexity  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Detects functions exceeding line threshold.

**Why This Matters:**  
Long functions are hard to understand and maintain.

**Threshold:** > 50 lines

**Configuration:**
```yaml
rules:
  function_length:
    enabled: true
    severity: warning
    max_lines: 50
    exclude_comments: true
    exclude_blank_lines: true
```

---

### optional-chaining-depth

**Category:** Complexity  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Detects excessive optional chaining.

**Common Patterns:**
```swift
// ❌ Violation
user?.profile?.settings?.notifications?.enabled
```

**How to Fix:**
```swift
// ✅ Guard unwrapping
guard let notifications = user?.profile?.settings?.notifications else {
    return
}
let enabled = notifications.enabled
```

**Configuration:**
```yaml
rules:
  optional-chaining-depth:
    enabled: true
    severity: warning
    max_depth: 3
```

---

### swiftui-view-body-complexity

**Category:** Complexity  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Flags complex SwiftUI view body properties.

**Why This Matters:**  
Complex view bodies hurt performance and readability.

**Configuration:**
```yaml
rules:
  swiftui-view-body-complexity:
    enabled: true
    severity: warning
    max_views: 10
```

---

## Performance Rules

### string_concatenation_loop

**Category:** Performance  
**Default Severity:** Warning  
**Autofix:** ✅ Safe  
**Enabled by Default:** Yes

**Description:**  
Detects string concatenation in loops.

**Why This Matters:**  
Repeated string concatenation is O(n²).

**Common Patterns:**
```swift
// ❌ Violation
var result = ""
for item in items {
    result += item.description  // O(n²)!
}
```

**How to Fix:**
```swift
// ✅ Autofix provides
let result = items.map { $0.description }.joined()

// ✅ With separator
let result = items.map { $0.description }.joined(separator: ", ")
```

**Autofix Behavior:**  
Converts to `items.map { }.joined()`.

**Configuration:**
```yaml
rules:
  string_concatenation_loop:
    enabled: true
    severity: warning
    autofixConfidence: safe
```

---

### regex_compilation_in_loop

**Category:** Performance  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Detects regex compiled repeatedly in loops.

**Why This Matters:**  
Compilation overhead on every iteration.

**Common Patterns:**
```swift
// ❌ Violation
for string in strings {
    if string.contains(/\d{3}-\d{4}/) {  // Compiles every time!
        process(string)
    }
}
```

**How to Fix:**
```swift
// ✅ Compile once
let phoneRegex = /\d{3}-\d{4}/
for string in strings {
    if string.contains(phoneRegex) {
        process(string)
    }
}
```

**Configuration:**
```yaml
rules:
  regex_compilation_in_loop:
    enabled: true
    severity: warning
```

---

### repeated_allocation

**Category:** Performance  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Detects repeated array/collection allocations in loops.

**Why This Matters:**  
Repeated reallocation overhead.

**Common Patterns:**
```swift
// ❌ Violation
var results: [Int] = []
for i in 0..<10000 {
    results.append(i)  // May reallocate many times
}
```

**How to Fix:**
```swift
// ✅ Pre-allocate
var results: [Int] = []
results.reserveCapacity(10000)
for i in 0..<10000 {
    results.append(i)
}
```

**Configuration:**
```yaml
rules:
  repeated_allocation:
    enabled: true
    severity: warning
```

---

### large_struct_copy

**Category:** Performance  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Flags large structs passed by value.

**Why This Matters:**  
Large value types create copy overhead.

**Configuration:**
```yaml
rules:
  large_struct_copy:
    enabled: true
    severity: warning
    threshold_bytes: 128
```

---

### large-value-type

**Category:** Performance  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Detects value types exceeding size limits.

**Configuration:**
```yaml
rules:
  large-value-type:
    enabled: true
    severity: warning
    max_bytes: 128
```

---

### arc_churn

**Category:** Performance  
**Default Severity:** Suggestion  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Detects excessive retain/release traffic.

**Configuration:**
```yaml
rules:
  arc_churn:
    enabled: true
    severity: suggestion
```

---

### annotation-aware-allocation

**Category:** Performance  
**Default Severity:** Error  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Tracks allocations in `@noalloc` annotated code.

**Configuration:**
```yaml
rules:
  annotation-aware-allocation:
    enabled: true
    severity: error
```

---

### container-in-loop

**Category:** Performance  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Detects container creation inside loops.

**Configuration:**
```yaml
rules:
  container-in-loop:
    enabled: true
    severity: warning
```

---

### copy-on-write

**Category:** Performance  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Validates copy-on-write semantics.

**Configuration:**
```yaml
rules:
  copy-on-write:
    enabled: true
    severity: warning
```

---

### deterministic-code

**Category:** Performance  
**Default Severity:** Suggestion  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Flags non-deterministic patterns.

**Configuration:**
```yaml
rules:
  deterministic-code:
    enabled: true
    severity: suggestion
```

---

### protocol-existential

**Category:** Performance  
**Default Severity:** Suggestion  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Detects expensive protocol existential usage.

**Why This Matters:**  
Existentials have performance overhead compared to generics.

**Configuration:**
```yaml
rules:
  protocol-existential:
    enabled: true
    severity: suggestion
```

---

## Security Rules

### hardcoded_secrets

**Category:** Security  
**Default Severity:** Error  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Detects hardcoded API keys, tokens, and passwords.

**Why This Matters:**  
Credentials in source code are exposed in version control.

**Common Patterns:**
```swift
// ❌ Violations
let apiKey = "sk_live_1234567890abcdef"
let password = "MyP@ssw0rd"
let token = "Bearer abc123xyz"
```

**How to Fix:**
```swift
// ✅ Environment variables
let apiKey = ProcessInfo.processInfo.environment["API_KEY"]!

// ✅ Keychain
let apiKey = KeychainManager.shared.get("apiKey")

// ✅ Development builds
#if DEBUG
let apiKey = "test_key"
#else
let apiKey = ProcessInfo.processInfo.environment["API_KEY"]!
#endif
```

**Configuration:**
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
```

---

### sql_injection_pattern

**Category:** Security  
**Default Severity:** Error  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Detects string interpolation in SQL queries.

**Why This Matters:**  
SQL injection is a critical security vulnerability.

**Common Patterns:**
```swift
// ❌ Violation
let query = "SELECT * FROM users WHERE name = '\(username)'"
database.execute(query)  // SQL injection!
```

**How to Fix:**
```swift
// ✅ Parameterized queries
let query = "SELECT * FROM users WHERE name = ?"
database.execute(query, parameters: [username])

// ✅ ORM
let users = try database.query(User.self)
    .filter(\.$name == username)
    .all()
```

**Configuration:**
```yaml
rules:
  sql_injection_pattern:
    enabled: true
    severity: error
```

---

### insecure_crypto

**Category:** Security  
**Default Severity:** Error  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Detects weak cryptographic algorithms.

**Why This Matters:**  
MD5, SHA1, DES are cryptographically broken.

**Common Patterns:**
```swift
// ❌ Violations
let hash = Insecure.MD5.hash(data: data)
let digest = Insecure.SHA1.hash(data: data)
```

**How to Fix:**
```swift
// ✅ Use secure algorithms
let hash = SHA256.hash(data: data)
let key = SymmetricKey(size: .bits256)
let encrypted = try AES.GCM.seal(data, using: key)
```

**Configuration:**
```yaml
rules:
  insecure_crypto:
    enabled: true
    severity: error
    banned_algorithms: [MD5, SHA1, DES, 3DES]
```

---

### sensitive_logging

**Category:** Security  
**Default Severity:** Error  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Flags logging of passwords, tokens, and PII.

**Why This Matters:**  
Sensitive data in logs is a security risk.

**Common Patterns:**
```swift
// ❌ Violations
logger.info("User password: \(password)")
print("API token: \(token)")
```

**How to Fix:**
```swift
// ✅ Redact sensitive data
logger.info("User authenticated: \(username)")
logger.info("API call succeeded", metadata: ["tokenPrefix": String(token.prefix(4))])
```

**Configuration:**
```yaml
rules:
  sensitive_logging:
    enabled: true
    severity: error
    sensitive_patterns:
      - password
      - token
      - secret
      - ssn
      - credit[_-]?card
```

---

## Testing Rules

### async_test_timeout

**Category:** Testing  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Detects async tests without timeouts.

**Why This Matters:**  
Tests may hang indefinitely without timeouts.

**Common Patterns:**
```swift
// ❌ Violation
func testFetchData() async {
    let data = await api.fetch()
    XCTAssertNotNil(data)  // May hang forever
}
```

**How to Fix:**
```swift
// ✅ Add timeout
func testFetchData() async {
    await fulfillment(timeout: 5.0) {
        let data = await api.fetch()
        XCTAssertNotNil(data)
    }
}
```

**Configuration:**
```yaml
rules:
  async_test_timeout:
    enabled: true
    severity: warning
    default_timeout: 5.0
```

---

### flaky_test_pattern

**Category:** Testing  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Detects flaky test patterns (random values, timing dependencies).

**Why This Matters:**  
Flaky tests reduce CI/CD reliability.

**Common Patterns:**
```swift
// ❌ Violations
let randomValue = Int.random(in: 0...100)
sleep(1)  // Timing dependency
Date()  // Non-deterministic
```

**Configuration:**
```yaml
rules:
  flaky_test_pattern:
    enabled: true
    severity: warning
```

---

### test_isolation

**Category:** Testing  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Flags shared mutable state between tests.

**Why This Matters:**  
Shared state makes tests order-dependent.

**Configuration:**
```yaml
rules:
  test_isolation:
    enabled: true
    severity: warning
```

---

### assertion_coverage

**Category:** Testing  
**Default Severity:** Warning  
**Autofix:** ❌  
**Enabled by Default:** Yes

**Description:**  
Warns about tests missing assertions.

**Why This Matters:**  
Tests without assertions don't validate behavior.

**Configuration:**
```yaml
rules:
  assertion_coverage:
    enabled: true
    severity: warning
    min_assertions: 1
```

---

## Configuration Reference

### Basic Configuration

```yaml
# .strictswift.yml
profile: critical-core  # critical-core, server-default, library-strict, app-relaxed

include:
  - Sources/
  - Tests/

exclude:
  - Tests/Fixtures/
  - .build/
  - Pods/

maxJobs: 8  # Parallel analysis
```

### Rule Configuration

```yaml
rules:
  # Global settings
  enabled: true
  severity: warning  # error, warning, suggestion
  
  # Per-rule configuration
  force_unwrap:
    enabled: true
    severity: error
    exclude_test_files: false
  
  god_class:
    enabled: true
    severity: warning
    max_lines: 500
    max_dependencies: 15
  
  cyclomatic_complexity:
    enabled: true
    severity: warning
    threshold: 10
```

### Advanced Configuration

```yaml
advanced:
  useEnhancedRules: true  # Enable graph-based rules
  parallelAnalysis: true
  cacheResults: true
  
  # Semantic analysis
  semanticMode: basic  # none, basic, full
  semanticStrict: false
  
  # Per-rule semantic overrides
  perRuleSemanticModes:
    dead-code: full
    circular_dependency_graph: full
  
  # Thresholds
  maxFileSizeKB: 100
  maxFunctionComplexity: 10
  maxNestingDepth: 4
```

### Baseline Configuration

```yaml
baseline:
  enabled: true
  path: .strictswift-baseline.json
  updateOnFix: true
```

---

## Autofix System

### Confidence Levels

**Safe** (Auto-apply recommended):
- `force_unwrap` → `?? <#default#>`
- `force_try` → `try?`
- `force-cast` → `as? ?? <#default#>`
- `weak-self-capture` → `[weak self]`
- `fire-and-forget-task` → `let _ = Task`
- `weak_delegate` → `weak var`
- `print_in_production` → `logger.info()`
- `resource_leak` → `defer { close() }`
- `string_concatenation_loop` → `.joined()`

**Suggested** (Review recommended):
- `actor-reentrancy-issue` → Extract property
- `dead-code` → Remove unused code
- `combine_retain_cycle` → `[weak self]`
- `unowned_async` → `[weak self]`

**Experimental** (Manual review required):
- Complex refactorings
- Architectural changes

### Using Autofixes

```bash
# Apply safe fixes automatically
strictswift fix Sources/ --confidence safe

# Preview all fixes
strictswift fix Sources/ --dry-run

# Apply specific rule fixes
strictswift fix Sources/ --rules force_unwrap,weak-self-capture

# Review suggested fixes
strictswift fix Sources/ --confidence suggested --interactive

# Undo recent fixes
strictswift fix --undo
```

### Placeholder Pattern

Some fixes use `<#default#>` placeholders requiring manual replacement:

```swift
// Before autofix
let value = optional!

// After autofix (requires manual completion)
let value = optional ?? <#default#>

// You must provide
let value = optional ?? "default"
```

---

## Additional Resources

- **README.md** - Installation and quick start
- **RulesRoadmap.md** - Rule implementation roadmap
- **IMPLEMENTATION_PLAN.md** - Development history
- **.github/copilot-rules-reference.md** - AI agent guide
- **Documentation/Configuration.md** - Full YAML reference
- **Documentation/Integration.md** - IDE and CI/CD setup

---

**Questions or Issues?**  
- GitHub Issues: https://github.com/yourusername/StrictSwift/issues
- Discussions: https://github.com/yourusername/StrictSwift/discussions
