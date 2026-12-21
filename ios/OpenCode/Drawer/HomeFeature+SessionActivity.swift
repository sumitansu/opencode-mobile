import ComposableArchitecture
import Foundation

/// Session Live Activity (Experimental): a send from this phone starts the
/// run's activity while the app is on screen (ActivityKit starts one only
/// then), and Home keeps it current while the app runs. Away, the stream's
/// half minute and one background wait are all it gets: there is no push,
/// so a run still going after that shows its last state until the app
/// runs again.
extension HomeFeature.State {
  func sessionActivityTitle(for sessionID: String, fallback: String) -> String {
    sessions.first(where: { $0.id == sessionID })?.title.nonEmpty
      ?? (sessionDetail?.session?.id == sessionID ? sessionDetail?.session?.title.nonEmpty : nil)
      ?? fallback
  }

  /// The screen holding the followed root's live state: the root detail, or a
  /// pushed screen when the root itself is pushed aside.
  func sessionActivityDetail(for id: String) -> SessionFeature.State? {
    if let detail = sessionDetail, detail.session?.id == id || detail.familyRootID == id { return detail }
    return subagentStack.last { $0.session?.id == id || $0.familyRootID == id }
  }

  /// The screens holding the followed root: the root detail and any pushed
  /// subagent screen, newest first (a pushed screen hides the root).
  func sessionActivityScreens(for id: String) -> [SessionFeature.State] {
    var screens = Array(subagentStack.reversed())
    if let detail = sessionDetail,
       !screens.contains(where: { $0.navigationID == detail.navigationID }) {
      screens.append(detail)
    }
    return screens.filter { $0.session?.id == id || $0.familyRootID == id }
  }

  /// The pending question on the followed root, with choices only when one
  /// tap answers the whole form; free text, several fields or pages open the app.
  func sessionActivityQuestion(for id: String) -> SessionActivityAttributes.Question? {
    let screens = sessionActivityScreens(for: id)
    // A form answered on one screen stays settled across the stack.
    let settled = Set(screens.flatMap { $0.respondingRequestIDs.union($0.completedRequestIDs) })
    for screen in screens {
      let docked = screen.dockRequestID.flatMap { requestID in
        screen.formRequests.first { $0.id == requestID }
      }
      let candidate = docked?.isQuestion == true ? docked : screen.formRequests.first(where: \.isQuestion)
      guard let form = candidate, !settled.contains(form.id) else { continue }
      let fields = form.activeFields(answers: screen.formAnswers[form.id] ?? [:])
      guard let field = fields.first else { continue }
      let prompt = RequestDockAnswer.prompt(for: field, in: form)
      let options = RequestDockAnswer.options(for: field)
      let canAnswer = fields.count == 1
        && (field.type == .string || field.type == .boolean)
        && !options.isEmpty && options.count <= 4
        && (screen.questionPageIndices[form.id] ?? 0) == 0
      return .init(
        requestID: form.id,
        prompt: prompt,
        options: canAnswer ? options.map { .init(value: $0.value, label: $0.label) } : []
      )
    }
    return nil
  }

  /// Tools the followed run has used this turn (its newest window).
  static func sessionActivityToolCount(in items: [OpenCodeTranscriptItem]) -> Int {
    var count = 0
    for item in items.reversed() {
      switch item {
      case .userText, .userImages, .userFiles: return count
      case .tool: count += 1
      default: continue
      }
    }
    return count
  }

  /// The running count and the drawer's blue (catch-up), red (failed) and
  /// yellow (needs input) totals.
  func sessionActivityMetrics(
    id: String,
    detail: SessionFeature.State?,
    isWorking: Bool,
    needsInput: Bool
  ) -> (concurrent: Int, catchUp: Int, errors: Int, questions: Int) {
    let rootIDs = Set(sessions.filter { $0.parentID == nil }.map(\.id))
    let busy = busySessionIDs
    let runningRoots = busy.intersection(rootIDs)
    var concurrent = runningRoots.count
    if isWorking, !runningRoots.contains(id), !(rootIDs.contains(id) && busy.contains(id)) {
      concurrent += 1
    }
    let status = statusSnapshot()
    var catchUp = 0
    for session in sessions where session.parentID == nil && !attentionSessionIDs.contains(session.id) {
      if status.needsCatchUp(session) { catchUp += 1 }
    }
    let attentionRoots = SessionActivity.ancestors(of: attentionSessionIDs, parents: knownParents)
      .intersection(rootIDs)
    var questions = attentionRoots.count
    if needsInput, !attentionRoots.contains(id) { questions += 1 }
    var failedRoots = Set<String>()
    for (sessionID, items) in transcriptCache where rootIDs.contains(sessionID) {
      if WorkingRun.outcome(of: items) == .failed { failedRoots.insert(sessionID) }
    }
    if let detail, let detailID = detail.familyRootID ?? detail.session?.id,
       rootIDs.contains(detailID), WorkingRun.outcome(of: detail.items) == .failed {
      failedRoots.insert(detailID)
    }
    return (concurrent, catchUp, failedRoots.count, questions)
  }

  /// The tracked run as the activity shows it.
  var sessionActivityRun: SessionLiveActivity.Run? {
    guard let tracked = sessionActivity else { return nil }
    let id = tracked.attributes.sessionID
    let detail = sessionActivityDetail(for: id)
    let title = sessionActivityTitle(for: id, fallback: tracked.content.title)
    // Over, with all it can show: nothing left to read.
    if tracked.content.phase == .failed || (tracked.content.phase == .done && tracked.content.preview != nil) {
      var settled = SessionLiveActivity.Run(
        title: title, isServerActive: false, isWorking: false, needsInput: false, preview: tracked.content.preview
      )
      settled.concurrentRuns = tracked.content.concurrentRuns
      settled.catchUpCount = tracked.content.catchUpCount
      settled.errorCount = tracked.content.errorCount
      settled.questionCount = tracked.content.questionCount
      settled.toolCount = tracked.content.toolCount
      settled.subagentCount = tracked.content.subagentCount
      settled.contextPercent = tracked.content.contextPercent
      settled.goalStatus = tracked.content.goalStatus
      return settled
    }
    let isServerActive = busySessionIDs.contains(id)
    let waitedIdle = tracked.settledItems != nil
    let isWorking: Bool = if waitedIdle {
      false
    } else if let detail {
      // The open screen awaits the reply from the send on.
      detail.isRunning || isServerActive
    } else {
      // Elsewhere, it works until the server has run it and stopped.
      isServerActive || !tracked.sawServerRun
    }
    let needsAttention = attentionSessionIDs.contains(id)
      || SessionActivity.ancestors(of: attentionSessionIDs, parents: knownParents).contains(id)
    let question = waitedIdle ? nil : sessionActivityQuestion(for: id)
    let needsInput = !waitedIdle && (needsAttention || detail?.dockRequestID != nil || question != nil)
    var run = SessionLiveActivity.Run(
      title: title, isServerActive: isServerActive, isWorking: isWorking, needsInput: needsInput, step: tracked.step
    )
    if !isWorking, !needsInput, let items = tracked.settledItems ?? detail?.items ?? transcriptCache[id] {
      run.outcome = WorkingRun.outcome(of: items)
      run.preview = SessionLiveActivity.preview(in: items)
    }
    let metrics = sessionActivityMetrics(id: id, detail: detail, isWorking: isWorking, needsInput: needsInput)
    run.concurrentRuns = metrics.concurrent > 0 ? metrics.concurrent : nil
    run.catchUpCount = metrics.catchUp > 0 ? metrics.catchUp : nil
    run.errorCount = metrics.errors > 0 ? metrics.errors : nil
    run.questionCount = metrics.questions > 0 ? metrics.questions : nil
    if let detail {
      let tools = Self.sessionActivityToolCount(in: detail.items)
      run.toolCount = tools > 0 ? tools : nil
      let activeBelow = activeSessionIDs.filter {
        $0 != id && SessionActivity.ancestors(of: [$0], parents: knownParents).contains(id)
      }.count
      let subagents = max(detail.activeSubagents.count, activeBelow)
      run.subagentCount = subagents > 0 ? subagents : nil
      if let fraction = detail.contextFraction { run.contextPercent = Int((fraction * 100).rounded()) }
    }
    if let status = detail?.goal?.status ?? sessionSnapshots[id]?.goal?.status {
      switch status {
      case .active: run.goalStatus = .active
      case .paused: run.goalStatus = .paused
      case .complete: run.goalStatus = .complete
      }
    }
    if needsInput { run.question = question }
    return run
  }

  /// Whether a fast stream action can change what the followed run shows.
  /// Settled, only a missing Done preview can still catch up, and only its
  /// own session's items bring it; failed or Done with a preview, stream
  /// traffic changes nothing (a rename comes by the full path).
  func streamMovesSessionActivity(_ action: HomeFeature.Action) -> Bool {
    guard let tracked = sessionActivity else { return false }
    guard tracked.content.phase.isSettled else { return true }
    guard tracked.content.phase == .done, tracked.content.preview == nil else { return false }
    let id = tracked.attributes.sessionID
    switch action {
    case let .serverEvent(.contentBatch(sessionID, _)), let .serverEvent(.messageInvalidated(sessionID)),
         let .transcriptPrefetched(sessionID, _), let .cachedTranscriptRefreshed(sessionID, _):
      return sessionID == id
    case .sessionDetail:
      return sessionDetail?.session?.id == id
    default:
      return true
    }
  }
}

extension HomeFeature {
  /// An accepted send from the open screen (or the session a draft's send
  /// created) starts following its run, replacing any run before.
  func startSessionActivity(_ state: inout State, sessionID: String, startedAt: Date? = nil) -> Effect<Action> {
    guard experimentalFeatures(.sessionLiveActivity) else { return .none }
    let title = state.sessionActivityTitle(for: sessionID, fallback: "New session")
    let attributes = SessionActivityAttributes(
      serverKey: SessionDirectory.serverKey(for: state.server.persistenceID),
      sessionID: sessionID
    )
    let content = SessionLiveActivity.Content(title: title, phase: .working, startedAt: startedAt ?? now)
    state.sessionActivity = SessionLiveActivity.Tracked(attributes: attributes, content: content)
    let sessionLiveActivity = sessionLiveActivity
    return .merge(
      .cancel(id: CancelID.sessionActivityWait),
      .run { _ in await sessionLiveActivity.update(content, attributes) }
    )
  }

  /// Follows the last-opened session when the experiment is on: a run started
  /// anywhere (another device, a subagent) or a pending request starts or
  /// switches the activity, and opening an idle session ends the old one.
  func adoptSessionActivity(_ state: inout State, sessionID: String? = nil) -> Effect<Action> {
    guard experimentalFeatures(.sessionLiveActivity) else { return .none }
    guard let id = sessionID
      ?? state.sessionDetail?.familyRootID
      ?? state.sessionDetail?.session?.id else { return .none }
    if state.sessionActivity?.attributes.sessionID == id { return .none }
    let screens = state.sessionActivityScreens(for: id)
    let busy = state.busySessionIDs.contains(id)
      || state.activeSessionIDs.contains(id)
      || screens.contains { $0.isRunning || $0.isBusy }
    let attention = state.attentionSessionIDs.contains(id)
      || SessionActivity.ancestors(of: state.attentionSessionIDs, parents: state.knownParents).contains(id)
    let waiting = screens.contains { $0.dockRequestID != nil || $0.hasPendingRequests }
    if busy || attention || waiting {
      return startSessionActivity(&state, sessionID: id)
    }
    guard state.sessionActivity != nil else { return .none }
    return stopSessionActivity(&state)
  }

  /// The run's steps come from its live events, wherever the session is.
  func noteSessionActivityStep(_ state: inout State, sessionID: String, events: [OpenCodeLiveContentEvent]) {
    guard let trackedID = state.sessionActivity?.attributes.sessionID,
          trackedID == sessionID
            || SessionActivity.ancestors(of: [sessionID], parents: state.knownParents).contains(trackedID),
          let step = SessionLiveActivity.step(after: events),
          state.sessionActivity?.step != step else { return }
    state.sessionActivity?.step = step
  }

  /// Leaving with the run still going: one long poll for its end inside the
  /// background time the system gives, then a read for its reply.
  func waitToSettleSessionActivity(_ state: State) -> Effect<Action> {
    guard experimentalFeatures(.sessionLiveActivity), let tracked = state.sessionActivity,
          !tracked.content.phase.isSettled, tracked.settledItems == nil
    else { return .none }
    let server = state.server
    let sessionID = tracked.attributes.sessionID
    let openCodeClient = openCodeClient
    let backgroundTask = backgroundTask
    let clock = clock
    return .run { send in
      let end = await backgroundTask.begin("Session activity")
      defer { end() }
      let idle = await withTaskGroup(of: Bool.self) { group in
        group.addTask { (try? await openCodeClient.waitForIdle(server, sessionID)) != nil }
        group.addTask {
          try? await clock.sleep(for: SessionLiveActivity.backgroundWait)
          return false
        }
        let first = await group.next() ?? false
        group.cancelAll()
        return first
      }
      guard idle, !Task.isCancelled,
            let items = try? await openCodeClient.transcript(server, sessionID, SessionLiveActivity.settledReadLimit)
      else { return }
      await send(.sessionActivitySettled(sessionID: sessionID, items: items))
    }
    .cancellable(id: CancelID.sessionActivityWait, cancelInFlight: true)
  }

  /// Idle before the server ran it means the send hadn't started its run
  /// yet: not an end.
  func noteSessionActivitySettled(_ state: inout State, sessionID: String, items: [OpenCodeTranscriptItem]) {
    guard state.sessionActivity?.attributes.sessionID == sessionID,
          state.sessionActivity?.sawServerRun == true else { return }
    state.sessionActivity?.settledItems = items
  }

  /// The experiment switched off: the activity goes, and with it the
  /// tracking and any background wait.
  func stopSessionActivity(_ state: inout State) -> Effect<Action> {
    guard state.sessionActivity != nil else { return .none }
    state.sessionActivity = nil
    let sessionLiveActivity = sessionLiveActivity
    return .merge(
      .cancel(id: CancelID.sessionActivityWait),
      .run { _ in await sessionLiveActivity.update(nil, nil) }
    )
  }

  /// Pushed only when what it shows changes.
  func syncSessionActivity(_ state: inout State) -> Effect<Action> {
    guard var tracked = state.sessionActivity else { return .none }
    guard experimentalFeatures(.sessionLiveActivity) else { return stopSessionActivity(&state) }
    let run = state.sessionActivityRun
    if run?.isServerActive == true { tracked.sawServerRun = true }
    guard let content = SessionLiveActivity.content(for: run, previous: tracked.content) else {
      return stopSessionActivity(&state)
    }
    let changed = content != tracked.content
    tracked.content = content
    if state.sessionActivity != tracked { state.sessionActivity = tracked }
    guard changed else { return .none }
    let attributes = tracked.attributes
    let sessionLiveActivity = sessionLiveActivity
    return .run { _ in await sessionLiveActivity.update(content, attributes) }
  }
}
