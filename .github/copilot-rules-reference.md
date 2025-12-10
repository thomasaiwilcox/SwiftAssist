# StrictSwift Rules Reference for AI Agents

Complete reference of all 73 StrictSwift rules with patterns, fixes, and examples optimized for AI coding assistants.

---

## Quick Reference Table

| Rule | Category | Autofix | Priority | Common Pattern |
|------|----------|---------|----------|----------------|
| `force_unwrap` | Safety | ✅ | High | `value!` → `value ?? default` |
| `force_try` | Safety | ✅ | High | `try!` → `try?` or `do-catch` |
| `force-cast` | Safety | ✅ | High | `as!` → `as?` |
| `data_race` | Concurrency | ❌ | High | Use `actor` for shared state |
| `weak_delegate` | Memory | ✅ | High | Add `weak` to delegates |
| `weak-self-capture` | Memory | ✅ | High | Add `[weak self]` to closures |
| `actor-reentrancy-issue` | Concurrency | ✅ | High | Extract property before `await` |
| `fire-and-forget-task` | Concurrency | ✅ | Medium | `Task { }` → `let _ = Task { }` |
| `hardcoded_secrets` | Security | ❌ | High | Use environment variables |
| `sql_injection_pattern` | Security | ❌ | High | Use parameterized queries |

---

## Safety Rules (15 rules)

### force_unwrap (autofix: ✅ Safe)
**What it detects**: Force unwrapping (`!`) that can crash at runtime  
**Common patterns**: `optional!`, `array[index]!`, `dictionary[key]!`  
**Why it's bad**: Crashes if value is nil  
**How to fix**: Use safe alternatives

```swift
// ❌ Bad
let name = user.name!
let item = array[0]!
let value = dict["key"]!

// ✅ Good - nil coalescing
let name = user.name ?? "Unknown"

// ✅ Good - guard
guard let name = user.name else { return }

// ✅ Good - if let
if let name = user.name {
    process(name)
}

// ✅ Good - optional chaining
user.name?.isEmpty
```

**Autofix behavior**: Converts to `??` with `<#default#>` placeholder

---

### force_try (autofix: ✅ Safe)
**What it detects**: `try!` that crashes on errors instead of handling them  
**Common patterns**: `try! decoder.decode()`, `try! FileManager.default.removeItem()`  
**Why it's bad**: Crashes if operation throws  
**How to fix**: Handle errors properly

```swift
// ❌ Bad
let data = try! JSONDecoder().decode(Model.self, from: json)
try! FileManager.default.removeItem(at: url)

// ✅ Good - optional try
if let data = try? JSONDecoder().decode(Model.self, from: json) {
    use(data)
}

// ✅ Good - do-catch
do {
    let data = try JSONDecoder().decode(Model.self, from: json)
    use(data)
} catch {
    logger.error("Decoding failed: \(error)")
}

// ✅ Good - propagate
func loadModel() throws -> Model {
    try JSONDecoder().decode(Model.self, from: json)
}
```

---

### force-cast (autofix: ✅ Safe)
**What it detects**: Force casting (`as!`) that can crash at runtime  
**Common patterns**: `value as! Type`, segue casting, Any casting  
**Why it's bad**: Crashes if cast fails  
**How to fix**: Use conditional casting

```swift
// ❌ Bad
let vc = segue.destination as! DetailViewController
let number = value as! Int

// ✅ Good - guard let
guard let vc = segue.destination as? DetailViewController else { return }

// ✅ Good - if let
if let number = value as? Int {
    process(number)
}

// ✅ Good - nil coalescing (autofix provides)
let vc = segue.destination as? DetailViewController ?? <#default#>
```

**Autofix behavior**: Converts to `as? ?? <#default#>` with placeholder

---

### fatal_error
**What it detects**: Use of `fatalError()` in production code  
**Common patterns**: `fatalError("Not implemented")`, unhandled switch cases  
**Why it's bad**: Intentional crash - should handle gracefully  
**How to fix**: Throw errors or handle cases

```swift
// ❌ Bad
func processPayment() {
    fatalError("Not implemented")
}

enum Result {
    case success, failure
}
func handle(_ result: Result) {
    switch result {
    case .success: break
    default: fatalError("Unexpected")
    }
}

// ✅ Good - throw
func processPayment() throws {
    throw PaymentError.notImplemented
}

// ✅ Good - handle all cases
func handle(_ result: Result) {
    switch result {
    case .success:
        handleSuccess()
    case .failure:
        handleFailure()
    }
}
```

---

### swallowed_error (autofix: ✅ Safe)
**What it detects**: `try?` that silently ignores errors  
**Common patterns**: `try? operation()` without checking result  
**Why it's bad**: Errors disappear silently  
**How to fix**: Handle the optional or log errors

```swift
// ❌ Bad
try? saveToDatabase(data)  // Ignores errors
let _ = try? networkCall()  // Silent failure

// ✅ Good - check result
if let result = try? saveToDatabase(data) {
    logger.info("Saved successfully")
} else {
    logger.error("Save failed")
}

// ✅ Good - do-catch
do {
    try saveToDatabase(data)
} catch {
    logger.error("Save failed: \(error)")
    showErrorAlert(error)
}
```

---

### concealed-error
**What it detects**: Errors caught but not properly handled or logged  
**Common patterns**: Empty catch blocks, catch without action  
**Why it's bad**: Errors are hidden, making debugging impossible  
**How to fix**: Log errors or propagate them

```swift
// ❌ Bad
do {
    try performCriticalOperation()
} catch {
    // Silent failure
}

do {
    try fetchData()
} catch {
    print("Error")  // Insufficient
}

// ✅ Good - log and handle
do {
    try performCriticalOperation()
} catch {
    logger.error("Operation failed", error: error)
    showUserError(error)
}

// ✅ Good - propagate
do {
    try performCriticalOperation()
} catch {
    logger.error("Operation failed", error: error)
    throw error
}
```

---

### Other Safety Rules (Brief)

**try-optional-usage**: Warns about excessive `try?` in critical code paths  
**mutable_static**: Detects mutable static/global state (thread safety risk)  
**resource_leak** (autofix: ✅): Detects unclosed resources (files, connections)  
**print_in_production** (autofix: ✅): Flags `print()` statements, suggests logging  
**unimplemented-code**: Detects TODOs, FIXMEs, placeholder implementations  
**deprecated-api**: Flags deprecated API usage with available replacements  
**unsafe-documentation**: Detects `// unsafe:` comments requiring proper documentation  
**unowned-capture**: Flags unsafe `unowned` captures in closures  
**dynamic-cast**: Warns about unsafe dynamic casting patterns

---

## Concurrency Rules (13 rules)

### data_race
**What it detects**: Unsafe shared mutable state across concurrency boundaries  
**Common patterns**: Non-synchronized class properties, global variables  
**Why it's bad**: Race conditions, data corruption  
**How to fix**: Use actors or proper synchronization

```swift
// ❌ Bad
class Counter {
    var count = 0  // Data race!
    func increment() {
        count += 1  // Unsafe from multiple threads
    }
}

// ✅ Good - actor
actor Counter {
    var count = 0
    func increment() {
        count += 1  // Safe - actor serialization
    }
}

// ✅ Good - @MainActor
@MainActor
class ViewModel {
    var data: [Item] = []  // Safe - main actor
}
```

---

### actor-reentrancy-issue (autofix: ✅ Suggested)
**What it detects**: Actor reentrancy where state changes around suspension points  
**Common patterns**: Reading property, await, using stale value  
**Why it's bad**: Stale data, race conditions  
**How to fix**: Extract property to local before await

```swift
// ❌ Bad
actor Counter {
    var value = 0
    func increment() async {
        let old = value
        await Task.yield()  // State may change here!
        value = old + 1  // Uses potentially stale value
    }
}

// ✅ Good (autofix provides)
actor Counter {
    var value = 0
    func increment() async {
        let localValue = self.value  // Capture before await
        let old = localValue
        await Task.yield()
        value = old + 1
    }
}

// ✅ Better - atomic operation
actor Counter {
    var value = 0
    func increment() {
        value += 1  // No suspension point
    }
}
```

**Autofix behavior**: Extracts property to local variable before first await

---

### fire-and-forget-task (autofix: ✅ Safe)
**What it detects**: Fire-and-forget Task patterns that may fail silently  
**Common patterns**: `Task { }` without storing or awaiting result  
**Why it's bad**: Errors disappear, no way to track completion  
**How to fix**: Acknowledge intent or properly handle

```swift
// ❌ Bad
Task {
    await sendAnalytics()  // Errors ignored
}

func fetchData() {
    Task {
        let data = await api.fetch()
        processData(data)
    }
}

// ✅ Good - acknowledge intent (autofix provides)
let _ = Task {
    await sendAnalytics()  // Intentional fire-and-forget
}

// ✅ Better - handle properly
let task = Task {
    await sendAnalytics()
}
// Store task reference if needed

// ✅ Best - structured concurrency
async let analytics = sendAnalytics()
await analytics
```

**Autofix behavior**: Wraps with `let _ =` to acknowledge intent

---

### weak-self-capture (autofix: ✅ Safe)
**What it detects**: Missing `[weak self]` in escaping closures  
**Common patterns**: Network callbacks, animation blocks, timers  
**Why it's bad**: Retain cycles, memory leaks  
**How to fix**: Add `[weak self]` capture list

```swift
// ❌ Bad
networkManager.fetch { result in
    self.processResult(result)  // Retain cycle!
}

UIView.animate(withDuration: 0.3) {
    self.view.alpha = 0  // Retain cycle!
}

// ✅ Good (autofix provides)
networkManager.fetch { [weak self] result in
    guard let self = self else { return }
    self.processResult(result)
}

UIView.animate(withDuration: 0.3) { [weak self] in
    self?.view.alpha = 0
}

// ✅ Alternative - unowned if guaranteed alive
timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [unowned self] _ in
    self.update()  // OK if timer invalidated before dealloc
}
```

**Autofix behavior**: Inserts `[weak self]` into capture list

---

### Other Concurrency Rules (Brief)

**non_sendable_capture**: Flags closures/tasks capturing non-Sendable types  
**non_sendable_capture_graph**: Advanced Sendable violation analysis  
**actor_isolation**: Detects actor isolation violations (missing await)  
**mainactor_blocking**: Flags long-running code on MainActor  
**main-thread-ui**: Ensures UI updates on main thread  
**unstructured_task**: Warns about `Task { }` without structured concurrency  
**task-detached**: Flags `Task.detached` bypassing structured concurrency  
**unowned_async** (autofix: ✅): Detects unsafe `unowned` in async contexts  
**critical-section-await**: Flags await in critical sections (deadlock risk)

---

## Memory Management Rules (6 rules)

### weak_delegate (autofix: ✅ Safe)
**What it detects**: Delegates without `weak` (retain cycle risk)  
**Common patterns**: `var delegate: Protocol` without `weak`  
**Why it's bad**: Retain cycles between delegate and delegator  
**How to fix**: Add `weak` modifier

```swift
// ❌ Bad
class TableView {
    var delegate: TableViewDelegate  // Strong reference!
    var dataSource: TableViewDataSource  // Strong reference!
}

// ✅ Good (autofix provides)
class TableView {
    weak var delegate: TableViewDelegate?
    weak var dataSource: TableViewDataSource?
}

// ✅ Note: Protocol must be class-bound
protocol TableViewDelegate: AnyObject {
    func didSelectRow(at index: Int)
}
```

**Autofix behavior**: Adds `weak` modifier to delegate properties

---

### combine_retain_cycle (autofix: ✅ Safe)
**What it detects**: Retain cycles in Combine pipelines  
**Common patterns**: Sink, map, filter capturing self strongly  
**Why it's bad**: Publisher retains closure, closure retains self  
**How to fix**: Add `[weak self]` to Combine operators

```swift
// ❌ Bad
publisher
    .map { value in
        self.transform(value)  // Retain cycle!
    }
    .sink { value in
        self.handle(value)  // Retain cycle!
    }

// ✅ Good (autofix provides)
publisher
    .map { [weak self] value in
        self?.transform(value)
    }
    .sink { [weak self] value in
        self?.handle(value)
    }
    .store(in: &cancellables)
```

**Autofix behavior**: Adds `[weak self]` to Combine operator closures

---

### Other Memory Rules (Brief)

**escaping_reference**: Flags strong captures without weak/unowned  
**exclusive_access**: Detects exclusive memory access violations  
**notification_observer**: Flags NSNotificationCenter observers not removed  

---

## Architectural Rules (16 rules)

### god_class
**What it detects**: Classes with too many lines or responsibilities  
**Thresholds**: > 500 lines OR > 15 dependencies  
**Why it's bad**: Hard to maintain, test, understand  
**How to fix**: Split into smaller, focused components

```swift
// ❌ Bad (800 lines, 20 dependencies)
class MassiveViewController: UIViewController {
    let networkManager: NetworkManager
    let databaseManager: DatabaseManager
    let analyticsManager: AnalyticsManager
    // ... 17 more dependencies
    
    // ... 800 lines of mixed responsibilities
    func fetchData() { }
    func processData() { }
    func saveData() { }
    func showUI() { }
    func handleTap() { }
    // ... hundreds more methods
}

// ✅ Good - split responsibilities
class ProductViewController: UIViewController {
    let viewModel: ProductViewModel
    let coordinator: ProductCoordinator
    
    // 100 lines - focused on UI only
}

class ProductViewModel {
    let repository: ProductRepository
    let analytics: AnalyticsService
    
    // 150 lines - business logic only
}
```

---

### circular_dependency
**What it detects**: Circular type dependencies  
**Common patterns**: A depends on B, B depends on A  
**Why it's bad**: Tight coupling, initialization issues  
**How to fix**: Use protocols or dependency injection

```swift
// ❌ Bad
class UserManager {
    var authManager: AuthManager
}
class AuthManager {
    var userManager: UserManager  // Circular!
}

// ✅ Good - protocol
protocol AuthDelegate: AnyObject {
    func didAuthenticate(user: User)
}

class UserManager: AuthDelegate {
    var authManager: AuthManager
}

class AuthManager {
    weak var delegate: AuthDelegate?  // No circular dependency
}
```

---

### dead-code (autofix: ✅ Suggested)
**What it detects**: Unused functions, properties, types  
**Common patterns**: Private/internal symbols with no references  
**Why it's bad**: Code bloat, maintenance overhead  
**How to fix**: Remove unused code (verify first!)

```swift
// ❌ Bad
class MyClass {
    private func unusedHelper() {  // No callers
        // ...
    }
    
    private var unusedProperty = 0  // Never read
}

// ✅ Good - remove unused code
class MyClass {
    // Only used members remain
}
```

**⚠️ Caveat**: May produce false positives for:
- Reflection/dynamic dispatch usage
- Protocol witnesses
- Cross-module boundaries
- `self.property` in complex expressions

Always verify before deleting!

---

### Other Architectural Rules (Brief)

**layered_dependencies**: Enforces one-way layer dependencies  
**module_boundary**: Ensures proper module encapsulation  
**global_state**: Detects global mutable state  
**circular_dependency_graph**: Graph-based cycle detection  
**enhanced_god_class**, **god_class_enhanced**: Advanced god class detection  
**enhanced_layered_dependencies**: Custom layer validation  
**coupling_metrics**: Measures type coupling  
**architectural_health**: Overall health score  
**import_direction**: Validates import direction  
**foundation-in-core**: Flags Foundation in core logic  
**versioned-type**: Ensures API versioning  
**swiftui-stateobject-init**: StateObject access control

---

## Complexity Rules (5 rules)

### cyclomatic_complexity
**What it detects**: Functions with too many branches  
**Threshold**: > 10 branches  
**Why it's bad**: Hard to test, understand, maintain  
**How to fix**: Extract methods, simplify logic

```swift
// ❌ Bad (complexity: 12)
func validateOrder(_ order: Order) -> Bool {
    if order.items.isEmpty { return false }
    if order.total < 0 { return false }
    if order.customer == nil { return false }
    if !order.isPaid { return false }
    if order.isShipped && !order.hasTracking { return false }
    // ... 7 more conditions
    return true
}

// ✅ Good - extract validations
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

---

### nesting_depth
**What it detects**: Excessive nesting  
**Threshold**: > 4 levels  
**Why it's bad**: Hard to read and understand  
**How to fix**: Use `guard` and early returns

```swift
// ❌ Bad (5 levels deep)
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

// ✅ Good - guard statements
func process(data: Data?) {
    guard let data = data, data.count > 0 else { return }
    guard let parsed = parse(data), parsed.isValid else { return }
    guard save(parsed) else { return }
    notify()
}
```

---

### function_length
**What it detects**: Functions exceeding 50 lines  
**Why it's bad**: Hard to understand, likely doing too much  
**How to fix**: Extract helper methods

```swift
// ❌ Bad (80 lines)
func processOrder() {
    // 80 lines of code
}

// ✅ Good - split into focused methods
func processOrder() {
    validateOrder()
    calculateTotal()
    applyDiscounts()
    processPayment()
    updateInventory()
    sendConfirmation()
}
```

---

### Other Complexity Rules (Brief)

**optional-chaining-depth**: Detects excessive `?.?.?.?` chaining  
**swiftui-view-body-complexity**: Flags complex SwiftUI body properties

---

## Performance Rules (12 rules)

### string_concatenation_loop (autofix: ✅ Safe)
**What it detects**: String concatenation in loops  
**Why it's bad**: Quadratic time complexity  
**How to fix**: Use `joined()` or pre-allocate

```swift
// ❌ Bad - O(n²)
var result = ""
for item in items {
    result += item.description  // Creates new string each time!
}

// ✅ Good - O(n) (autofix provides)
let result = items.map { $0.description }.joined()

// ✅ Also good
let result = items.map { $0.description }.joined(separator: ", ")
```

---

### regex_compilation_in_loop
**What it detects**: Regex compiled repeatedly in loops  
**Why it's bad**: Compilation overhead on every iteration  
**How to fix**: Compile once outside loop

```swift
// ❌ Bad
for string in strings {
    if string.contains(/\d{3}-\d{4}/) {  // Compiles every time!
        process(string)
    }
}

// ✅ Good
let phoneRegex = /\d{3}-\d{4}/
for string in strings {
    if string.contains(phoneRegex) {
        process(string)
    }
}
```

---

### repeated_allocation
**What it detects**: Array/collection allocations in loops  
**Why it's bad**: Repeated reallocation overhead  
**How to fix**: Pre-allocate with `reserveCapacity`

```swift
// ❌ Bad
var results: [Int] = []
for i in 0..<10000 {
    results.append(i)  // May reallocate many times
}

// ✅ Good
var results: [Int] = []
results.reserveCapacity(10000)
for i in 0..<10000 {
    results.append(i)
}
```

---

### Other Performance Rules (Brief)

**large_struct_copy**: Flags large structs passed by value  
**large-value-type**: Detects value types exceeding size limits  
**arc_churn**: Detects excessive retain/release traffic  
**annotation-aware-allocation**: Tracks allocations in `@noalloc` code  
**container-in-loop**: Detects container creation in loops  
**copy-on-write**: Validates CoW semantics  
**deterministic-code**: Flags non-deterministic patterns  
**protocol-existential**: Detects expensive existential usage

---

## Security Rules (4 rules)

### hardcoded_secrets
**What it detects**: API keys, tokens, passwords in source  
**Patterns**: Strings matching secret patterns (API_KEY, token, password)  
**Why it's bad**: Credentials exposed in version control  
**How to fix**: Use environment variables or secure storage

```swift
// ❌ Bad
let apiKey = "sk_live_1234567890abcdef"
let password = "MyP@ssw0rd"
let token = "Bearer abc123xyz"

// ✅ Good
let apiKey = ProcessInfo.processInfo.environment["API_KEY"]!
let apiKey = KeychainManager.shared.get("apiKey")

// ✅ For development
#if DEBUG
let apiKey = "test_key"
#else
let apiKey = ProcessInfo.processInfo.environment["API_KEY"]!
#endif
```

---

### sql_injection_pattern
**What it detects**: String interpolation in SQL queries  
**Why it's bad**: SQL injection vulnerability  
**How to fix**: Use parameterized queries

```swift
// ❌ Bad
let query = "SELECT * FROM users WHERE name = '\(username)'"
database.execute(query)  // SQL injection risk!

// ✅ Good
let query = "SELECT * FROM users WHERE name = ?"
database.execute(query, parameters: [username])

// ✅ Good - ORM
let users = try database.query(User.self)
    .filter(\.$name == username)
    .all()
```

---

### Other Security Rules (Brief)

**insecure_crypto**: Detects weak crypto (MD5, SHA1, DES)  
**sensitive_logging**: Flags logging of passwords, tokens, PII

---

## Testing Rules (4 rules)

### async_test_timeout
**What it detects**: Async tests without timeouts  
**Why it's bad**: Tests may hang indefinitely  
**How to fix**: Add timeout specification

```swift
// ❌ Bad
func testFetchData() async {
    let data = await api.fetch()
    XCTAssertNotNil(data)  // May hang forever
}

// ✅ Good
func testFetchData() async {
    await fulfillment(timeout: 5.0) {
        let data = await api.fetch()
        XCTAssertNotNil(data)
    }
}
```

---

### Other Testing Rules (Brief)

**flaky_test_pattern**: Detects random values, timing dependencies  
**test_isolation**: Flags shared mutable state between tests  
**assertion_coverage**: Warns about tests missing assertions

---

## Quick Fix Patterns

**Most Common Fixes**:

```swift
// Force unwrap → Safe access
value! → value ?? default
value! → guard let value = value else { return }

// Force try → Error handling
try! expr → try? expr
try! expr → do { try expr } catch { handle }

// Force cast → Conditional cast
value as! Type → value as? Type ?? default
value as! Type → guard let typed = value as? Type else { return }

// Strong capture → Weak capture
{ self.method() } → { [weak self] in self?.method() }

// Task fire-forget → Acknowledged
Task { } → let _ = Task { }

// String concat → Joined
result += str → strings.joined()

// Regex in loop → Compiled
for x in y { /regex/ } → let r = /regex/; for x in y { r }
```

---

## AI Agent Priority Guide

**Fix immediately** (prevent crashes/security issues):
1. `force_unwrap`, `force_try`, `force-cast`
2. `data_race`, `actor_isolation`
3. `hardcoded_secrets`, `sql_injection_pattern`

**Fix soon** (prevent bugs/leaks):
4. `weak_delegate`, `weak-self-capture`, `combine_retain_cycle`
5. `fire-and-forget-task`, `actor-reentrancy-issue`
6. `swallowed_error`, `concealed-error`

**Improve over time** (code quality):
7. `god_class`, `circular_dependency`
8. `cyclomatic_complexity`, `nesting_depth`, `function_length`
9. Performance rules
10. Testing rules

---

**For complete documentation, see:**
- [README.md](../README.md) - Full guide
- [RulesRoadmap.md](../RulesRoadmap.md) - Rule reference table
- [Documentation/RuleReference.md](../Documentation/RuleReference.md) - Detailed rule docs
