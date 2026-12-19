import os

/// iOS 17-compatible stand-ins for `Synchronization.Mutex` and
/// `Synchronization.Atomic` (both iOS 18+), backed by `OSAllocatedUnfairLock`.
nonisolated enum OpenCodeAtomicOrdering {
  case relaxed
  case acquiring
  case releasing
  case acquiringAndReleasing
  case sequentiallyConsistent
}

nonisolated final class Mutex<Value>: @unchecked Sendable {
  private let lock: OSAllocatedUnfairLock<Value>

  init(_ initialValue: Value) {
    lock = OSAllocatedUnfairLock(uncheckedState: initialValue)
  }

  func withLock<Result>(_ body: (inout Value) throws -> Result) rethrows -> Result {
    try lock.withLockUnchecked(body)
  }
}

nonisolated final class Atomic<Value>: @unchecked Sendable {
  private let lock: OSAllocatedUnfairLock<Value>

  init(_ initialValue: Value) {
    lock = OSAllocatedUnfairLock(uncheckedState: initialValue)
  }

  func load(ordering: OpenCodeAtomicOrdering = .relaxed) -> Value {
    lock.withLockUnchecked { $0 }
  }

  func store(_ value: Value, ordering: OpenCodeAtomicOrdering = .relaxed) {
    lock.withLockUnchecked { $0 = value }
  }

  @discardableResult
  func exchange(_ value: Value, ordering: OpenCodeAtomicOrdering = .relaxed) -> Value {
    lock.withLockUnchecked { current in
      let previous = current
      current = value
      return previous
    }
  }
}

nonisolated extension Atomic where Value: FixedWidthInteger {
  @discardableResult
  func add(
    _ operand: Value,
    ordering: OpenCodeAtomicOrdering = .relaxed
  ) -> (oldValue: Value, newValue: Value) {
    wrappingAdd(operand, ordering: ordering)
  }

  @discardableResult
  func wrappingAdd(
    _ operand: Value,
    ordering: OpenCodeAtomicOrdering = .relaxed
  ) -> (oldValue: Value, newValue: Value) {
    lock.withLockUnchecked { current in
      let previous = current
      current &+= operand
      return (previous, current)
    }
  }
}
