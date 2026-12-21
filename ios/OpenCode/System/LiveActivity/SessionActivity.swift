import ActivityKit
import Foundation

/// Compiled into the app and the widget extension, like the call's: a run
/// started by a send from this phone reads on the Lock Screen and in the
/// Dynamic Island while the app is away (Session Live Activity,
/// Experimental). Tapping it opens the session, where a pending request
/// docks. No message text while it works: the Lock Screen is for anyone to
/// see.
nonisolated struct SessionActivityAttributes: ActivityAttributes, Hashable {
  nonisolated struct Question: Codable, Hashable, Sendable {
    nonisolated struct Option: Codable, Hashable, Sendable, Identifiable {
      var value: String
      var label: String
      var id: String { value }
    }

    var requestID: String
    /// The field's prompt. Never a transcript message.
    var prompt: String
    /// Empty when answering needs the app: free text, several fields or pages,
    /// or more choices than the row holds.
    var options: [Option]
  }

  nonisolated struct ContentState: Codable, Hashable, Sendable {
    enum Phase: String, Codable, Hashable, Sendable {
      case working, needsInput, done, failed

      /// Done or Failed: the run is over and the activity soon goes.
      var isSettled: Bool { self == .done || self == .failed }
    }

    enum GoalStatus: String, Codable, Hashable, Sendable {
      case active, paused, complete
    }

    var title: String
    var phase: Phase
    /// While working: the tool the agent is on, or a short status.
    var step: String?
    /// When done: the reply's opening line.
    var preview: String?
    /// When the send started the run; the system counts the timer from here.
    var startedAt: Date
    /// How many root sessions are running right now, this one included.
    var concurrentRuns: Int? = nil
    /// Sessions with unread finished work (blue).
    var catchUpCount: Int? = nil
    /// Sessions whose latest run failed (red).
    var errorCount: Int? = nil
    /// Sessions waiting on the person (yellow).
    var questionCount: Int? = nil
    /// Tools the followed run has used.
    var toolCount: Int? = nil
    /// Running subagents under the followed session.
    var subagentCount: Int? = nil
    /// Context window used, as a whole percent.
    var contextPercent: Int? = nil
    /// The followed session's goal, if it has one.
    var goalStatus: GoalStatus? = nil
    /// The pending question when one can be answered from the Lock Screen.
    var question: Question? = nil
  }

  /// `SessionDirectory.serverKey(for:)`, never an address.
  var serverKey: String
  var sessionID: String

  /// `opencode://session/<id>?server=<key>`, which the app routes like a
  /// tapped notification (`SystemAction(url:)`).
  var url: URL? {
    Self.url(serverKey: serverKey, sessionID: sessionID)
  }

  static func url(serverKey: String, sessionID: String, requestID: String? = nil) -> URL? {
    var components = URLComponents()
    components.scheme = "opencode"
    components.host = "session"
    components.path = "/" + sessionID
    var items = [URLQueryItem(name: "server", value: serverKey)]
    if let requestID { items.append(URLQueryItem(name: "request", value: requestID)) }
    components.queryItems = items
    return components.url
  }
}

/// A Lock Screen question's answer button, carried to Home (the intent runs in
/// the app's process). Without a listener the activity stays: the answer is
/// simply left for the app.
nonisolated enum SessionActivityCommand: Equatable, Sendable {
  case answer(requestID: String, value: String)
}

private nonisolated let sharedSessionActivityCommands = LiveActivityCommands<SessionActivityCommand>()

/// The app process's one channel between the Lock Screen answer buttons and
/// Home (the widget's copy has no listener, so its send returns false).
nonisolated enum SessionActivityCommandChannel {
  static var stream: AsyncStream<SessionActivityCommand> { sharedSessionActivityCommands.stream() }

  @discardableResult
  static func send(_ command: SessionActivityCommand) -> Bool {
    sharedSessionActivityCommands.send(command)
  }
}
