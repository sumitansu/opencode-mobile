import Dependencies
import Foundation
import WatchConnectivity

/// The iPhone's half of the Watch link: keeps the Watch's server credentials
/// and current session in sync over WatchConnectivity. The Watch then talks
/// to the OpenCode server directly (Wi-Fi / cellular), so answering a
/// question doesn't depend on the phone being in the foreground.
nonisolated enum WatchBridge {
  static func start() {
    WatchBridgeSession.shared.start()
  }

  static func refresh() {
    WatchBridgeSession.shared.refresh()
  }
}

nonisolated struct WatchBridgeClient: Sendable {
  var start: @Sendable () -> Void
  var refresh: @Sendable () -> Void
}

nonisolated extension WatchBridgeClient: DependencyKey {
  static let liveValue = WatchBridgeClient(
    start: { WatchBridge.start() },
    refresh: { WatchBridge.refresh() }
  )

  static let testValue = WatchBridgeClient(start: {}, refresh: {})
}

nonisolated extension DependencyValues {
  var watchBridge: WatchBridgeClient {
    get { self[WatchBridgeClient.self] }
    set { self[WatchBridgeClient.self] = newValue }
  }
}

/// One process-wide backing for the `watchBridge` dependency.
nonisolated private final class WatchBridgeSession: NSObject, WCSessionDelegate, @unchecked Sendable {
  fileprivate static let shared = WatchBridgeSession()

  func start() {
    guard WCSession.isSupported() else { return }
    let session = WCSession.default
    session.delegate = self
    session.activate()
  }

  func refresh() {
    guard WCSession.isSupported() else { return }
    let session = WCSession.default
    guard session.activationState == .activated, session.isPaired else { return }
    guard let data = Self.currentPayload().encoded() else { return }
    do {
      try session.updateApplicationContext([WatchSyncPayload.contextKey: data])
    } catch {
      AppLog.app.debug("Watch sync context skipped: code=\((error as NSError).code)")
    }
  }

  private static func currentPayload() -> WatchSyncPayload {
    guard let credentials = ShareCredentialStore.live.load() else {
      return WatchSyncPayload(clear: true, sentAt: Date())
    }
    let directory = SessionDirectory.loadOrEmpty()
    let serverKey = ShareConversation.serverKey(for: credentials.serverID)
    let entry = directory.servers[serverKey]
    var summaries: [WatchSessionSummary] = []
    if let entry {
      let pinned = Set(entry.pinnedIDs)
      var seen = Set<String>()
      for session in entry.pinned + entry.recents.prefix(60) where seen.insert(session.id).inserted {
        summaries.append(WatchSessionSummary(
          id: session.id,
          title: session.title,
          projectName: session.projectName,
          isPinned: pinned.contains(session.id)
        ))
      }
    }
    return WatchSyncPayload(
      server: credentials.server,
      serverKey: serverKey,
      activeSessionID: entry?.lastViewedSessionID,
      sessions: summaries,
      sentAt: Date()
    )
  }

  private func reply(with payload: WatchSyncPayload, to replyHandler: ([String: Any]) -> Void) {
    if let data = payload.encoded() {
      replyHandler([WatchSyncPayload.contextKey: data])
    } else {
      replyHandler(["error": "encodingFailed"])
    }
  }

  // MARK: WCSessionDelegate

  func session(
    _ session: WCSession,
    activationDidCompleteWith activationState: WCSessionActivationState,
    error: Error?
  ) {
    if let error {
      AppLog.app.debug("Watch link activation error: code=\((error as NSError).code)")
    }
    guard activationState == .activated else { return }
    refresh()
  }

  func sessionDidBecomeInactive(_ session: WCSession) {}

  func sessionDidDeactivate(_ session: WCSession) {
    session.activate()
  }

  func session(
    _ session: WCSession,
    didReceiveMessage message: [String: Any],
    replyHandler: @escaping ([String: Any]) -> Void
  ) {
    guard message["request"] as? String == "credentials" else {
      replyHandler(["error": "unknownRequest"])
      return
    }
    reply(with: Self.currentPayload(), to: replyHandler)
  }

  func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
    if message["request"] as? String == "credentials" {
      refresh()
    }
  }
}
