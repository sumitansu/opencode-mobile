import ComposableArchitecture
import Foundation

/// What the goal pill's buttons send as `/goal`'s text.
nonisolated enum GoalCommand: String, Equatable, Sendable {
  case pause, resume, clear
}

extension SessionFeature {
  /// Tries for the goal: the first, then retries after 1 s and 2 s. A server
  /// that just started answers before its plugins load.
  nonisolated static let goalAttempts = 3

  /// Reads the session's goal, then keeps it by `rpc.opencode.goal.changed`.
  /// Merged into `refreshJobs`: open, reconnect, resume and background moves
  /// all read it; it is never polled.
  func readGoal(_ state: State) -> Effect<Action> {
    guard let session = state.session else { return .none }
    let server = state.server
    let client = openCodeClient
    let known = state.goal
    let clock = clock
    let sessionID = session.id
    let directory = session.directory
    return .run { send in
      var attempt = 0
      while true {
        do throws(OpenCodeClientError) {
          let goal = try await client.goal(server, directory, sessionID)
          if goal != known { await send(.goalChanged(sessionID: sessionID, goal: goal)) }
          return
        } catch {
          attempt += 1
          if attempt >= Self.goalAttempts || Task.isCancelled {
            AppLog.network.notice("Couldn’t read the goal: \(error.logSummary)")
            return
          }
          try? await clock.sleep(for: .seconds(1 << (attempt - 1)))
          if Task.isCancelled { return }
        }
      }
    }
    .cancellable(id: CancelID.goal, cancelInFlight: true)
  }

  /// The goal pill's state, its buttons' commands, and the events that keep it.
  func reduceGoal(_ state: inout State, _ action: Action, _ passes: inout Bool) -> Effect<Action> {
    switch action {
    case let .goalChanged(sessionID, goal):
      guard state.session?.id == sessionID else { return .none }
      if state.goal != goal { state.goal = goal }
      return .cancel(id: CancelID.goal)

    case let .goalCommandTapped(command):
      guard let sessionID = state.session?.id, !state.isSendingGoalCommand else { return .none }
      haptics.play(.tap)
      let server = state.server
      let client = openCodeClient
      state.isSendingGoalCommand = true
      return .run { send in
        var failed = false
        do throws(OpenCodeClientError) {
          try await client.sendCommand(server, sessionID, "goal", command.rawValue, OpenCodeAutocompleteMentions(), .steer)
        } catch {
          failed = true
          AppLog.network.notice("Couldn’t send the goal command: \(error.logSummary)")
        }
        await send(.goalCommandFinished(sessionID: sessionID, failed: failed))
      }

    case let .goalCommandFinished(sessionID, failed):
      guard state.session?.id == sessionID else { return .none }
      state.isSendingGoalCommand = false
      guard failed else { return .none }
      haptics.play(.error)
      appendInfo(&state, "Couldn’t update the goal")
      return .none

    default:
      passes = true
      return .none
    }
  }
}
