import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

@MainActor
struct BtwTests {
  private let server = OpenCodeServer(url: "http://localhost:9", username: "opencode", password: "pw")
  private let session = OpenCodeSession(
    id: "ses_btw",
    title: "By the Way",
    projectID: "proj_1",
    directory: "/Users/kit/code/opencode-ios",
    updatedAt: Date(timeIntervalSince1970: 1_000)
  )

  private func makeStore(
    _ btw: SessionFeature.State.BtwState,
    activePicker: SessionFeature.State.ActivePicker? = .btw
  ) -> TestStoreOf<SessionFeature> {
    var state = SessionFeature.State(server: server, session: session, cachedItems: [])
    state.btw = btw
    state.activePicker = activePicker
    return TestStore(initialState: state) {
      SessionFeature()
    } withDependencies: {
      $0.haptics = .recording(LockIsolated([]))
    }
  }

  @Test
  func closeWaitsForTheAnswerThenClearsThePillAndSheet() async {
    let id = UUID(uuidString: "00000000-0000-0000-0000-000000000b01")!
    let store = makeStore(.init(id: id, question: "Why?", isLoading: true))

    await store.send(.btwDismissed)
    #expect(store.state.btw != nil)
    #expect(store.state.activePicker == .btw)

    await store.send(.btwAnswerLoaded(id: id, .success("  Because.  "))) {
      $0.btw?.answer = "Because."
      $0.btw?.isLoading = false
    }
    #expect(store.state.btw?.pillPhase == .answered)
    #expect(store.state.btw?.isFinished == true)

    await store.send(.btwDismissed) {
      $0.btw = nil
      $0.activePicker = nil
    }
  }

  @Test
  func failureIsFinishedAndCloseable() async {
    let id = UUID(uuidString: "00000000-0000-0000-0000-000000000b02")!
    let store = makeStore(.init(id: id, question: "Why?", isLoading: true))

    await store.send(.btwAnswerLoaded(id: id, .failure(OpenCodeClientError(message: "The server said no.")))) {
      $0.btw?.error = "The server said no."
      $0.btw?.isLoading = false
    }
    #expect(store.state.btw?.pillPhase == .failed)
    #expect(store.state.btw?.isFinished == true)

    await store.send(.btwDismissed) {
      $0.btw = nil
      $0.activePicker = nil
    }
  }

  @Test
  func emptyAnswerFailsInsteadOfStayingWorking() async {
    let id = UUID(uuidString: "00000000-0000-0000-0000-000000000b03")!
    let store = makeStore(.init(id: id, question: "Why?", isLoading: true))

    await store.send(.btwAnswerLoaded(id: id, .success(" \n\t "))) {
      $0.btw?.error = SessionFeature.State.BtwState.noAnswerMessage
      $0.btw?.isLoading = false
    }
    #expect(store.state.btw?.pillPhase == .failed)
    #expect(store.state.btw?.isFinished == true)

    await store.send(.btwDismissed) {
      $0.btw = nil
      $0.activePicker = nil
    }
  }

  @Test
  func staleAnswerDoesNotOverwriteTheNewPill() async {
    let oldID = UUID(uuidString: "00000000-0000-0000-0000-000000000b04")!
    let newID = UUID(uuidString: "00000000-0000-0000-0000-000000000b05")!
    let store = makeStore(.init(id: newID, question: "New question", isLoading: true))

    await store.send(.btwAnswerLoaded(id: oldID, .success("Old answer")))
    #expect(store.state.btw?.question == "New question")
    #expect(store.state.btw?.answer == nil)
    #expect(store.state.btw?.isLoading == true)
  }

  @Test
  func dismissingTheSheetWithoutCloseKeepsBtw() async {
    let id = UUID(uuidString: "00000000-0000-0000-0000-000000000b06")!
    let btw = SessionFeature.State.BtwState(id: id, question: "Why?", answer: "Because.", isLoading: false)
    let store = makeStore(btw, activePicker: nil)

    await store.send(.projectPickerDismissed)
    #expect(store.state.btw == btw)
  }

  @Test
  func switchSnapshotRestoresFinishedBtwAndFailsInterruptedRequests() throws {
    let finishedID = UUID(uuidString: "00000000-0000-0000-0000-000000000b07")!
    let familyID = UUID(uuidString: "00000000-0000-0000-0000-000000000b08")!
    let finished = SessionFeature.State.BtwState(id: finishedID, question: "Root?", answer: "Because.", isLoading: false)
    let familyFinished = SessionFeature.State.BtwState(id: familyID, question: "Child?", answer: "Child answer.", isLoading: false)

    var source = SessionFeature.State(server: server, session: session, cachedItems: [])
    source.btw = finished
    source.familyBtw["ses_child"] = familyFinished
    let snapshot = try #require(SessionFeature.SwitchSnapshot(source))
    var restored = SessionFeature.State(server: server, session: session, cachedItems: [])
    snapshot.restore(into: &restored)
    #expect(restored.btw == finished)
    #expect(restored.familyBtw["ses_child"] == familyFinished)

    let loadingID = UUID(uuidString: "00000000-0000-0000-0000-000000000b09")!
    let loadingFamilyID = UUID(uuidString: "00000000-0000-0000-0000-000000000b0a")!
    source.btw = SessionFeature.State.BtwState(id: loadingID, question: "Still thinking", isLoading: true)
    source.familyBtw["ses_child"] = SessionFeature.State.BtwState(id: loadingFamilyID, question: "Child waiting", isLoading: true)
    let loadingSnapshot = try #require(SessionFeature.SwitchSnapshot(source))
    var interrupted = SessionFeature.State(server: server, session: session, cachedItems: [])
    loadingSnapshot.restore(into: &interrupted)

    #expect(interrupted.btw?.isFinished == true)
    #expect(interrupted.btw?.pillPhase == .failed)
    #expect(interrupted.btw?.error == SessionFeature.State.BtwState.noAnswerMessage)
    #expect(interrupted.btw?.id != loadingID)
    #expect(interrupted.familyBtw["ses_child"]?.isFinished == true)
    #expect(interrupted.familyBtw["ses_child"]?.id != loadingFamilyID)
  }

  @Test
  func familyPickKeepsEachSessionsBtwPill() async {
    let root = session
    let child = OpenCodeSession(
      id: "ses_btw_child",
      title: "Child",
      projectID: root.projectID,
      directory: root.directory,
      updatedAt: root.updatedAt,
      parentID: root.id
    )
    let rootBtw = SessionFeature.State.BtwState(
      id: UUID(uuidString: "00000000-0000-0000-0000-000000000b0b")!,
      question: "Root?",
      answer: "Because.",
      isLoading: false
    )
    var initial = SessionFeature.State(server: server, session: root, cachedItems: [])
    initial.familySessions = [root, child]
    initial.btw = rootBtw
    let store = TestStore(initialState: initial) {
      SessionFeature()
    } withDependencies: {
      $0.date.now = Date(timeIntervalSince1970: 100)
      $0.haptics = .recording(LockIsolated([]))
      $0.openCodeClient.getSession = { _, id in id == child.id ? child : root }
      $0.openCodeClient.transcript = { _, _, _ in [] }
      $0.openCodeClient.runningShells = { _, _ in [] }
      $0.openCodeClient.familyPendingRequests = { _, _, _ in .init(permissions: [], forms: []) }
      $0.openCodeClient.pendingInputs = { _, _ in [] }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.familyPicked(child.id))
    #expect(store.state.session == child)
    #expect(store.state.btw == nil)
    #expect(store.state.familyBtw[root.id] == rootBtw)

    await store.send(.familyPicked(root.id))
    #expect(store.state.session == root)
    #expect(store.state.btw == rootBtw)
    #expect(store.state.familyBtw[child.id] == nil)
    await store.skipInFlightEffects()
  }
}
