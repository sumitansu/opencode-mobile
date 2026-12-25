import Foundation

/// One session in the phone's recent list, sent so the Watch can show the
/// drawer before its first network round trip. Titles and project names
/// only: never message text or credentials.
nonisolated struct WatchSessionSummary: Codable, Equatable, Sendable, Identifiable {
  var id: String
  var title: String
  var projectName: String?
  var isPinned: Bool
}

/// The phone's latest server credentials and session state, sent from the
/// iPhone app to the paired Watch over WatchConnectivity. The Watch stores
/// the server in its own keychain once and talks to the server directly.
nonisolated struct WatchSyncPayload: Codable, Equatable, Sendable {
  static let currentVersion = 1
  static let contextKey = "payload"

  var version = Self.currentVersion
  var clear = false
  var server: OpenCodeServer?
  var serverKey: String?
  var activeSessionID: String?
  var sessions: [WatchSessionSummary] = []
  var sentAt: Date = Date()

  func encoded() -> Data? {
    try? JSONEncoder().encode(self)
  }

  static func decode(_ data: Data) -> Self? {
    guard let payload = try? JSONDecoder().decode(Self.self, from: data),
          payload.version == currentVersion else { return nil }
    return payload
  }
}
