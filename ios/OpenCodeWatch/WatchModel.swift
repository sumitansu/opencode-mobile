import Combine
import Foundation

/// The Watch app's single source of truth: resolves the server, polls the
/// active session, and performs every action the Watch can take.
final class WatchStore: ObservableObject {
  struct Info: Equatable {
    var state: WatchAgentState = .offline
    var subagentsTotal = 0
    var subagentsRunning = 0
    var shellsRunning = 0
    var jobsRunning = 0
    var contextTokens: Int?
    var contextLimit: Int?
    var contextPercent: Double?
    var contextModel: WatchModelRef?
    var currentModelRef: WatchModelRef?
    var currentModelName: String?
    var pendingCount = 0
    var cost: Double?
    var familyIDs: Set<String> = []
    var isWorking = false
  }

  @Published var server: OpenCodeServer?
  @Published var sessions: [WatchSession] = []
  @Published var activeSessionID: String?
  @Published var activeSession: WatchSession?
  @Published var activeSessionIDs: Set<String> = []
  @Published var rows: [WatchChatRow] = []
  @Published var transcriptRevision = 0
  @Published var info = Info()
  @Published var permissions: [WatchPermissionRequest] = []
  @Published var forms: [WatchFormRequest] = []
  @Published var models: [WatchModel] = []
  @Published var modelsLoading = false
  @Published var modelError: String?
  @Published var connectionError: String?
  @Published var lastRefreshed: Date?
  @Published var isRefreshing = false
  @Published var isSending = false
  @Published var isCreatingSession = false
  @Published var isInterrupting = false
  @Published var isSwitchingModel = false
  @Published var actionInFlight: Set<String> = []
  @Published var phoneReachable = false

  let phone = WatchPhoneLink()
  private let store = WatchCredentialStore()
  private var stored = WatchStoredState()
  private var client: WatchAPIClient?
  private var resolvedServer: OpenCodeServer?
  private var lastPhoneSessionID: String?
  private var pollTask: Task<Void, Never>?
  private var isActive = false
  private var pollCounter = 0
  private var messagesNewestFirst: [WatchServerMessage] = []
  private var modelsDirectory: String?
  private var modelsCache: [String: [WatchModel]] = [:]
  private var modelsLoadingDirectory: String?
  private var modelLoadGeneration = 0
  private var refreshGeneration = 0
  private var pendingRefresh = false
  private var pendingRefreshFull = false
  private var knownParents: [String: String] = [:]
  private var familyCache: [String: (sessions: [WatchSession], at: Date)] = [:]
  private var pendingPrompt: (sessionID: String, text: String, id: String)?
  private var pendingNewSession: (id: String, directory: String)?

  init() {
    stored = store.loadState()
    server = store.loadServer()
    activeSessionID = stored.activeSessionID
    lastPhoneSessionID = stored.lastPhoneSessionID
    if !stored.sessions.isEmpty {
      sessions = stored.sessions.map { summary in
        WatchSession(id: summary.id, title: summary.title, directory: "", updatedAt: .distantPast)
      }
    }
    if let id = activeSessionID {
      activeSession = sessions.first { $0.id == id }
    }
    phone.onPayload = { [weak self] payload in
      Task { @MainActor in self?.apply(payload) }
    }
    phone.onReachability = { [weak self] reachable in
      Task { @MainActor in self?.phoneReachable = reachable }
    }
    phone.start()
  }

  // MARK: Lifecycle

  @MainActor
  func setActive(_ active: Bool) {
    guard active != isActive else {
      if active {
        Task { @MainActor in await self.refresh(full: true) }
      }
      return
    }
    isActive = active
    if active {
      phone.requestCredentials()
      startPolling()
      Task { @MainActor in await self.refresh(full: true) }
    } else {
      pollTask?.cancel()
      pollTask = nil
    }
  }

  @MainActor
  private func startPolling() {
    pollTask?.cancel()
    pollTask = Task { @MainActor [weak self] in
      while !Task.isCancelled {
        guard let self else { return }
        await self.refresh()
        let working = self.info.state == .working || self.info.state == .needsInput
        let interval: UInt64 = working ? 2_500_000_000 : 5_000_000_000
        do {
          try await Task.sleep(nanoseconds: interval)
        } catch {
          return
        }
      }
    }
  }

  @MainActor
  func requestPhoneCredentials() {
    phone.requestCredentials()
  }

  // MARK: Phone sync

  @MainActor
  private func apply(_ payload: WatchSyncPayload) {
    if payload.clear {
      clearServer()
      return
    }
    var shouldRefresh = false
    if let incoming = payload.server {
      if server != incoming {
        server = incoming
        store.saveServer(incoming)
        resetForServerChange()
        shouldRefresh = true
      }
    }
    stored.serverKey = payload.serverKey

    var phoneChanged = false
    if let phoneActive = payload.activeSessionID {
      let changed = lastPhoneSessionID.map { $0 != phoneActive } ?? true
      if activeSessionID == nil || changed {
        activeSessionID = phoneActive
        phoneChanged = true
      }
      lastPhoneSessionID = phoneActive
    }

    if stored.sessions != payload.sessions || (sessions.isEmpty && !payload.sessions.isEmpty) {
      stored.sessions = payload.sessions
      if sessions.isEmpty {
        sessions = payload.sessions.map { summary in
          WatchSession(id: summary.id, title: summary.title, directory: "", updatedAt: .distantPast)
        }
      }
      if phoneChanged { shouldRefresh = true }
    }
    if phoneChanged { shouldRefresh = true }
    persist()
    if shouldRefresh {
      Task { @MainActor in await self.refresh(full: true) }
    }
  }

  @MainActor
  private func resetForServerChange() {
    refreshGeneration += 1
    resolvedServer = nil
    client = nil
    sessions = []
    activeSessionID = nil
    activeSession = nil
    activeSessionIDs = []
    rows = []
    transcriptRevision += 1
    permissions = []
    forms = []
    models = []
    modelsDirectory = nil
    modelsCache = [:]
    messagesNewestFirst = []
    knownParents = [:]
    familyCache = [:]
    pendingPrompt = nil
    pendingNewSession = nil
    stored = WatchStoredState()
    info = Info(state: .noSession)
  }

  @MainActor
  private func clearServer() {
    refreshGeneration += 1
    server = nil
    resolvedServer = nil
    client = nil
    sessions = []
    activeSessionID = nil
    activeSession = nil
    activeSessionIDs = []
    rows = []
    transcriptRevision += 1
    permissions = []
    forms = []
    models = []
    modelsDirectory = nil
    modelsCache = [:]
    messagesNewestFirst = []
    knownParents = [:]
    familyCache = [:]
    pendingPrompt = nil
    pendingNewSession = nil
    connectionError = nil
    lastRefreshed = nil
    info = Info(state: .noSession)
    lastPhoneSessionID = nil
    stored = WatchStoredState()
    store.deleteServer()
    store.saveState(stored)
  }

  private func persist() {
    stored.activeSessionID = activeSessionID
    stored.lastPhoneSessionID = lastPhoneSessionID
    stored.updatedAt = Date()
    store.saveState(stored)
  }

  // MARK: Client resolution

  @MainActor
  private func resolveClient() async -> WatchAPIClient? {
    guard let base = server else { return nil }
    if let client, let resolved = resolvedServer, resolved.persistenceID == base.persistenceID {
      return client
    }
    for candidate in base.candidateURLs {
      if Task.isCancelled { return nil }
      let candidateServer = base.at(url: candidate)
      let probe = WatchAPIClient(server: candidateServer)
      if await probe.health() {
        guard !Task.isCancelled else { return nil }
        let resolved = WatchAPIClient(server: candidateServer)
        resolvedServer = candidateServer
        client = resolved
        connectionError = nil
        return resolved
      }
    }
    client = nil
    resolvedServer = nil
    return nil
  }

  @MainActor
  private func note(_ error: Error) {
    guard let api = error as? WatchAPIError else { return }
    if api.isTransport {
      client = nil
      resolvedServer = nil
      connectionError = api.message
    }
  }

  /// Returns true when the refresh should stop: cancellation or a transport
  /// failure (the next tick re-resolves the server).
  @MainActor
  private func handleFetchError(_ error: Error) -> Bool {
    if error is CancellationError || Task.isCancelled { return true }
    guard let api = error as? WatchAPIError else { return false }
    if api.isTransport {
      client = nil
      resolvedServer = nil
      connectionError = api.message
      return true
    }
    if api.statusCode == 401 {
      connectionError = api.message
      return true
    }
    return false
  }

  // MARK: Polling

  @MainActor
  func refresh(full: Bool = false) async {
    guard server != nil else {
      connectionError = "Open the OpenCode iPhone app to connect a server"
      info = Info(state: .noSession)
      return
    }
    if isRefreshing {
      pendingRefresh = true
      pendingRefreshFull = pendingRefreshFull || full
      return
    }
    isRefreshing = true
    let generation = refreshGeneration
    defer {
      isRefreshing = false
      if pendingRefresh {
        pendingRefresh = false
        let nextFull = pendingRefreshFull
        pendingRefreshFull = false
        if isActive {
          Task { @MainActor in await self.refresh(full: nextFull) }
        }
      }
    }

    guard !Task.isCancelled else { return }
    guard let client = await resolveClient() else {
      if connectionError == nil {
        connectionError = "Couldn’t reach the OpenCode server"
      }
      info.state = activeSessionID == nil ? .noSession : .offline
      return
    }
    guard generation == refreshGeneration, !Task.isCancelled else { return }
    connectionError = nil
    pollCounter += 1

    var fetchedActiveIDs: Set<String>?
    do {
      let ids = try await client.activeSessionIDs()
      guard generation == refreshGeneration, !Task.isCancelled else { return }
      fetchedActiveIDs = ids
      activeSessionIDs = ids
    } catch {
      if handleFetchError(error) { return }
      guard generation == refreshGeneration else { return }
    }
    let activeIDs = fetchedActiveIDs ?? activeSessionIDs

    if full || sessions.isEmpty || pollCounter % 4 == 0 {
      do {
        let list = try await client.rootSessions(limit: 50)
        guard generation == refreshGeneration, !Task.isCancelled else { return }
        sessions = list
        stored.sessions = list.prefix(60).map { session in
          WatchSessionSummary(id: session.id, title: session.title, projectName: nil, isPinned: false)
        }
        persist()
      } catch {
        if handleFetchError(error) { return }
        guard generation == refreshGeneration else { return }
      }
    }

    if activeSessionID == nil, let first = sessions.first {
      activeSessionID = first.id
      persist()
    }

    var session = sessions.first { $0.id == activeSessionID }
    if session == nil, let id = activeSessionID {
      do {
        let fetched = try await client.session(id: id)
        guard generation == refreshGeneration, !Task.isCancelled else { return }
        session = fetched
        if !sessions.contains(where: { $0.id == id }) {
          sessions.insert(fetched, at: 0)
        }
      } catch {
        if handleFetchError(error) { return }
        guard generation == refreshGeneration else { return }
      }
    }
    guard generation == refreshGeneration, !Task.isCancelled else { return }
    activeSession = session

    guard let session else {
      rows = []
      do {
        if let directory = await client.defaultDirectory() {
          guard generation == refreshGeneration, !Task.isCancelled else { return }
          let pending = try await client.pendingRequests(directory: directory)
          guard generation == refreshGeneration, !Task.isCancelled else { return }
          permissions = pending.permissions
          forms = pending.forms
        }
      } catch {
        if handleFetchError(error) { return }
        guard generation == refreshGeneration else { return }
      }
      let count = permissions.count + forms.count
      var next = Info(state: count > 0 ? .needsInput : .noSession)
      next.pendingCount = count
      info = next
      lastRefreshed = Date()
      return
    }

    do {
      let messages = try await client.messages(sessionID: session.id, limit: 30)
      guard generation == refreshGeneration, !Task.isCancelled else { return }
      messagesNewestFirst = messages
      let nextRows = WatchAPIClient.chatRows(from: messages)
      if nextRows != rows {
        rows = nextRows
        transcriptRevision += 1
      }
    } catch {
      if handleFetchError(error) { return }
      guard generation == refreshGeneration else { return }
    }

    let family: [WatchSession]
    if !full, let cached = familyCache[session.id], Date().timeIntervalSince(cached.at) < 10 {
      family = cached.sessions
    } else {
      family = await fetchFamily(client: client, rootID: session.id, generation: generation)
      guard generation == refreshGeneration, !Task.isCancelled else { return }
      familyCache[session.id] = (sessions: family, at: Date())
    }
    for child in family {
      if let parent = child.parentID { knownParents[child.id] = parent }
    }
    let familyIDs = Set(family.map(\.id)).union([session.id])

    if !session.directory.isEmpty {
      do {
        let pending = try await client.pendingRequests(directory: session.directory)
        guard generation == refreshGeneration, !Task.isCancelled else { return }
        permissions = pending.permissions.filter { familyIDs.contains($0.sessionID) }
        forms = pending.forms.filter { $0.isGlobal || familyIDs.contains($0.sessionID) }
      } catch {
        if handleFetchError(error) { return }
        guard generation == refreshGeneration else { return }
      }
    }

    var shellsCount = info.shellsRunning
    if !session.directory.isEmpty {
      do {
        let shells = try await client.runningShells(directory: session.directory)
        guard generation == refreshGeneration, !Task.isCancelled else { return }
        shellsCount = shells.filter { shell in
          guard let owner = shell.sessionID else { return true }
          return familyIDs.contains(owner)
        }.count
      } catch {
        if handleFetchError(error) { return }
        guard generation == refreshGeneration else { return }
      }
    }

    var jobsCount = info.jobsRunning
    do {
      let jobs = try await client.runningJobs(sessionID: session.id)
      guard generation == refreshGeneration, !Task.isCancelled else { return }
      jobsCount = jobs.count
    } catch {
      if handleFetchError(error) { return }
      guard generation == refreshGeneration else { return }
    }

    guard generation == refreshGeneration, !Task.isCancelled else { return }

    let usage = WatchAPIClient.contextUsage(from: messagesNewestFirst)
    var usageTokens: Int?
    var usageModel: WatchModelRef?
    if case let .measured(tokens, model) = usage {
      usageTokens = tokens
      usageModel = model
    }

    let catalog = modelsDirectory == session.directory ? models : []
    let currentMatched = catalog.first { $0.matches(session.model) }
    let usageMatched = catalog.first { $0.matches(usageModel) }
    let ref = session.model ?? usageModel

    var next = Info()
    next.subagentsTotal = family.count
    next.subagentsRunning = activeIDs.intersection(familyIDs.subtracting([session.id])).count
    next.shellsRunning = shellsCount
    next.jobsRunning = jobsCount
    next.familyIDs = familyIDs
    next.isWorking = activeIDs.contains { familyIDs.contains($0) }
    next.pendingCount = permissions.count + forms.count
    next.contextTokens = usageTokens
    next.contextModel = usageModel
    next.currentModelRef = ref
    next.currentModelName = currentMatched?.shortName ?? ref?.id
    next.cost = session.cost
    let limit = usageMatched?.contextLimit
    next.contextLimit = limit
    if let tokens = usageTokens, let limit, limit > 0 {
      next.contextPercent = min(1, max(0, Double(tokens) / Double(limit)))
    }
    next.state = next.pendingCount > 0 ? .needsInput : (next.isWorking ? .working : .idle)
    info = next
    lastRefreshed = Date()

      if !session.directory.isEmpty, modelsDirectory != session.directory, !(modelsLoading && modelsLoadingDirectory == session.directory) {
      Task { @MainActor in await self.loadModels(for: session.directory, force: false) }
    }
  }

  @MainActor
  private func fetchFamily(client: WatchAPIClient, rootID: String, generation: Int) async -> [WatchSession] {
    var found: [WatchSession] = []
    var queue = [rootID]
    var seen: Set<String> = [rootID]
    var index = 0
    while index < queue.count, found.count < 60 {
      if Task.isCancelled || generation != refreshGeneration { break }
      let parent = queue[index]
      index += 1
      do {
        let children = try await client.childSessions(parentID: parent)
        guard !Task.isCancelled, generation == refreshGeneration else { break }
        for child in children where seen.insert(child.id).inserted {
          found.append(child)
          queue.append(child.id)
        }
      } catch {
        if error is CancellationError || Task.isCancelled { break }
        if let api = error as? WatchAPIError, api.isTransport { break }
      }
    }
    return found
  }

  // MARK: Models

  @MainActor
  func loadModelsIfNeeded(force: Bool = false) async {
    let directory = activeSession?.directory ?? ""
    if directory.isEmpty {
      modelError = "Open a session first"
      return
    }
    await loadModels(for: directory, force: force)
  }

  @MainActor
  private func loadModels(for directory: String, force: Bool) async {
    guard !directory.isEmpty else {
      modelError = "Open a session first"
      return
    }
    if !force, let cached = modelsCache[directory] {
      models = cached
      modelsDirectory = directory
      modelError = nil
      if modelsLoadingDirectory == directory {
        modelsLoading = false
        modelsLoadingDirectory = nil
      }
      refreshDerivedModelInfo()
      return
    }
    guard server != nil else {
      modelError = "Open the OpenCode iPhone app to connect a server"
      return
    }
    if !force, modelsLoading, modelsLoadingDirectory == directory { return }
    guard let client = await resolveClient() else {
      modelError = "Couldn’t reach the OpenCode server"
      return
    }
    modelLoadGeneration += 1
    let token = modelLoadGeneration
    modelsLoading = true
    modelsLoadingDirectory = directory
    modelError = nil
    defer {
      if token == modelLoadGeneration {
        modelsLoading = false
        modelsLoadingDirectory = nil
      }
    }
    do {
      let loaded = try await client.modelCatalog(directory: directory)
      guard token == modelLoadGeneration else { return }
      modelsCache[directory] = loaded
      if (activeSession?.directory ?? "") == directory {
        models = loaded
        modelsDirectory = directory
        refreshDerivedModelInfo()
      }
    } catch {
      guard token == modelLoadGeneration else { return }
      if error is CancellationError || Task.isCancelled { return }
      note(error)
      modelError = (error as? WatchAPIError)?.message ?? "Couldn’t load models"
    }
  }

  @MainActor
  private func refreshDerivedModelInfo() {
    var next = info
    let ref = activeSession?.model ?? next.currentModelRef
    if let matched = models.first(where: { $0.matches(ref) }) {
      next.currentModelName = matched.shortName
    }
    if let usageModel = next.contextModel,
       let matched = models.first(where: { $0.matches(usageModel) }),
       let limit = matched.contextLimit {
      next.contextLimit = limit
      if let tokens = next.contextTokens, limit > 0 {
        next.contextPercent = min(1, max(0, Double(tokens) / Double(limit)))
      }
    }
    info = next
  }

  var currentModel: WatchModel? {
    let ref = activeSession?.model ?? info.currentModelRef
    return models.first { $0.matches(ref) }
  }

  @MainActor
  func switchModel(_ model: WatchModel) async -> String? {
    guard let sessionID = activeSessionID ?? activeSession?.id else {
      return "Start a session first"
    }
    guard !isSwitchingModel else { return nil }
    guard let client = await resolveClient() else {
      return "Couldn’t reach the OpenCode server"
    }
    isSwitchingModel = true
    defer { isSwitchingModel = false }
    do {
      try await client.switchModel(sessionID: sessionID, model: model)
      WatchHaptics.success()
      activeSession?.model = model.ref
      sessions = sessions.map { item in
        guard item.id == sessionID else { return item }
        var copy = item
        copy.model = model.ref
        return copy
      }
      var next = info
      next.currentModelRef = model.ref
      next.currentModelName = model.shortName
      info = next
      Task { @MainActor in await self.refresh() }
      return nil
    } catch {
      note(error)
      WatchHaptics.failure()
      return (error as? WatchAPIError)?.message ?? "Couldn’t switch models"
    }
  }

  // MARK: Session actions

  @MainActor
  func isSessionWorking(_ id: String) -> Bool {
    if activeSessionIDs.contains(id) { return true }
    for active in activeSessionIDs {
      var current = active
      var seen = Set<String>()
      while let parent = knownParents[current], seen.insert(current).inserted {
        if parent == id { return true }
        current = parent
      }
    }
    return false
  }

  @MainActor
  func switchSession(_ id: String) {
    guard activeSessionID != id else { return }
    refreshGeneration += 1
    activeSessionID = id
    activeSession = sessions.first { $0.id == id }
    messagesNewestFirst = []
    rows = []
    permissions = []
    forms = []
    info = Info(state: .idle)
    persist()
    WatchHaptics.selection()
    Task { @MainActor in await self.refresh(full: true) }
  }

  @MainActor
  func createNewSession() async -> String? {
    guard !isCreatingSession else { return nil }
    guard server != nil else {
      return "Open the OpenCode iPhone app to connect a server"
    }
    guard let client = await resolveClient() else {
      WatchHaptics.failure()
      return "Couldn’t reach the OpenCode server"
    }
    isCreatingSession = true
    defer { isCreatingSession = false }
    var directory = activeSession?.directory
    if directory == nil || directory?.isEmpty == true {
      directory = await client.defaultDirectory()
    }
    guard let directory, !directory.isEmpty else {
      WatchHaptics.failure()
      return "Couldn’t find a folder for the new session"
    }
    let id: String
    if let pending = pendingNewSession, pending.directory == directory {
      id = pending.id
    } else {
      id = ServerID.newSessionID()
      pendingNewSession = (id: id, directory: directory)
    }
    do {
      let created = try await client.createSession(directory: directory, id: id)
      pendingNewSession = nil
      refreshGeneration += 1
      activeSessionID = created.id
      activeSession = created
      sessions.removeAll { $0.id == created.id }
      sessions.insert(created, at: 0)
      messagesNewestFirst = []
      rows = []
      permissions = []
      forms = []
      persist()
      WatchHaptics.success()
      await refresh(full: true)
      return nil
    } catch {
      if error is CancellationError || Task.isCancelled { return nil }
      if let api = error as? WatchAPIError, !api.isTransport { pendingNewSession = nil }
      note(error)
      WatchHaptics.failure()
      return (error as? WatchAPIError)?.message ?? "Couldn’t create a session"
    }
  }

  // MARK: Sending & requests

  @MainActor
  func sendReply(_ text: String) async -> String? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    guard let sessionID = activeSessionID ?? activeSession?.id else {
      return "Start a session first"
    }
    guard !isSending else { return nil }
    guard let client = await resolveClient() else {
      WatchHaptics.failure()
      return "Couldn’t reach the OpenCode server"
    }
    let messageID: String
    if let pending = pendingPrompt, pending.sessionID == sessionID, pending.text == trimmed {
      messageID = pending.id
    } else {
      messageID = ServerID.Generator.live.next("msg_")
      pendingPrompt = (sessionID: sessionID, text: trimmed, id: messageID)
    }
    isSending = true
    defer { isSending = false }
    do {
      try await client.sendPrompt(sessionID: sessionID, text: trimmed, messageID: messageID)
      pendingPrompt = nil
      WatchHaptics.success()
      await refresh()
      return nil
    } catch {
      if error is CancellationError || Task.isCancelled { return nil }
      if let api = error as? WatchAPIError, !api.isTransport { pendingPrompt = nil }
      note(error)
      WatchHaptics.failure()
      return (error as? WatchAPIError)?.message ?? "Couldn’t send the reply"
    }
  }

  @MainActor
  func replyPermission(_ request: WatchPermissionRequest, decision: String) async -> String? {
    guard !actionInFlight.contains(request.id) else { return nil }
    guard let client = await resolveClient() else {
      WatchHaptics.failure()
      return "Couldn’t reach the OpenCode server"
    }
    actionInFlight.insert(request.id)
    defer { actionInFlight.remove(request.id) }
    do {
      try await client.replyPermission(sessionID: request.sessionID, requestID: request.id, decision: decision)
      permissions.removeAll { $0.id == request.id }
      WatchHaptics.success()
      Task { @MainActor in await self.refresh() }
      return nil
    } catch {
      if error is CancellationError || Task.isCancelled { return nil }
      note(error)
      WatchHaptics.failure()
      return (error as? WatchAPIError)?.message ?? "Couldn’t send the reply"
    }
  }

  @MainActor
  func replyForm(_ form: WatchFormRequest, answer: [String: WatchFormValue]) async -> String? {
    guard !actionInFlight.contains(form.id) else { return nil }
    guard let client = await resolveClient() else {
      WatchHaptics.failure()
      return "Couldn’t reach the OpenCode server"
    }
    let location = form.locationDirectory ?? activeSession?.directory
    actionInFlight.insert(form.id)
    defer { actionInFlight.remove(form.id) }
    do {
      try await client.replyForm(
        sessionID: form.sessionID,
        formID: form.id,
        answer: answer,
        locationDirectory: location
      )
      forms.removeAll { $0.id == form.id }
      WatchHaptics.success()
      Task { @MainActor in await self.refresh() }
      return nil
    } catch {
      if error is CancellationError || Task.isCancelled { return nil }
      note(error)
      WatchHaptics.failure()
      return (error as? WatchAPIError)?.message ?? "Couldn’t send the answer"
    }
  }

  @MainActor
  func cancelForm(_ form: WatchFormRequest) async -> String? {
    guard !actionInFlight.contains(form.id) else { return nil }
    guard let client = await resolveClient() else {
      WatchHaptics.failure()
      return "Couldn’t reach the OpenCode server"
    }
    let location = form.locationDirectory ?? activeSession?.directory
    actionInFlight.insert(form.id)
    defer { actionInFlight.remove(form.id) }
    do {
      try await client.cancelForm(
        sessionID: form.sessionID,
        formID: form.id,
        message: nil,
        locationDirectory: location
      )
      forms.removeAll { $0.id == form.id }
      WatchHaptics.click()
      Task { @MainActor in await self.refresh() }
      return nil
    } catch {
      if error is CancellationError || Task.isCancelled { return nil }
      note(error)
      WatchHaptics.failure()
      return (error as? WatchAPIError)?.message ?? "Couldn’t dismiss the request"
    }
  }

  @MainActor
  func interruptActiveSession() async -> String? {
    guard let sessionID = activeSessionID ?? activeSession?.id else { return nil }
    guard !isInterrupting else { return nil }
    guard let client = await resolveClient() else {
      WatchHaptics.failure()
      return "Couldn’t reach the OpenCode server"
    }
    isInterrupting = true
    defer { isInterrupting = false }
    do {
      try await client.interrupt(sessionID: sessionID)
      WatchHaptics.success()
      await refresh()
      return nil
    } catch {
      if error is CancellationError || Task.isCancelled { return nil }
      note(error)
      WatchHaptics.failure()
      return (error as? WatchAPIError)?.message ?? "Couldn’t stop the run"
    }
  }
}
