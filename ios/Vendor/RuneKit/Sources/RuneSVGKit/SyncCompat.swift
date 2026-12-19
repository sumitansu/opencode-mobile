import os

final class Mutex<Value>: @unchecked Sendable {
  private let lock: OSAllocatedUnfairLock<Value>

  init(_ initialValue: Value) {
    lock = OSAllocatedUnfairLock(uncheckedState: initialValue)
  }

  func withLock<Result>(_ body: (inout Value) throws -> Result) rethrows -> Result {
    try lock.withLockUnchecked(body)
  }
}
