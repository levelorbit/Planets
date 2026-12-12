import Foundation

// SAFETY: Caller guarantees exclusive thread ownership transfer for the wrapped value.
struct Unchecked<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

let debugTracing = ProcessInfo.processInfo.environment["PLANETS_DEBUG"] != nil

func trace(_ message: @autoclosure () -> String) {
    guard debugTracing else { return }
    FileHandle.standardError.write(Data("[\(String(format: "%.3f", Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1000)))] \(message())\n".utf8))
}
