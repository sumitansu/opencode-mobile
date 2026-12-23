import ComposableArchitecture
import Foundation

nonisolated struct ComposerCommandFailure: Error, Equatable, Sendable {
  var error: OpenCodeClientError
  var draft: SessionFeature.State.DraftState
}

/// Durable composer autocomplete state owned by `SessionFeature.State`.
nonisolated struct ComposerAutocompleteState: Equatable, Sendable {
  var skills: [OpenCodeAutocompleteSkill] = []
  var agents: [OpenCodeAutocompleteAgent] = []
  var commands: [OpenCodeAutocompleteCommand] = []
  var files: [OpenCodeAutocompleteFile] = []

  var loadedCatalogDirectoryKey: String?
  var loadedCommandsDirectoryKey: String?
  var loadingCatalogDirectoryKey: String?
  var loadingCommandsDirectoryKey: String?
  var isSearchingFiles = false
  var fileSearchGeneration = 0
  var lastFileSearchQuery: String?
  /// Root sessions learned while mentioning, newest first, without this one.
  var sessions: [OpenCodeAutocompleteSession] = []
  /// The server search last asked for (the query's first word); nil once closed.
  var sessionSearch: String?
  /// The server search last answered, so rows know when a search is pending.
  var answeredSessionSearch: String?

  var activeTrigger: AutocompleteTrigger?
  var dismissedKey: String?
  var caretUTF16Offset: Int?
  var caretDraftUTF16Length: Int?
  var rows: [AutocompleteItem] = []
  var selectedRowID: String?
  var userMovedSelection = false

  var chips: [ComposerAutocompleteChip] = []
  /// Bumped when a row is chosen so the motion controller launches its chip flight.
  var chooseGeneration = 0
  var lastChosenChip: ComposerAutocompleteChip?

  var isOpen: Bool {
    activeTrigger != nil && !rows.isEmpty
  }

  mutating func recomputeRows() {
    guard let trigger = activeTrigger else {
      rows = []
      selectedRowID = nil
      userMovedSelection = false
      return
    }
    let nextRows = AutocompleteFuzzy.displayRows(
      mode: trigger.mode,
      query: trigger.query,
      skills: skills,
      agents: agents,
      files: files,
      commands: commands,
      sessions: matchingSessions(for: trigger)
    )
    rows = nextRows
    if userMovedSelection,
       let current = selectedRowID,
       nextRows.contains(where: { $0.id == current && $0.isSelectable }) {
      return
    }
    userMovedSelection = false
    selectedRowID = nextRows.first(where: \.isSelectable)?.id
  }

  /// Desktop's mention rows: 5 recent sessions, or 8 whose titles match.
  func matchingSessions(for trigger: AutocompleteTrigger) -> [OpenCodeAutocompleteSession] {
    guard trigger.mode == .mention else { return [] }
    let query = trigger.query
    guard !query.isEmpty else { return Array(sessions.prefix(5)) }
    return Array(sessions.lazy.filter { OpenCodeAutocompleteSession.matches(title: $0.title, query: query) }.prefix(8))
  }

  /// A mention whose query holds a space is prose once nothing matches and
  /// no session search is still on its way (desktop closes it then too).
  var isProseWithoutMatches: Bool {
    guard let trigger = activeTrigger, trigger.mode == .mention,
          trigger.query.contains(where: \.isWhitespace), rows.isEmpty
    else { return false }
    return answeredSessionSearch == OpenCodeAutocompleteSession.serverSearch(for: trigger.query)
  }

  /// Folds a search's sessions into what's known, newest first.
  mutating func learnSessions(_ found: [OpenCodeAutocompleteSession]) {
    var byID = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    for session in found {
      if let known = byID[session.id], known.updatedAt > session.updatedAt { continue }
      byID[session.id] = session
    }
    sessions = byID.values.sorted {
      $0.updatedAt != $1.updatedAt ? $0.updatedAt > $1.updatedAt : $0.id > $1.id
    }
  }

  /// The chips still in `draft`, or nil when none has gone. Written back only
  /// when something went: an in-place mutation of `autocomplete` notifies its
  /// observers even if it changes nothing, and this runs on every keystroke.
  func chipsLeft(in draft: String) -> [ComposerAutocompleteChip]? {
    guard !chips.isEmpty else { return nil }
    let validIDs = Set(AutocompleteTrigger.resolvedChipRanges(in: draft, chips: chips).map(\.chip.id))
    guard validIDs.count != chips.count else { return nil }
    return chips.filter { validIDs.contains($0.id) }
  }

  /// Something `closePopover` would clear. Typing with no popover open closes
  /// it on every keystroke, and an in-place mutation of `autocomplete` notifies
  /// its observers even if it changes nothing.
  var hasPopoverToClose: Bool {
    activeTrigger != nil || !rows.isEmpty || selectedRowID != nil || userMovedSelection
      || isSearchingFiles || lastFileSearchQuery != nil || sessionSearch != nil
  }

  mutating func closePopover(dismissed: Bool = false) {
    if dismissed, let key = activeTrigger?.key {
      dismissedKey = key
    }
    activeTrigger = nil
    rows = []
    selectedRowID = nil
    userMovedSelection = false
    isSearchingFiles = false
    lastFileSearchQuery = nil
    // Closing calls the search off, so reopening asks again.
    sessionSearch = nil
    answeredSessionSearch = nil
  }

  mutating func setCaret(offset: Int?, draftLength: Int) {
    if let offset, offset < draftLength {
      caretUTF16Offset = max(0, offset)
      caretDraftUTF16Length = draftLength
    } else {
      caretUTF16Offset = nil
      caretDraftUTF16Length = nil
    }
  }

  mutating func finishCatalogLoading(for directoryKey: String) {
    if loadingCatalogDirectoryKey == directoryKey {
      loadingCatalogDirectoryKey = nil
    }
  }

  mutating func finishCommandsLoading(for directoryKey: String) {
    if loadingCommandsDirectoryKey == directoryKey {
      loadingCommandsDirectoryKey = nil
    }
  }

  mutating func clearForSend() {
    closePopover(dismissed: false)
    dismissedKey = nil
    caretUTF16Offset = nil
    caretDraftUTF16Length = nil
    chips = []
    lastChosenChip = nil
  }
}

@CasePathable
nonisolated enum ComposerAutocompleteAction: Equatable, Sendable {
  case catalogLoaded(
    directoryKey: String,
    skills: [OpenCodeAutocompleteSkill],
    agents: [OpenCodeAutocompleteAgent]
  )
  case catalogFailed(directoryKey: String)
  case commandsLoaded(
    directoryKey: String,
    commands: [OpenCodeAutocompleteCommand]
  )
  case commandsFailed(directoryKey: String)
  case filesLoaded(
    generation: Int,
    directory: String,
    query: String,
    files: [OpenCodeAutocompleteFile]
  )
  case filesFailed(generation: Int)
  case sessionsLoaded(search: String, sessions: [OpenCodeSession])
  case sessionsFailed(search: String)
  case caretChanged(Int?)
  /// A keystroke in the field: the new draft, and the caret when the edit
  /// left it somewhere the draft's change doesn't account for. One action,
  /// where a binding and `caretChanged` were two passes (handled with
  /// `.binding(\.draft)` in `SessionFeature+Bindings`).
  case textEdited(String, caret: CaretUpdate)
  case moveHighlight(Int)
  case confirmSelection
  case rowChosen(String)
  case dismissed
  case chipDeleted(UUID)
  case commandFinished(Result<String, ComposerCommandFailure>)
}

nonisolated extension ComposerAutocompleteAction {
  /// Where an edit left the caret, as `caretChanged` would have reported it.
  enum CaretUpdate: Equatable, Sendable {
    /// Where the draft's change moves it, or a composition is still open.
    case unchanged
    case moved(Int?)
  }
}

/// Closest matches for tokens the person typed without choosing a row.
/// Commands and `@` skills/subagents activate automatically on the first space
/// (or on send); files and sessions keep their multi-word search.
nonisolated enum ComposerAutocompleteImplicit {
  static func row(
    for trigger: AutocompleteTrigger,
    in autocomplete: ComposerAutocompleteState
  ) -> AutocompleteItem? {
    let selectable = autocomplete.rows.filter(\.isSelectable)
    let eligible: (AutocompleteItem) -> Bool
    switch trigger.mode {
    case .command:
      eligible = { $0.kind == .command }
    case .mention:
      eligible = { $0.kind == .skill || $0.kind == .agent }
    }
    if let id = autocomplete.selectedRowID,
       let selected = selectable.first(where: { $0.id == id }) {
      return eligible(selected) ? selected : nil
    }
    return selectable.first(where: eligible)
  }

  static func command(query: String, commands: [OpenCodeAutocompleteCommand]) -> AutocompleteItem? {
    guard !query.isEmpty, !query.contains(where: \.isWhitespace), !query.contains("/") else { return nil }
    guard !commands.isEmpty else {
      // The catalog may still be loading; a typed `/goal` is still a command.
      return .command(OpenCodeAutocompleteCommand(name: query, description: nil))
    }
    let pool = commands.map(AutocompleteItem.command)
    return AutocompleteFuzzy.results(pool, query: query).first(where: { $0.kind == .command && $0.isSelectable })
  }

  static func mention(
    query: String,
    skills: [OpenCodeAutocompleteSkill],
    agents: [OpenCodeAutocompleteAgent]
  ) -> AutocompleteItem? {
    guard !query.isEmpty, !query.contains(where: \.isWhitespace), !query.contains("@") else { return nil }
    let pool = skills.map(AutocompleteItem.skill)
      + agents.filter { !$0.hidden && $0.mode != "primary" }.map(AutocompleteItem.agent)
    return AutocompleteFuzzy.results(pool, query: query)
      .first(where: { ($0.kind == .skill || $0.kind == .agent) && $0.isSelectable })
  }
}

/// Pure reducer helpers for Composer Autocomplete, called from `SessionFeature`.
enum ComposerAutocompleteReducer {
  static let fileSearchDebounce: Duration = .milliseconds(120)
  static let fileSearchLimit = 20
  /// Desktop waits this long before a typed session search; an empty one goes at once.
  static let sessionSearchDebounce: Duration = .milliseconds(100)
  static let sessionSearchLimit = 50

  static func directoryKey(for directory: String?) -> String {
    directory ?? ""
  }

  @inline(never)
  static func draftChanged<
    CancelCatalog: Hashable & Sendable,
    CancelCommands: Hashable & Sendable,
    CancelFiles: Hashable & Sendable,
    CancelSessions: Hashable & Sendable,
    CancelAutoRun: Hashable & Sendable
  >(
    in state: inout SessionFeature.State,
    client: OpenCodeClient,
    clock: any Clock<Duration>,
    cancelCatalogID: CancelCatalog,
    cancelCommandsID: CancelCommands,
    cancelFilesID: CancelFiles,
    cancelSessionsID: CancelSessions,
    cancelAutoRunID: CancelAutoRun,
    uuid: () -> UUID,
    haptics: HapticsClient,
    isCaretUpdate: Bool = false
  ) -> Effect<SessionFeature.Action> {
    guard !state.isAnsweringRequest else {
      if state.autocomplete.activeTrigger != nil || !state.autocomplete.rows.isEmpty {
        state.autocomplete.closePopover()
      }
      return .cancel(id: cancelAutoRunID)
    }

    let draft = state.draft
    let newLength = (draft as NSString).length
    if !isCaretUpdate, let caret = state.autocomplete.caretUTF16Offset {
      let oldLength = state.autocomplete.caretDraftUTF16Length ?? newLength
      state.autocomplete.setCaret(offset: min(max(0, caret + newLength - oldLength), newLength), draftLength: newLength)
    }
    if let chips = state.autocomplete.chipsLeft(in: draft) { state.autocomplete.chips = chips }

    // A space ends the /command or @skill/@agent token: commit the closest
    // match into a chip instead of closing the popover and losing the trigger.
    // With no skill or subagent match, multi-word session-title searches stay
    // open for the next space.
    if let trigger = state.autocomplete.activeTrigger,
       !trigger.query.isEmpty,
       !trigger.query.contains(where: \.isWhitespace),
       let row = ComposerAutocompleteImplicit.row(for: trigger, in: state.autocomplete),
       spaceEndsTrigger(trigger, in: draft) {
      return chooseRow(
        id: row.id,
        in: &state,
        consumingSpace: true,
        clock: clock,
        uuid: uuid,
        haptics: haptics,
        cancelFilesID: cancelFilesID,
        cancelSessionsID: cancelSessionsID,
        cancelAutoRunID: cancelAutoRunID
      )
    }

    let openMention = state.autocomplete.activeTrigger.flatMap { $0.mode == .mention ? $0.key : nil }
    let detected = AutocompleteTrigger.detect(
      in: draft,
      chips: state.autocomplete.chips,
      caretUTF16Offset: state.autocomplete.caretUTF16Offset,
      openMentionKey: openMention
    )
    if let dismissedKey = state.autocomplete.dismissedKey,
       detected?.key != dismissedKey {
      state.autocomplete.dismissedKey = nil
    }

    guard let trigger = detected, trigger.key != state.autocomplete.dismissedKey else {
      return close(in: &state, cancelFilesID: cancelFilesID, cancelSessionsID: cancelSessionsID, cancelAutoRunID: cancelAutoRunID)
    }

    let previousTrigger = state.autocomplete.activeTrigger
    state.autocomplete.activeTrigger = trigger
    if previousTrigger?.mode != trigger.mode || previousTrigger?.key != trigger.key {
      state.autocomplete.userMovedSelection = false
    }
    state.autocomplete.recomputeRows()

    let server = state.server
    let directory = state.effectiveDirectory
    let dirKey = directoryKey(for: directory)
    var effects: [Effect<SessionFeature.Action>] = [.cancel(id: cancelAutoRunID)]

    switch trigger.mode {
    case .mention:
      if state.autocomplete.isProseWithoutMatches {
        return close(in: &state, cancelFilesID: cancelFilesID, cancelSessionsID: cancelSessionsID, cancelAutoRunID: cancelAutoRunID)
      }
      let search = OpenCodeAutocompleteSession.serverSearch(for: trigger.query)
      if state.autocomplete.sessionSearch != search {
        state.autocomplete.sessionSearch = search
        state.autocomplete.answeredSessionSearch = nil
        let limit = Self.sessionSearchLimit
        effects.append(
          .run { send in
            if !search.isEmpty {
              do { try await clock.sleep(for: Self.sessionSearchDebounce) } catch { return }
            }
            do throws(OpenCodeClientError) {
              let found = try await client.mentionSessions(server, search, limit)
              guard !Task.isCancelled else { return }
              await send(.autocomplete(.sessionsLoaded(search: search, sessions: found)))
            } catch {
              guard !Task.isCancelled else { return }
              await send(.autocomplete(.sessionsFailed(search: search)))
            }
          }
          .cancellable(id: cancelSessionsID, cancelInFlight: true)
        )
      }

      if state.autocomplete.loadedCatalogDirectoryKey != dirKey,
         state.autocomplete.loadingCatalogDirectoryKey != dirKey
      {
        state.autocomplete.loadingCatalogDirectoryKey = dirKey
        effects.append(
          .run { send in
            async let fetchedSkills = try? await client.skills(server, directory)
            async let fetchedAgents = try? await client.agents(server, directory)
            let (skills, agents) = await (fetchedSkills, fetchedAgents)
            guard !Task.isCancelled else {
              await send(.autocomplete(.catalogFailed(directoryKey: dirKey)))
              return
            }
            // Only mark loaded when BOTH skills and agents are fetched successfully.
            // On partial success keep loading state cleared so the next @ trigger retries.
            if skills != nil && agents != nil {
              await send(.autocomplete(.catalogLoaded(directoryKey: dirKey, skills: skills ?? [], agents: agents ?? [])))
            } else {
              await send(.autocomplete(.catalogFailed(directoryKey: dirKey)))
            }
          }
          .cancellable(id: cancelCatalogID, cancelInFlight: true)
        )
      }

      if let directory, !directory.isEmpty {
        let query = trigger.query
        if query.contains(where: \.isWhitespace) {
          // Only session titles hold spaces, so a spaced query skips files.
          if state.autocomplete.isSearchingFiles {
            state.autocomplete.isSearchingFiles = false
            state.autocomplete.lastFileSearchQuery = nil
            effects.append(.cancel(id: cancelFilesID))
          }
        } else if state.autocomplete.lastFileSearchQuery != query || !state.autocomplete.isSearchingFiles && previousTrigger == nil {
          state.autocomplete.fileSearchGeneration += 1
          let generation = state.autocomplete.fileSearchGeneration
          state.autocomplete.isSearchingFiles = true
          state.autocomplete.lastFileSearchQuery = query
          let limit = Self.fileSearchLimit
          effects.append(
            .run { send in
              do {
                try await clock.sleep(for: Self.fileSearchDebounce)
              } catch {
                return
              }
              guard !Task.isCancelled else { return }
              do throws(OpenCodeClientError) {
                let files = try await client.findFiles(server, directory, query, limit)
                guard !Task.isCancelled else { return }
                await send(.autocomplete(.filesLoaded(generation: generation, directory: directory, query: query, files: files)))
              } catch {
                guard !Task.isCancelled else { return }
                await send(.autocomplete(.filesFailed(generation: generation)))
              }
            }
            .cancellable(id: cancelFilesID, cancelInFlight: true)
          )
        }
      }

    case .command:
      if state.autocomplete.isSearchingFiles {
        state.autocomplete.isSearchingFiles = false
        state.autocomplete.lastFileSearchQuery = nil
        effects.append(.cancel(id: cancelFilesID))
      }
      if state.autocomplete.sessionSearch != nil {
        state.autocomplete.sessionSearch = nil
        state.autocomplete.answeredSessionSearch = nil
        effects.append(.cancel(id: cancelSessionsID))
      }
      if state.autocomplete.loadedCommandsDirectoryKey != dirKey,
         state.autocomplete.loadingCommandsDirectoryKey != dirKey {
        state.autocomplete.loadingCommandsDirectoryKey = dirKey
        effects.append(
          .run { send in
            do throws(OpenCodeClientError) {
              let commands = try await client.commands(server, directory)
              guard !Task.isCancelled else {
                await send(.autocomplete(.commandsFailed(directoryKey: dirKey)))
                return
              }
              await send(.autocomplete(.commandsLoaded(directoryKey: dirKey, commands: commands)))
            } catch {
              await send(.autocomplete(.commandsFailed(directoryKey: dirKey)))
            }
          }
          .cancellable(id: cancelCommandsID, cancelInFlight: true)
        )
      }
    }

    return effects.isEmpty ? .none : .merge(effects)
  }

  /// The draft still holds the trigger token exactly, now followed by a
  /// space: the edit just ended the token.
  private static func spaceEndsTrigger(_ trigger: AutocompleteTrigger, in draft: String) -> Bool {
    let ns = draft as NSString
    let range = trigger.nsRange
    let end = NSMaxRange(range)
    guard end < ns.length, ns.character(at: end) == 0x20 else { return false }
    let marker = trigger.mode == .command ? "/" : "@"
    return ns.substring(with: range) == marker + trigger.query
  }

  /// Turns typed `/command` and `@skill`/`@subagent` tokens into chips when
  /// sending without choosing a row. The closest loaded match wins; an
  /// unmatched command stays a command when the catalog has not loaded yet.
  static func implicitChipsForSend(in state: inout SessionFeature.State, uuid: () -> UUID) {
    let draft = state.draft
    guard !draft.isEmpty else { return }
    let ns = draft as NSString
    let existing = AutocompleteTrigger.resolvedChipRanges(in: draft, chips: state.autocomplete.chips)
    var existingByStart: [Int: (chip: ComposerAutocompleteChip, range: NSRange)] = [:]
    for entry in existing { existingByStart[entry.range.location] = entry }
    let localCatalog = ComposerLocalCommands.merged(state.autocomplete.commands)
    let serverCatalogEmpty = state.autocomplete.commands.isEmpty
    let skills = state.autocomplete.skills
    let agents = state.autocomplete.agents
    let scanMentions = ns.length <= 8_192
    var outChips: [ComposerAutocompleteChip] = []
    var output = ""
    var copied = 0
    var index = 0
    var changed = false
    func appendToken(_ row: AutocompleteItem, from start: Int, to end: Int) {
      output += ns.substring(with: NSRange(location: copied, length: start - copied))
      output += row.draftToken
      outChips.append(ComposerAutocompleteChip(id: uuid(), item: row))
      copied = end
      index = end
      changed = true
    }
    while index < ns.length {
      if !scanMentions, index > 0 { break }
      if let entry = existingByStart[index] {
        outChips.append(entry.chip)
        index = NSMaxRange(entry.range)
        continue
      }
      let ch = ns.character(at: index)
      if ch == 0x2F, index == 0, existingByStart[0] == nil {
        var end = 1
        var valid = true
        while end < ns.length {
          let next = ns.character(at: end)
          if AutocompleteTrigger.isWhitespaceUTF16(next) { break }
          if next == 0x2F { valid = false; break }
          end += 1
        }
        let query = valid && end > 1 ? ns.substring(with: NSRange(location: 1, length: end - 1)) : ""
        if valid,
           let row = implicitRow(
             in: state.autocomplete,
             range: NSRange(location: 0, length: end),
             fallback: {
               ComposerAutocompleteImplicit.command(query: query, commands: localCatalog)
                 ?? (serverCatalogEmpty
                   ? .command(OpenCodeAutocompleteCommand(name: query, description: nil))
                   : nil)
             }
           ) {
          appendToken(row, from: 0, to: end)
          continue
        }
      }
      if scanMentions, ch == 0x40,
         index == 0 || AutocompleteTrigger.isWhitespaceUTF16(ns.character(at: index - 1)) {
        var end = index + 1
        var valid = true
        while end < ns.length {
          let next = ns.character(at: end)
          if AutocompleteTrigger.isWhitespaceUTF16(next) { break }
          if next == 0x40 { valid = false; break }
          end += 1
        }
        let query = valid && end > index + 1
          ? ns.substring(with: NSRange(location: index + 1, length: end - index - 1))
          : ""
        if !query.isEmpty,
           let row = implicitRow(
             in: state.autocomplete,
             range: NSRange(location: index, length: end - index),
             fallback: { ComposerAutocompleteImplicit.mention(query: query, skills: skills, agents: agents) }
           ) {
          appendToken(row, from: index, to: end)
          continue
        }
      }
      index += 1
    }
    guard changed else { return }
    if copied < ns.length { output += ns.substring(from: copied) }
    state.draft = output
    if !scanMentions, !state.autocomplete.chips.isEmpty {
      let added = outChips
      outChips.append(contentsOf: state.autocomplete.chips.filter { chip in !added.contains(where: { $0.id == chip.id }) })
    }
    state.autocomplete.chips = outChips
  }

  /// The popover row the person was looking at when it is the token at `range`;
  /// a multi-word session mention or a file/session row stays prose.
  private static func implicitRow(
    in autocomplete: ComposerAutocompleteState,
    range: NSRange,
    fallback: () -> AutocompleteItem?
  ) -> AutocompleteItem? {
    guard let trigger = autocomplete.activeTrigger,
          NSIntersectionRange(trigger.nsRange, range).length > 0
    else { return fallback() }
    guard trigger.nsRange == range else { return nil }
    if let row = ComposerAutocompleteImplicit.row(for: trigger, in: autocomplete) {
      return row
    }
    return fallback()
  }

  /// Closes the popover and calls off the lookups it started.
  private static func close<
    CancelFiles: Hashable & Sendable,
    CancelSessions: Hashable & Sendable,
    CancelAutoRun: Hashable & Sendable
  >(
    in state: inout SessionFeature.State,
    dismissed: Bool = false,
    cancelFilesID: CancelFiles,
    cancelSessionsID: CancelSessions,
    cancelAutoRunID: CancelAutoRun
  ) -> Effect<SessionFeature.Action> {
    let wasSearchingFiles = state.autocomplete.isSearchingFiles
    let wasSearchingSessions = state.autocomplete.sessionSearch != nil
    if state.autocomplete.hasPopoverToClose, !dismissed || state.autocomplete.activeTrigger != nil {
      state.autocomplete.closePopover(dismissed: dismissed)
    }
    return .merge(
      wasSearchingFiles ? .cancel(id: cancelFilesID) : .none,
      wasSearchingSessions ? .cancel(id: cancelSessionsID) : .none,
      .cancel(id: cancelAutoRunID)
    )
  }

  static func reduce<
    CancelCatalog: Hashable & Sendable,
    CancelCommands: Hashable & Sendable,
    CancelFiles: Hashable & Sendable,
    CancelSessions: Hashable & Sendable,
    CancelAutoRun: Hashable & Sendable,
    CancelCommandWait: Hashable & Sendable
  >(
    _ action: ComposerAutocompleteAction,
    in state: inout SessionFeature.State,
    client: OpenCodeClient,
    clock: any Clock<Duration>,
    uuid: () -> UUID,
    haptics: HapticsClient,
    cancelCatalogID: CancelCatalog,
    cancelCommandsID: CancelCommands,
    cancelFilesID: CancelFiles,
    cancelSessionsID: CancelSessions,
    cancelAutoRunID: CancelAutoRun,
    cancelCommandWaitID: CancelCommandWait
  ) -> Effect<SessionFeature.Action> {
    switch action {
    case let .catalogLoaded(dirKey, skills, agents):
      state.autocomplete.finishCatalogLoading(for: dirKey)
      guard directoryKey(for: state.effectiveDirectory) == dirKey else { return .none }
      state.autocomplete.loadedCatalogDirectoryKey = dirKey
      state.autocomplete.skills = skills
      state.autocomplete.agents = agents.filter { !$0.hidden && $0.mode != "primary" }
      state.autocomplete.recomputeRows()
      return .none

    case let .catalogFailed(dirKey):
      state.autocomplete.finishCatalogLoading(for: dirKey)
      return .none

    case let .commandsLoaded(dirKey, commands):
      state.autocomplete.finishCommandsLoading(for: dirKey)
      guard directoryKey(for: state.effectiveDirectory) == dirKey else { return .none }
      state.autocomplete.loadedCommandsDirectoryKey = dirKey
      state.autocomplete.commands = commands
      state.autocomplete.recomputeRows()
      return .none

    case let .commandsFailed(dirKey):
      state.autocomplete.finishCommandsLoading(for: dirKey)
      return .none

    case let .filesLoaded(generation, directory, query, files):
      guard generation == state.autocomplete.fileSearchGeneration,
            state.effectiveDirectory == directory,
            state.autocomplete.activeTrigger?.mode == .mention,
            state.autocomplete.activeTrigger?.query == query
      else { return .none }
      state.autocomplete.isSearchingFiles = false
      state.autocomplete.files = files
      state.autocomplete.recomputeRows()
      return .none

    case let .filesFailed(generation):
      guard generation == state.autocomplete.fileSearchGeneration else { return .none }
      state.autocomplete.isSearchingFiles = false
      return .none

    case let .sessionsLoaded(search, sessions):
      guard search == state.autocomplete.sessionSearch else { return .none }
      let currentID = state.session?.id
      let found = sessions
        .map { OpenCodeAutocompleteSession($0, projects: state.projects) }
        .filter { OpenCodeAutocompleteSession.isMentionable($0.id) && $0.id != currentID }
      state.autocomplete.learnSessions(found)
      state.autocomplete.answeredSessionSearch = search
      state.autocomplete.recomputeRows()
      if state.autocomplete.isProseWithoutMatches {
        return close(in: &state, cancelFilesID: cancelFilesID, cancelSessionsID: cancelSessionsID, cancelAutoRunID: cancelAutoRunID)
      }
      return .none

    case let .sessionsFailed(search):
      guard search == state.autocomplete.sessionSearch else { return .none }
      state.autocomplete.answeredSessionSearch = search
      if state.autocomplete.isProseWithoutMatches {
        return close(in: &state, cancelFilesID: cancelFilesID, cancelSessionsID: cancelSessionsID, cancelAutoRunID: cancelAutoRunID)
      }
      return .none

    case .textEdited:
      // `SessionFeature` takes the draft first (`draftEdited`), then the caret.
      return .none

    case let .caretChanged(offset):
      state.autocomplete.setCaret(offset: offset, draftLength: (state.draft as NSString).length)
      return draftChanged(
        in: &state,
        client: client,
        clock: clock,
        cancelCatalogID: cancelCatalogID,
        cancelCommandsID: cancelCommandsID,
        cancelFilesID: cancelFilesID,
        cancelSessionsID: cancelSessionsID,
        cancelAutoRunID: cancelAutoRunID,
        uuid: uuid,
        haptics: haptics,
        isCaretUpdate: true
      )

    case let .moveHighlight(delta):
      guard state.autocomplete.isOpen else { return .none }
      let selectable = state.autocomplete.rows.filter(\.isSelectable)
      guard !selectable.isEmpty else { return .none }
      let currentIndex = selectable.firstIndex(where: { $0.id == state.autocomplete.selectedRowID }) ?? 0
      // In bottom order (index 0 at the bottom nearest the composer), pressing ↑ (-1)
      // moves upward in visual space (to index + 1), and ↓ (+1) moves downward (to index - 1).
      let step = -delta
      let nextIndex = min(max(0, currentIndex + step), selectable.count - 1)
      let nextID = selectable[nextIndex].id
      state.autocomplete.userMovedSelection = true
      if state.autocomplete.selectedRowID != nextID {
        state.autocomplete.selectedRowID = nextID
        haptics.play(.selection)
      }
      return .none

    case .confirmSelection, .rowChosen:
      let targetID: String? = if case let .rowChosen(id) = action { id } else { state.autocomplete.selectedRowID }
      guard let targetID else { return .none }
      return chooseRow(
        id: targetID,
        in: &state,
        clock: clock,
        uuid: uuid,
        haptics: haptics,
        cancelFilesID: cancelFilesID,
        cancelSessionsID: cancelSessionsID,
        cancelAutoRunID: cancelAutoRunID
      )

    case .dismissed:
      return close(
        in: &state,
        dismissed: true,
        cancelFilesID: cancelFilesID,
        cancelSessionsID: cancelSessionsID,
        cancelAutoRunID: cancelAutoRunID
      )

    case let .chipDeleted(chipID):
      guard let index = state.autocomplete.chips.firstIndex(where: { $0.id == chipID }) else { return .none }
      let resolved = AutocompleteTrigger.resolvedChipRanges(in: state.draft, chips: state.autocomplete.chips)
      state.autocomplete.chips.remove(at: index)
      if let match = resolved.first(where: { $0.chip.id == chipID }) {
        let ns = state.draft as NSString
        var removeRange = match.range
        if NSMaxRange(removeRange) < ns.length,
           ns.character(at: NSMaxRange(removeRange)) == 0x20 {
          removeRange.length += 1
        }
        state.draft = ns.replacingCharacters(in: removeRange, with: "")
        state.autocomplete.setCaret(offset: removeRange.location, draftLength: (state.draft as NSString).length)
      }
      return draftChanged(
        in: &state,
        client: client,
        clock: clock,
        cancelCatalogID: cancelCatalogID,
        cancelCommandsID: cancelCommandsID,
        cancelFilesID: cancelFilesID,
        cancelSessionsID: cancelSessionsID,
        cancelAutoRunID: cancelAutoRunID,
        uuid: uuid,
        haptics: haptics,
        isCaretUpdate: true
      )

    case let .commandFinished(result):
      return finishCommand(result, in: &state, client: client, haptics: haptics, cancelCommandWaitID: cancelCommandWaitID)
    }
  }

  @inline(never)
  private static func finishCommand<CancelCommandWait: Hashable & Sendable>(
    _ result: Result<String, ComposerCommandFailure>,
    in state: inout SessionFeature.State,
    client: OpenCodeClient,
    haptics: HapticsClient,
    cancelCommandWaitID: CancelCommandWait
  ) -> Effect<SessionFeature.Action> {
    switch result {
    case let .success(sessionID):
      if state.session != nil, state.pendingModel == state.sendModel {
        state.pendingModel = nil
      }
      let server = state.server
      let model = state.sendModel
      return .merge(
        .send(.refreshRequested(.open)),
        .run { send in
          do { try await client.waitForIdle(server, sessionID) } catch { return }
          guard !Task.isCancelled else { return }
          if let model {
            try? await client.switchModel(server, sessionID, model)
          }
          await send(.replyCompleted(sessionID: sessionID))
        }
        .cancellable(id: cancelCommandWaitID, cancelInFlight: true)
      )
    case let .failure(failure):
      state.isAwaitingReply = false
      state.keepAsDraft(failure.draft)
      state.dictationError = failure.error.message
      haptics.play(.error)
      AppLog.send.error("command failed: \(failure.error.logSummary)")
      return .none
    }
  }

  private static func chooseRow<
    CancelFiles: Hashable & Sendable,
    CancelSessions: Hashable & Sendable,
    CancelAutoRun: Hashable & Sendable
  >(
    id: String,
    in state: inout SessionFeature.State,
    consumingSpace: Bool = false,
    clock: any Clock<Duration>,
    uuid: () -> UUID,
    haptics: HapticsClient,
    cancelFilesID: CancelFiles,
    cancelSessionsID: CancelSessions,
    cancelAutoRunID: CancelAutoRun
  ) -> Effect<SessionFeature.Action> {
    guard let trigger = state.autocomplete.activeTrigger,
          let item = state.autocomplete.rows.first(where: { $0.id == id && $0.isSelectable })
    else { return .none }

    let ns = state.draft as NSString
    let triggerRange = trigger.nsRange
    var range = triggerRange
    guard range.location != NSNotFound, NSMaxRange(range) <= ns.length else { return .none }
    if consumingSpace, NSMaxRange(range) < ns.length, ns.character(at: NSMaxRange(range)) == 0x20 {
      range.length += 1
    }
    // `/cd`, `/thinking` and `/effort` open a picker when chosen (or when a
    // space ends the token), as long as nothing but whitespace follows them.
    if let command = ComposerLocalCommands.pickerCommand(commandName(for: item)),
       trigger.mode == .command, triggerRange.location == 0,
       onlyWhitespace(from: NSMaxRange(triggerRange), in: ns) {
      let wasSearching = state.autocomplete.isSearchingFiles
      let wasSearchingSessions = state.autocomplete.sessionSearch != nil
      state.draft = ""
      state.autocomplete.setCaret(offset: 0, draftLength: 0)
      state.autocomplete.closePopover(dismissed: false)
      haptics.play(.tap)
      switch command {
      case ComposerLocalCommands.cdName:
        state.openDirectoryPicker()
      default:
        state.openLevelPicker()
      }
      let cancelEffect: Effect<SessionFeature.Action> = .merge(
        wasSearching ? .cancel(id: cancelFilesID) : .none,
        wasSearchingSessions ? .cancel(id: cancelSessionsID) : .none,
        .cancel(id: cancelAutoRunID)
      )
      return cancelEffect
    }

    let chip = ComposerAutocompleteChip(id: uuid(), item: item)
    let replacement = "\(chip.token) "
    state.draft = ns.replacingCharacters(in: range, with: replacement)
    let newCaret = trigger.nsRange.location + (replacement as NSString).length
    state.autocomplete.setCaret(offset: newCaret, draftLength: (state.draft as NSString).length)
    state.autocomplete.chips.append(chip)
    state.autocomplete.chooseGeneration += 1
    state.autocomplete.lastChosenChip = chip

    let wasSearching = state.autocomplete.isSearchingFiles
    let wasSearchingSessions = state.autocomplete.sessionSearch != nil
    state.autocomplete.closePopover(dismissed: false)
    haptics.play(.tap)
    let cancelEffect: Effect<SessionFeature.Action> = .merge(
      wasSearching ? .cancel(id: cancelFilesID) : .none,
      wasSearchingSessions ? .cancel(id: cancelSessionsID) : .none
    )
    if consumingSpace == false, item.kind == .command, ComposerAutocompleteTunables.commandAction.value == .run {
      let delay = Duration.seconds(max(0.01, ComposerAutocompleteTunables.runDelay.value))
      return .merge(
        cancelEffect,
        .run { send in
          do {
            try await clock.sleep(for: delay)
          } catch {
            return
          }
          guard !Task.isCancelled else { return }
          await send(.sendTapped)
        }
        .cancellable(id: cancelAutoRunID, cancelInFlight: true)
      )
    }
    return cancelEffect
  }

  private static func commandName(for item: AutocompleteItem) -> String {
    if case let .command(command) = item.payload { return command.name }
    return ""
  }

  private static func onlyWhitespace(from start: Int, in ns: NSString) -> Bool {
    guard start <= ns.length else { return false }
    var index = start
    while index < ns.length {
      if !AutocompleteTrigger.isWhitespaceUTF16(ns.character(at: index)) { return false }
      index += 1
    }
    return true
  }
}
