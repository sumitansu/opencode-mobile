import Combine
import Foundation
import WatchConnectivity

/// Non-secret Watch state kept between launches.
struct WatchStoredState: Codable, Equatable {
  var serverKey: String?
  var activeSessionID: String?
  var lastPhoneSessionID: String?
  var sessions: [WatchSessionSummary] = []
  var updatedAt: Date?
}

/// The Watch's own keychain item for the server credentials plus
/// `UserDefaults` for the session selection and cached list.
struct WatchCredentialStore {
  private let keychain = KeychainStorage.deviceOnly(service: "ai.opencode.mobilecode.watch", accessGroup: nil)
  private let stateKey = "ai.opencode.watch.state.v1"

  func loadServer() -> OpenCodeServer? {
    guard let data = keychain.data(for: "server") else { return nil }
    return try? JSONDecoder().decode(OpenCodeServer.self, from: data)
  }

  func saveServer(_ server: OpenCodeServer) {
    guard let data = try? JSONEncoder().encode(server) else { return }
    _ = keychain.set(data, for: "server")
  }

  func deleteServer() {
    keychain.remove("server")
  }

  func loadState() -> WatchStoredState {
    guard let data = UserDefaults.standard.data(forKey: stateKey),
          let state = try? JSONDecoder().decode(WatchStoredState.self, from: data)
    else { return WatchStoredState() }
    return state
  }

  func saveState(_ state: WatchStoredState) {
    guard let data = try? JSONEncoder().encode(state) else { return }
    UserDefaults.standard.set(data, forKey: stateKey)
  }
}

/// Receives server credentials and the phone's current session over
/// WatchConnectivity, and asks the phone for them when the Watch opens.
final class WatchPhoneLink: NSObject, WCSessionDelegate, ObservableObject {
  @Published private(set) var isPhoneReachable = false
  var onPayload: ((WatchSyncPayload) -> Void)?
  var onReachability: ((Bool) -> Void)?

  private var started = false

  func start() {
    guard !started, WCSession.isSupported() else { return }
    started = true
    let session = WCSession.default
    session.delegate = self
    session.activate()
  }

  func requestCredentials() {
    guard WCSession.isSupported() else { return }
    let session = WCSession.default
    guard session.activationState == .activated else { return }
    process(session.receivedApplicationContext)
    updateReachability(session.isReachable)
    guard session.isReachable else { return }
    session.sendMessage(
      ["request": "credentials"],
      replyHandler: { [weak self] reply in self?.process(reply) },
      errorHandler: { _ in }
    )
  }

  private func process(_ dictionary: [String: Any]) {
    guard let data = dictionary[WatchSyncPayload.contextKey] as? Data,
          let payload = WatchSyncPayload.decode(data)
    else { return }
    DispatchQueue.main.async { [weak self] in
      self?.onPayload?(payload)
    }
  }

  private func updateReachability(_ reachable: Bool) {
    DispatchQueue.main.async { [weak self] in
      guard let self, self.isPhoneReachable != reachable else { return }
      self.isPhoneReachable = reachable
      self.onReachability?(reachable)
    }
  }

  // MARK: WCSessionDelegate

  func session(
    _ session: WCSession,
    activationDidCompleteWith activationState: WCSessionActivationState,
    error: Error?
  ) {
    updateReachability(session.isReachable)
    guard activationState == .activated else { return }
    process(session.receivedApplicationContext)
    requestCredentials()
  }

  func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
    process(applicationContext)
  }

  func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
    process(message)
  }

  func sessionReachabilityDidChange(_ session: WCSession) {
    updateReachability(session.isReachable)
    if session.isReachable {
      requestCredentials()
    }
  }
}
