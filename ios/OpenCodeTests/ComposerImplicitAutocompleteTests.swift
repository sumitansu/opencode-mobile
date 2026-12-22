import ComposableArchitecture
import CoreGraphics
import Dependencies
import Foundation
import Testing
@testable import OpenCode

@Suite(.serialized)
@MainActor
struct ComposerImplicitAutocompleteTests {
  let server = OpenCodeServer(url: "http://localhost:9", username: "opencode", password: "pw")
  let session = OpenCodeSession(
    id: "ses_autocomplete",
    title: "Composer Autocomplete",
    projectID: "proj_1",
    directory: "/Users/kit/code/opencode-ios",
    updatedAt: Date(timeIntervalSince1970: 1_000)
  )

  let sampleSkills: [OpenCodeAutocompleteSkill] = [
    OpenCodeAutocompleteSkill(id: "kit-motion", name: "kit-motion", description: "Continuity, spring palette & tunables"),
  ]

  let sampleAgents: [OpenCodeAutocompleteAgent] = [
    OpenCodeAutocompleteAgent(id: "explore", name: "explore", description: "Fast codebase exploration", mode: "subagent", hidden: false),
  ]

  let sampleCommands: [OpenCodeAutocompleteCommand] = [
    OpenCodeAutocompleteCommand(name: "review", description: "Review uncommitted or branch changes"),
  ]

  func chip(_ suffix: Int, _ item: AutocompleteItem) -> ComposerAutocompleteChip {
    ComposerAutocompleteChip(
      id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", suffix))!,
      item: item
    )
  }

  func makeStore(
    exhaustive: Bool = true,
    configureState: (inout SessionFeature.State) -> Void = { _ in },
    configureDependencies: (inout DependencyValues) -> Void = { _ in }
  ) -> TestStoreOf<SessionFeature> {
    let defaultSession = session
    var initialState = SessionFeature.State(
      server: server,
      session: defaultSession,
      cachedItems: [.userText(id: "msg_existing", text: "Earlier")],
      initialTranscriptRequestIsExternal: true
    )
    configureState(&initialState)
    let store = TestStore(initialState: initialState) {
      SessionFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.date = .constant(Date(timeIntervalSince1970: 2_000))
      $0.undeliveredPrompts = UndeliveredPrompts()
      $0.promptOutbox = PromptOutbox()
      $0.openCodeClient.pendingInputs = { _, _ in [] }
      $0.openCodeClient.familyPendingRequests = { _, _, _ in .init(permissions: [], forms: []) }
      $0.openCodeClient.getSession = { _, _ in defaultSession }
      $0.openCodeClient.transcript = { _, _, _ in [] }
      $0.openCodeClient.runningShells = { _, _ in [] }
      $0.openCodeClient.contextUsage = { _, _ in .empty }
      configureDependencies(&$0)
    }
    if !exhaustive {
      store.exhaustivity = .off(showSkippedAssertions: false)
    }
    return store
  }

  @Test
  func chipsResolveInDocumentOrderAndSlashTriggerIgnoresLaterChips() {
    let skillChip = chip(1, .skill(sampleSkills[0]))
    let commandChip = chip(2, .command(sampleCommands[0]))
    let resolved = AutocompleteTrigger.resolvedChipRanges(
      in: "/review check @kit-motion",
      chips: [skillChip, commandChip]
    )
    #expect(resolved.map(\.chip.id) == [commandChip.id, skillChip.id])
    #expect(
      resolved.map(\.range) == [
        NSRange(location: 0, length: 7),
        NSRange(location: 14, length: 11),
      ]
    )
    #expect(
      AutocompleteTrigger.detect(in: "/re @kit-motion", chips: [skillChip], caretUTF16Offset: 3)
        == AutocompleteTrigger(mode: .command, query: "re", key: "slash:0", utf16Start: 0, utf16End: 3)
    )
  }

  @Test
  func spaceCommitsClosestSlashCommandAndSkillWithoutChoosingFromTheList() async {
    let clock = TestClock()
    let store = makeStore(
      configureState: {
        $0.autocomplete.loadedCommandsDirectoryKey = session.directory
        $0.autocomplete.commands = sampleCommands
        $0.autocomplete.loadedCatalogDirectoryKey = session.directory
        $0.autocomplete.skills = sampleSkills
        $0.autocomplete.agents = sampleAgents.filter { !$0.hidden && $0.mode != "primary" }
      },
      configureDependencies: {
        $0.continuousClock = clock
        $0.openCodeClient.findFiles = { _, _, _, _ in [] }
        $0.openCodeClient.mentionSessions = { _, _, _ in [] }
      }
    )
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(\.binding.draft, "/rev")
    #expect(store.state.autocomplete.selectedRowID == "command:review")
    await store.send(\.binding.draft, "/rev ")
    #expect(store.state.draft == "/review ")
    #expect(store.state.autocomplete.activeTrigger == nil)
    if case let .command(command)? = store.state.autocomplete.chips.first?.item.payload {
      #expect(command.name == "review")
    } else {
      Issue.record("Expected the closest slash command to become a chip on space")
    }

    await store.send(\.binding.draft, "@kit")
    await store.send(\.binding.draft, "@kit ")
    #expect(store.state.draft == "@kit-motion ")
    #expect(store.state.autocomplete.activeTrigger == nil)
    if case let .skill(skill)? = store.state.autocomplete.chips.last?.item.payload {
      #expect(skill.id == "kit-motion")
    } else {
      Issue.record("Expected the closest skill to become a chip on space")
    }
  }

  @Test
  func sendingTypedGoalCommandWithoutChoosingFromTheListRunsTheCommand() async {
    let idleGate = AsyncStream<Void>.makeStream()
    let captured = Mutex<(name: String, text: String)?>(nil)
    let goal = OpenCodeAutocompleteCommand(name: "goal", description: "Set the session goal")
    let store = makeStore(
      exhaustive: false,
      configureState: {
        $0.draft = "/goal Ship the fix"
        $0.autocomplete.loadedCommandsDirectoryKey = session.directory
        $0.autocomplete.commands = [goal]
      },
      configureDependencies: {
        $0.openCodeClient.sendCommand = { _, _, name, text, _, _ in
          captured.withLock { $0 = (name: name, text: text) }
        }
        $0.openCodeClient.waitForIdle = { _, _ in
          for await _ in idleGate.stream { break }
        }
      }
    )

    await store.send(.sendTapped)
    await store.receive(\.autocomplete.commandFinished)
    await store.skipInFlightEffects()

    let sent = captured.withLock { $0 }
    #expect(sent?.name == "goal")
    #expect(sent?.text == "Ship the fix")
  }

  @Test
  func sendingTypedGoalBeforeCommandsLoadStillRunsTheCommand() async {
    let idleGate = AsyncStream<Void>.makeStream()
    let captured = Mutex<(name: String, text: String)?>(nil)
    let store = makeStore(
      exhaustive: false,
      configureState: {
        $0.draft = "/goal Ship the fix"
      },
      configureDependencies: {
        $0.openCodeClient.sendCommand = { _, _, name, text, _, _ in
          captured.withLock { $0 = (name: name, text: text) }
        }
        $0.openCodeClient.waitForIdle = { _, _ in
          for await _ in idleGate.stream { break }
        }
      }
    )

    await store.send(.sendTapped)
    await store.receive(\.autocomplete.commandFinished)
    await store.skipInFlightEffects()

    let sent = captured.withLock { $0 }
    #expect(sent?.name == "goal")
    #expect(sent?.text == "Ship the fix")
  }

  @Test
  func sendingTypedLocalCommandBtwWithText() async {
    let captured = Mutex<(sessionID: String, prompt: String)?>(nil)
    let store = makeStore(
      exhaustive: false,
      configureState: {
        $0.draft = "/btw note this is background context"
      },
      configureDependencies: {
        $0.openCodeClient.generate = { _, sessionID, prompt in
          captured.withLock { $0 = (sessionID: sessionID, prompt: prompt) }
          return "A quick **answer**."
        }
      }
    )

    await store.send(.sendTapped)
    await store.receive(\.btwAnswerLoaded)
    await store.skipInFlightEffects()

    let generated = captured.withLock { $0 }
    #expect(generated?.sessionID == session.id)
    #expect(generated?.prompt.hasPrefix(ComposerLocalCommands.btwInstructions) == true)
    #expect(generated?.prompt.hasSuffix("\n\nnote this is background context") == true)
    // send no longer auto-opens activePicker; pill persists after answer lands
    #expect(store.state.btw?.question == "note this is background context")
    #expect(store.state.btw?.answer == "A quick **answer**.")
    #expect(store.state.btw?.isLoading == false)
    // pill persists with checkmark after answer arrives
    #expect(store.state.btw?.isLoading == false)
  }

  @Test
  func spaceActivatingCdOpensDirectoryPicker() async {
    let store = makeStore(
      exhaustive: false,
      configureState: {
        $0.autocomplete.loadedCommandsDirectoryKey = session.directory
        $0.autocomplete.loadedCatalogDirectoryKey = session.directory
      }
    )

    await store.send(\.binding.draft, "/cd")
    await store.send(\.binding.draft, "/cd ")
    #expect(store.state.draft == "")
    #expect(store.state.activePicker == .directory)
    #expect(store.state.folderBrowser?.routes.map(\.path) == [nil])
    #expect(store.state.autocomplete.chips.isEmpty)
  }

  @Test
  func rowTapOnThinkingOpensLevelPicker() async {
    let store = makeStore(
      exhaustive: false,
      configureState: {
        $0.autocomplete.loadedCommandsDirectoryKey = session.directory
        $0.autocomplete.loadedCatalogDirectoryKey = session.directory
      }
    )

    await store.send(\.binding.draft, "/thi")
    #expect(store.state.autocomplete.rows.contains { $0.id == "command:thinking" })
    await store.send(.autocomplete(.rowChosen("command:thinking")))
    #expect(store.state.draft == "")
    #expect(store.state.activePicker == .effort)
    #expect(store.state.autocomplete.chips.isEmpty)
  }

  @Test
  func spaceActivatingEffortOpensLevelPicker() async {
    let store = makeStore(
      exhaustive: false,
      configureState: {
        $0.autocomplete.loadedCommandsDirectoryKey = session.directory
        $0.autocomplete.loadedCatalogDirectoryKey = session.directory
      }
    )

    await store.send(\.binding.draft, "/effort")
    await store.send(\.binding.draft, "/effort ")
    #expect(store.state.draft == "")
    #expect(store.state.activePicker == .effort)
    #expect(store.state.autocomplete.chips.isEmpty)
  }

  @Test
  func choosingAFolderForTheCdPickerMovesTheSession() async {
    let captured = Mutex<(sessionID: String, directory: String)?>(nil)
    let store = makeStore(
      exhaustive: false,
      configureState: {
        $0.activePicker = .directory
        $0.folderBrowser = FolderBrowserFeature.State(server: server, routes: [.init(path: nil)])
      },
      configureDependencies: {
        $0.openCodeClient.moveSession = { _, sessionID, directory in
          captured.withLock { $0 = (sessionID: sessionID, directory: directory) }
        }
        $0.openCodeClient.modelCatalog = { _, _ in
          OpenCodeModelCatalog(models: [], defaultModel: nil)
        }
      }
    )

    await store.send(.folderBrowser(.presented(.delegate(.selected("/srv/new")))))
    await store.receive(\.directoryMoveFinished)
    await store.skipInFlightEffects()

    let moved = captured.withLock { $0 }
    #expect(moved?.sessionID == session.id)
    #expect(moved?.directory == "/srv/new")
    #expect(store.state.session?.directory == "/srv/new")
    #expect(store.state.activePicker == nil)
    #expect(store.state.isMovingDirectory == false)
  }

  @Test
  func sendingTypedLocalCommandCdWithPath() async {
    let idleGate = AsyncStream<Void>.makeStream()
    let captured = Mutex<(name: String, text: String)?>(nil)
    let store = makeStore(
      exhaustive: false,
      configureState: {
        $0.draft = "/cd /some/path"
      },
      configureDependencies: {
        $0.openCodeClient.sendCommand = { _, _, name, text, _, _ in
          captured.withLock { $0 = (name: name, text: text) }
        }
        $0.openCodeClient.waitForIdle = { _, _ in
          for await _ in idleGate.stream { break }
        }
      }
    )

    await store.send(.sendTapped)
    await store.receive(\.autocomplete.commandFinished)
    await store.skipInFlightEffects()

    let sent = captured.withLock { $0 }
    #expect(sent?.name == "cd")
    #expect(sent?.text == "/some/path")
  }

  @Test
  func sendingTypedLocalCommandThinkingWithText() async {
    let idleGate = AsyncStream<Void>.makeStream()
    let captured = Mutex<(name: String, text: String)?>(nil)
    let store = makeStore(
      exhaustive: false,
      configureState: {
        $0.draft = "/thinking share my thought"
      },
      configureDependencies: {
        $0.openCodeClient.sendCommand = { _, _, name, text, _, _ in
          captured.withLock { $0 = (name: name, text: text) }
        }
        $0.openCodeClient.waitForIdle = { _, _ in
          for await _ in idleGate.stream { break }
        }
      }
    )

    await store.send(.sendTapped)
    await store.receive(\.autocomplete.commandFinished)
    await store.skipInFlightEffects()

    let sent = captured.withLock { $0 }
    #expect(sent?.name == "thinking")
    #expect(sent?.text == "share my thought")
  }

  @Test
  func sendingTypedLocalCommandCompactUsesCompactSession() async {
    let compacted = Mutex<String?>(nil)
    let store = makeStore(
      exhaustive: false,
      configureState: {
        $0.draft = "/compact"
      },
      configureDependencies: {
        $0.openCodeClient.compactSession = { _, sessionID in
          compacted.withLock { $0 = sessionID }
        }
        $0.openCodeClient.pendingInputs = { _, _ in [] }
      }
    )

    await store.send(.sendTapped)
    await store.receive(\.sessionSheet.compactFinished)
    await store.receive(\.sessionSheet.delegate.compacted)
    await store.skipInFlightEffects()

    #expect(compacted.withLock { $0 } == session.id)
    #expect(store.state.draft.isEmpty)
  }

  @Test
  func sendingTypedSkillMentionWithoutChoosingFromTheListSendsMentions() async {
    let idleGate = AsyncStream<Void>.makeStream()
    let capturedText = Mutex<String?>(nil)
    let capturedMentions = Mutex<OpenCodeAutocompleteMentions?>(nil)
    let store = makeStore(
      exhaustive: false,
      configureState: {
        $0.draft = "Use @kit-motion now"
        $0.autocomplete.loadedCatalogDirectoryKey = session.directory
        $0.autocomplete.skills = sampleSkills
      },
      configureDependencies: {
        $0.openCodeClient.waitForIdle = { _, _ in
          for await _ in idleGate.stream { break }
        }
        $0.openCodeClient.sendPrompt = { _, _, text, _, _, _, _ in
          capturedText.withLock { $0 = text }
          capturedMentions.withLock { $0 = PromptAutocompleteMentions.current }
        }
      }
    )

    await store.send(.sendTapped)
    await store.receive(\.promptAdmitted)
    await store.skipInFlightEffects()

    #expect(capturedText.withLock { $0 } == "Use @kit-motion now")
    #expect(
      capturedMentions.withLock { $0 }?.skills == [
        OpenCodeSkillMention(id: "kit-motion", mention: OpenCodeMention(text: "@kit-motion", start: 4, end: 15)),
      ]
    )
  }
}
