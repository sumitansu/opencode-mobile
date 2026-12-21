import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

struct SessionLiveActivityTests {
  typealias Content = SessionActivityAttributes.ContentState
  typealias Tracked = SessionLiveActivity.Tracked

  private let server = OpenCodeServer(url: "http://127.0.0.1:9", username: "opencode", password: "pw")
  private let open = OpenCodeSession(id: "ses_open", title: "Fix upload", projectID: "p", directory: "/work", updatedAt: Date(timeIntervalSince1970: 2_000))
  private let other = OpenCodeSession(id: "ses_other", title: "Other", projectID: "p", directory: "/work", updatedAt: Date(timeIntervalSince1970: 1_000))
  private let t0 = Date(timeIntervalSince1970: 3_000)

  private var attributes: SessionActivityAttributes {
    SessionActivityAttributes(serverKey: SessionDirectory.serverKey(for: server.persistenceID), sessionID: open.id)
  }

  private func working(step: String? = nil) -> Content {
    Content(title: open.title, phase: .working, step: step, startedAt: t0)
  }

  private func reply(_ text: String) -> [OpenCodeTranscriptItem] {
    [
      .userText(id: "msg_u1", text: "Fix the upload test"),
      .tool(id: "msg_a1-tool-1", call: OpenCodeToolCall(
        callID: "t1", name: "read", status: .completed, input: .object([:]), output: [], error: nil, metadata: [:]
      )),
      .assistantMarkdown(id: "msg_a1-text-0", blocks: OpenCodeMarkdownBlock.blocks(from: text)),
    ]
  }

  /// Home with the open session's run followed and the screen elsewhere.
  private func following(sawServerRun: Bool = false, active: Bool = false) -> HomeFeature.State {
    var state = HomeFeature.State(
      server: server,
      snapshot: .init(projects: [], sessions: [open, other], activeSessionIDs: active ? [open.id] : [])
    )
    state.sessionActivity = Tracked(attributes: attributes, content: working(), sawServerRun: sawServerRun)
    return state
  }

  // MARK: Mapping

  @Test
  func contentFollowsTheRunUntilItSettles() {
    let run = SessionLiveActivity.Run(title: "Renamed", isServerActive: true, isWorking: true, needsInput: false, step: "Shell")
    #expect(SessionLiveActivity.content(for: run, previous: working()) == Content(title: "Renamed", phase: .working, step: "Shell", startedAt: t0))

    var asking = run
    asking.needsInput = true
    #expect(SessionLiveActivity.content(for: asking, previous: working(step: "Shell"))?.phase == .needsInput)
    #expect(SessionLiveActivity.content(for: asking, previous: working(step: "Shell"))?.step == nil)

    var done = SessionLiveActivity.Run(title: open.title, isServerActive: false, isWorking: false, needsInput: false)
    done.outcome = .done
    done.preview = "All green"
    #expect(SessionLiveActivity.content(for: done, previous: working(step: "Shell"))
      == Content(title: open.title, phase: .done, preview: "All green", startedAt: t0))

    var failed = done
    failed.outcome = .failed
    #expect(SessionLiveActivity.content(for: failed, previous: working())?.phase == .failed)

    var stopped = done
    stopped.outcome = .interrupted
    #expect(SessionLiveActivity.content(for: stopped, previous: working()) == nil, "a stopped run has nothing left to follow")
    #expect(SessionLiveActivity.content(for: done, previous: nil) == nil)
    #expect(SessionLiveActivity.content(for: nil, previous: working()) == nil)

    // Settled, it stays settled; only a late preview catches up.
    let settled = Content(title: open.title, phase: .done, startedAt: t0)
    #expect(SessionLiveActivity.content(for: run, previous: settled) == Content(title: "Renamed", phase: .done, startedAt: t0))
    #expect(SessionLiveActivity.content(for: done, previous: settled)?.preview == "All green")
  }

  @Test
  func contentCarriesLiveCountsAndClearsTheQuestionOnceSettled() {
    var run = SessionLiveActivity.Run(title: open.title, isServerActive: true, isWorking: true, needsInput: false, step: "Read")
    run.concurrentRuns = 2
    run.catchUpCount = 1
    run.errorCount = 1
    run.questionCount = 2
    run.toolCount = 3
    run.subagentCount = 1
    run.contextPercent = 42
    run.goalStatus = .active
    let mapped = SessionLiveActivity.content(for: run, previous: working())
    #expect(mapped?.concurrentRuns == 2)
    #expect(mapped?.catchUpCount == 1)
    #expect(mapped?.errorCount == 1)
    #expect(mapped?.questionCount == 2)
    #expect(mapped?.toolCount == 3)
    #expect(mapped?.subagentCount == 1)
    #expect(mapped?.contextPercent == 42)
    #expect(mapped?.goalStatus == .active)
    #expect(mapped?.question == nil)

    var asking = run
    asking.needsInput = true
    asking.question = .init(
      requestID: "req_1", prompt: "Pick one?",
      options: [.init(value: "a", label: "A"), .init(value: "b", label: "B")]
    )
    let asked = SessionLiveActivity.content(for: asking, previous: working(step: "Read"))
    #expect(asked?.phase == .needsInput)
    #expect(asked?.step == nil)
    #expect(asked?.question?.requestID == "req_1")
    #expect(asked?.question?.prompt == "Pick one?")
    #expect(asked?.question?.options.map(\.label) == ["A", "B"])

    var done = run
    done.outcome = .done
    done.preview = "All done"
    done.question = asking.question
    let finished = SessionLiveActivity.content(for: done, previous: Content(
      title: open.title, phase: .needsInput, startedAt: t0,
      question: .init(requestID: "req_1", prompt: "Pick one?", options: [])
    ))
    #expect(finished?.phase == .done)
    #expect(finished?.preview == "All done")
    #expect(finished?.question == nil)
  }

  @Test
  func questionPayloadOffersChoicesOnlyWhenOneChoiceAnswersTheForm() throws {
    var state = following()
    state.sessionDetail = state.makeDetail(for: open, cachedItems: [])
    let single = try JSONDecoder().decode(OpenCodeFormRequest.self, from: Data(#"{"id":"frm_one","sessionID":"ses_open","title":"Questions","metadata":{"kind":"question"},"fields":[{"key":"q0","type":"string","description":"Pick one?","options":[{"value":"a","label":"A"},{"value":"b","label":"B"}]}]}"#.utf8))
    state.sessionDetail?.formRequests = [single]
    state.sessionDetail?.formAnswers = [single.id: single.defaultAnswers]
    let question = try #require(state.sessionActivityQuestion(for: open.id))
    #expect(question.requestID == single.id)
    #expect(question.prompt == "Pick one?")
    #expect(question.options == [.init(value: "a", label: "A"), .init(value: "b", label: "B")])

    let multiple = try JSONDecoder().decode(OpenCodeFormRequest.self, from: Data(#"{"id":"frm_two","sessionID":"ses_open","title":"Questions","metadata":{"kind":"question"},"fields":[{"key":"q0","type":"string","title":"A","options":[{"value":"a","label":"A"}]},{"key":"q1","type":"string","title":"B","options":[{"value":"b","label":"B"}]}]}"#.utf8))
    state.sessionDetail?.formRequests = [multiple]
    state.sessionDetail?.formAnswers = [multiple.id: multiple.defaultAnswers]
    let promptOnly = try #require(state.sessionActivityQuestion(for: open.id))
    #expect(promptOnly.requestID == multiple.id)
    #expect(promptOnly.options.isEmpty)
  }

  @Test
  func theStepNamesTheToolOrWhatTheAgentIsDoingNeverText() {
    #expect(SessionLiveActivity.step(after: [
      .textStarted(messageID: "m", ordinal: 0),
      .toolInputStarted(messageID: "m", toolID: "t", name: "bash"),
      .toolInputDelta(messageID: "m", toolID: "t", delta: "ls"),
    ]) == "Shell")
    #expect(SessionLiveActivity.step(after: [.reasoningStarted(messageID: "m", ordinal: 0)]) == "Thinking")
    #expect(SessionLiveActivity.step(after: [.textStarted(messageID: "m", ordinal: 1)]) == "Replying")
    #expect(SessionLiveActivity.step(after: [.textDelta(messageID: "m", ordinal: 0, delta: "secret")]) == nil)
  }

  @Test
  func thePreviewIsTheLastReplysOpeningLine() {
    #expect(SessionLiveActivity.preview(in: reply("The test   raced\nthe timer.\n\nMore detail.")) == "The test raced the timer.")
    let long = String(repeating: "word ", count: 40)
    let preview = SessionLiveActivity.preview(in: reply(long))
    #expect(preview?.count == SessionLiveActivity.previewLength)
    #expect(SessionLiveActivity.previewLength == 80)
    #expect(preview?.hasSuffix("…") == true)
    #expect(SessionLiveActivity.preview(in: reply("Done") + [.userText(id: "msg_u2", text: "Next")]) == nil, "a newer send has no reply yet")
    #expect(SessionLiveActivity.preview(in: reply("```\nlet x = 1\n```")) == nil)
  }

  @Test
  func theRunReadsWorkingUntilTheServerHasRunItAndStopped() {
    var state = following()
    #expect(state.sessionActivityRun?.title == open.title)
    #expect(state.sessionActivityRun?.isServerActive == false)
    #expect(state.sessionActivityRun?.isWorking == true)
    #expect(state.sessionActivityRun?.needsInput == false)
    #expect(state.sessionActivityRun?.concurrentRuns == 1)

    state.activeSessionIDs = [open.id]
    #expect(state.sessionActivityRun?.isServerActive == true)
    #expect(state.sessionActivityRun?.isWorking == true)

    state.sessionActivity?.sawServerRun = true
    state.activeSessionIDs = []
    state.transcriptCache[open.id] = reply("Fixed it.")
    #expect(state.sessionActivityRun?.isWorking == false)
    #expect(state.sessionActivityRun?.outcome == .done)
    #expect(state.sessionActivityRun?.preview == "Fixed it.")

    state.activeSessionIDs = [open.id]
    state.attentionSessionIDs = [open.id]
    #expect(state.sessionActivityRun?.needsInput == true)
  }

  // MARK: Home

  private func sendStore(enabled: Bool, pushes: LockIsolated<[Content?]>) -> TestStoreOf<HomeFeature> {
    var state = HomeFeature.State(server: server, snapshot: .init(projects: [], sessions: [open, other], activeSessionIDs: []))
    state.sessionDetail = SessionFeature.State(server: server, session: open, cachedItems: [])
    state.sessionDetail?.draft = "Fix the upload test"
    let store = TestStore(initialState: state) { HomeFeature() } withDependencies: {
      $0.continuousClock = ImmediateClock()
      $0.date.now = t0
      $0.uuid = .incrementing
      $0.experimentalFeatures = enabled ? .enabling([.sessionLiveActivity]) : .enabling([])
      $0.openCodeClient.homeAttention = { _, _, _ in [] }
      $0.openCodeClient.message = { _, _, _ throws(OpenCodeClientError) in
        throw OpenCodeClientError(message: "Missing", statusCode: 404)
      }
      $0.openCodeClient.sendPrompt = { _, _, _, _, _, _, _ in }
      $0.openCodeClient.waitForIdle = OpenCodeClient.neverIdle
      $0.openCodeClient.getSession = { [open] _, _ in open }
      $0.openCodeClient.pendingInputs = { _, _ in [] }
      $0.openCodeClient.transcript = { _, _, _ in [] }
      $0.sessionLiveActivity.update = { content, _ in pushes.withValue { $0.append(content) } }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    return store
  }

  /// A send starts following its run, Working; off, nothing changes.
  @Test
  func aSendStartsTheActivityOnlyWithTheExperimentOn() async {
    let pushes = LockIsolated<[Content?]>([])
    let store = sendStore(enabled: true, pushes: pushes)
    await store.send(.sessionDetail(.presented(.sendTapped)))
    for _ in 0..<100 where pushes.value.isEmpty { await Task.yield() }
    #expect(store.state.sessionActivity?.attributes == attributes)
    #expect(store.state.sessionActivity?.content.phase == .working)
    #expect(store.state.sessionActivity?.content.title == open.title)
    #expect(pushes.value.contains { $0?.phase == .working && $0?.title == open.title })
    await store.skipInFlightEffects()

    let offPushes = LockIsolated<[Content?]>([])
    let off = sendStore(enabled: false, pushes: offPushes)
    await off.send(.sessionDetail(.presented(.sendTapped)))
    for _ in 0..<100 { await Task.yield() }
    #expect(off.state.sessionActivity == nil)
    #expect(offPushes.value.isEmpty)
    await off.skipInFlightEffects()
  }

  /// The run's live events name its step, wherever the screen is.
  @Test
  func theStepFollowsTheRunsLiveEvents() async {
    let pushes = LockIsolated<[Content?]>([])
    let store = TestStore(initialState: following(sawServerRun: true, active: true)) { HomeFeature() } withDependencies: {
      $0.experimentalFeatures = .enabling([.sessionLiveActivity])
      $0.sessionLiveActivity.update = { content, _ in pushes.withValue { $0.append(content) } }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.serverEvent(.contentBatch(sessionID: open.id, events: [
      .toolInputStarted(messageID: "m", toolID: "t", name: "read"),
    ]))) {
      $0.sessionActivity?.step = "Read"
      $0.sessionActivity?.content.step = "Read"
    }
    // Another session's events change nothing.
    await store.send(.serverEvent(.contentBatch(sessionID: other.id, events: [
      .reasoningStarted(messageID: "m", ordinal: 0),
    ])))
    await store.finish()
    #expect(store.state.sessionActivity?.step == "Read")
    #expect(store.state.sessionActivity?.content.step == "Read")
    #expect(pushes.value.compactMap { $0?.step } == ["Read"])
  }

  /// Leaving with the run going, the background wait reads its end and
  /// settles it Done with the reply's opening line.
  @Test
  func theBackgroundWaitSettlesTheRun() async {
    let pushes = LockIsolated<[Content?]>([])
    let items = reply("Fixed the race.")
    let store = TestStore(initialState: following(sawServerRun: true, active: true)) { HomeFeature() } withDependencies: {
      $0.continuousClock = TestClock()
      $0.openCodeClient.waitForIdle = OpenCodeClient.idleNow
      $0.openCodeClient.transcript = { _, _, limit in
        #expect(limit == SessionLiveActivity.settledReadLimit)
        return items
      }
      $0.experimentalFeatures = .enabling([.sessionLiveActivity])
      $0.sessionLiveActivity.update = { content, _ in pushes.withValue { $0.append(content) } }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.sceneEnteredBackground) {
      $0.connection.isInBackground = true
      $0.appLeft(at: Date(timeIntervalSince1970: 0))
    }
    await store.receive(.sessionActivitySettled(sessionID: open.id, items: items)) {
      $0.sessionActivity?.settledItems = items
      $0.sessionActivity?.content.phase = .done
      $0.sessionActivity?.content.preview = "Fixed the race."
    }
    await store.finish()
    #expect(store.state.sessionActivity?.settledItems == items)
    #expect(store.state.sessionActivity?.content.phase == .done)
    #expect(store.state.sessionActivity?.content.preview == "Fixed the race.")
    let last = pushes.value.compactMap { $0 }.last
    #expect(last?.title == open.title)
    #expect(last?.phase == .done)
    #expect(last?.preview == "Fixed the race.")
    #expect(last?.startedAt == t0)
  }

  /// Idle before the server ran it means the send hadn't started its run
  /// yet: not an end.
  @Test
  func anIdleSessionBeforeItsRunIsNotAnEnd() async {
    let store = TestStore(initialState: following()) { HomeFeature() } withDependencies: {
      $0.experimentalFeatures = .enabling([.sessionLiveActivity])
    }
    await store.send(.sessionActivitySettled(sessionID: open.id, items: reply("Old reply")))
    await store.send(.sessionActivitySettled(sessionID: other.id, items: reply("Old reply")))
  }

  /// No run to follow: backgrounding waits on nothing.
  @Test
  func backgroundingWithoutARunWaitsOnNothing() async {
    var state = following()
    state.sessionActivity = nil
    let store = TestStore(initialState: state) { HomeFeature() } withDependencies: {
      $0.experimentalFeatures = .enabling([.sessionLiveActivity])
    }
    await store.send(.sceneEnteredBackground) {
      $0.connection.isInBackground = true
      $0.appLeft(at: Date(timeIntervalSince1970: 0))
    }
  }

  /// Switched off mid-run, the activity ends, the background wait is
  /// cancelled with its background time, and leaving again does nothing.
  @Test
  func switchingTheExperimentOffMidRunEndsTheActivityAndItsWork() async {
    let pushes = LockIsolated<[Content?]>([])
    let isOn = LockIsolated(true)
    let began = LockIsolated(0)
    let ended = LockIsolated(0)
    let store = TestStore(initialState: following(sawServerRun: true, active: true)) { HomeFeature() } withDependencies: {
      $0.continuousClock = TestClock()
      $0.experimentalFeatures = ExperimentalFeatures { feature in feature == .sessionLiveActivity && isOn.value }
      $0.backgroundTask.begin = { _ in
        began.withValue { $0 += 1 }
        return { ended.withValue { $0 += 1 } }
      }
      $0.openCodeClient.waitForIdle = OpenCodeClient.neverIdle
      $0.openCodeClient.transcript = { _, _, _ in
        Issue.record("A cancelled wait must not read the transcript")
        return []
      }
      $0.sessionLiveActivity.update = { content, _ in pushes.withValue { $0.append(content) } }
    }

    await store.send(.sceneEnteredBackground) {
      $0.connection.isInBackground = true
      $0.appLeft(at: Date(timeIntervalSince1970: 0))
    }
    for _ in 0..<100 where began.value == 0 { await Task.yield() }
    #expect(began.value == 1)

    isOn.setValue(false)
    await store.send(.settings(.experimentalFeatureChanged(.sessionLiveActivity, false))) {
      $0.sessionActivity = nil
    }
    for _ in 0..<100 where ended.value == 0 || pushes.value.isEmpty { await Task.yield() }
    #expect(ended.value == 1)
    #expect(pushes.value == [nil])

    await store.send(.sceneEnteredBackground)
    await store.finish()
    #expect(began.value == 1, "off, leaving starts no background work")
    #expect(pushes.value == [nil])
  }

  /// A pending request reads Needs your input; once the server runs it and
  /// stops, it's Done with the reply's opening line.
  @Test
  func needsInputThenDoneWithItsPreview() async {
    var state = following()
    state.transcriptCache[open.id] = reply("Fixed it.")
    let pushes = LockIsolated<[Content?]>([])
    let store = TestStore(initialState: state) { HomeFeature() } withDependencies: {
      $0.continuousClock = ImmediateClock()
      $0.date.now = t0
      $0.openCodeClient.homeAttention = { _, _, _ in
        try? await Task.sleep(for: .seconds(3600))
        return []
      }
      $0.openCodeClient.homeSnapshot = { _ in
        try? await Task.sleep(for: .seconds(3600))
        return .init(projects: [], sessions: [], activeSessionIDs: [])
      }
      $0.experimentalFeatures = .enabling([.sessionLiveActivity])
      $0.sessionLiveActivity.update = { content, _ in pushes.withValue { $0.append(content) } }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.serverEvent(.executionStarted(sessionID: open.id)))
    #expect(store.state.sessionActivity?.sawServerRun == true)
    await store.send(.serverEvent(.attentionChanged(askedSessionID: open.id)))
    #expect(store.state.sessionActivity?.content.phase == .needsInput)

    // Answered, it works again.
    await store.send(.attentionRefreshed([]))
    #expect(store.state.sessionActivity?.content.phase == .working)
    await store.send(.serverEvent(.executionEnded(sessionID: open.id)))
    #expect(store.state.sessionActivity?.content.phase == .done)
    #expect(store.state.sessionActivity?.content.preview == "Fixed it.")
    #expect(store.state.sessionActivity?.content.title == open.title)
    for _ in 0..<100 where pushes.value.count < 3 { await Task.yield() }
    let phases = pushes.value.compactMap { $0?.phase }
    #expect(phases.contains(.needsInput))
    #expect(phases.contains(.working))
    #expect(phases.last == .done)
    await store.skipInFlightEffects()
  }

  /// Settled, stream traffic costs the followed run nothing; a missing Done
  /// preview still catches up from its own session's items, then nothing does.
  @Test
  func aSettledRunSkipsStreamTrafficOnceItShowsAllItCan() async {
    var state = following(sawServerRun: true)
    state.sessionActivity?.content.phase = .done
    // Its reply read, not yet shown.
    state.transcriptCache[open.id] = reply("Fixed it.")
    let batch = HomeFeature.Action.serverEvent(.contentBatch(sessionID: open.id, events: [
      .textDelta(messageID: "m", ordinal: 0, delta: "x"),
    ]))
    let elsewhere = HomeFeature.Action.serverEvent(.contentBatch(sessionID: other.id, events: [
      .textDelta(messageID: "m", ordinal: 0, delta: "x"),
    ]))
    #expect(state.streamMovesSessionActivity(batch))
    #expect(!state.streamMovesSessionActivity(elsewhere), "another session's items can't bring its preview")
    var working = state
    working.sessionActivity?.content.phase = .working
    #expect(working.streamMovesSessionActivity(elsewhere))

    let pushes = LockIsolated<[Content?]>([])
    let store = TestStore(initialState: state) { HomeFeature() } withDependencies: {
      // The cached copy's next read waits out its pause, never reached here.
      $0.continuousClock = TestClock()
      $0.experimentalFeatures = .enabling([.sessionLiveActivity])
      $0.sessionLiveActivity.update = { content, _ in pushes.withValue { $0.append(content) } }
    }
    await store.send(elsewhere)
    await store.send(batch) {
      $0.backgroundTranscriptReads = [open.id: .delayed]
      $0.sessionActivity?.content.preview = "Fixed it."
    }
    #expect(!store.state.streamMovesSessionActivity(batch))
    var failed = store.state
    failed.sessionActivity?.content = Content(title: open.title, phase: .failed, startedAt: t0)
    #expect(!failed.streamMovesSessionActivity(batch))
    await store.send(batch)
    for _ in 0..<100 where pushes.value.isEmpty { await Task.yield() }
    #expect(pushes.value == [Content(title: open.title, phase: .done, preview: "Fixed it.", startedAt: t0)])
    await store.skipInFlightEffects()
  }

  /// A run stopped from the app ends its activity at once.
  @Test
  func aStoppedRunEndsTheActivity() async {
    var state = following(sawServerRun: true, active: true)
    state.transcriptCache[open.id] = [
      .userText(id: "msg_u1", text: "Go"),
      .info(id: "msg_a1-error", text: OpenCodeClient.stoppedRunText),
    ]
    let pushes = LockIsolated<[Content?]>([])
    let store = TestStore(initialState: state) { HomeFeature() } withDependencies: {
      $0.continuousClock = ImmediateClock()
      $0.openCodeClient.homeSnapshot = { _ in
        try? await Task.sleep(for: .seconds(3600))
        return .init(projects: [], sessions: [], activeSessionIDs: [])
      }
      $0.experimentalFeatures = .enabling([.sessionLiveActivity])
      $0.sessionLiveActivity.update = { content, _ in pushes.withValue { $0.append(content) } }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.serverEvent(.executionEnded(sessionID: open.id)))
    #expect(store.state.sessionActivity == nil)
    for _ in 0..<100 where pushes.value.isEmpty { await Task.yield() }
    #expect(pushes.value == [nil])
    await store.skipInFlightEffects()
  }

  // MARK: Leaving Home

  @Test
  func leavingHomeEndsAFollowedRunsActivity() async {
    var app = AppFeature.State()
    app.connection = .connected
    app.home = following(active: true)
    let pushes = LockIsolated<[Content?]>([])
    let store = TestStore(initialState: app) { AppFeature() } withDependencies: {
      $0.experimentalFeatures = .enabling([.sessionLiveActivity])
      $0.sessionLiveActivity.update = { content, _ in pushes.withValue { $0.append(content) } }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.pairingCodeScanned("not a pairing code"))
    await store.finish()
    #expect(store.state.home == nil)
    #expect(pushes.value == [nil])
  }
}
