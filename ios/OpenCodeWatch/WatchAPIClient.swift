import Foundation

/// A compact V2 server client for the Watch. It uses the same
/// `OpenCodeServer` wire primitive as the iPhone app (authorization, headers,
/// endpoint building) and talks to the server directly over Wi-Fi or
/// cellular.
struct WatchAPIClient {
  var server: OpenCodeServer
  var urlSession: URLSession = .shared
  var defaultTimeout: TimeInterval = 12

  private static func locationQuery(_ directory: String?) -> [URLQueryItem] {
    directory.map { [URLQueryItem(name: "location[directory]", value: $0)] } ?? []
  }

  // MARK: Core request

  func perform(
    path: String,
    query: [URLQueryItem] = [],
    method: String = "GET",
    body: Data? = nil,
    timeout: TimeInterval? = nil
  ) async throws -> Data {
    guard let url = server.endpoint(path: path, query: query) else {
      throw WatchAPIError(message: "Enter a valid HTTP or HTTPS server URL.")
    }
    var request = URLRequest(url: url)
    request.httpMethod = method
    request.timeoutInterval = timeout ?? defaultTimeout
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    if let body {
      request.httpBody = body
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }
    request.setValue("experimental-media-uri", forHTTPHeaderField: "X-OpenCode-Capabilities")
    server.authorize(&request)

    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await urlSession.data(for: request)
    } catch is CancellationError {
      throw CancellationError()
    } catch let error as URLError where error.code == .cancelled {
      throw CancellationError()
    } catch {
      if Task.isCancelled { throw CancellationError() }
      throw WatchAPIError(message: "Couldn’t reach the OpenCode server", isTransport: true)
    }
    guard let http = response as? HTTPURLResponse else {
      throw WatchAPIError(message: "The server returned an invalid response.", isTransport: true)
    }
    guard (200..<300).contains(http.statusCode) else {
      throw WatchAPIError(message: Self.errorMessage(from: data, status: http.statusCode), statusCode: http.statusCode)
    }
    return data
  }

  func request<T: Decodable>(
    _ type: T.Type = T.self,
    path: String,
    query: [URLQueryItem] = [],
    method: String = "GET",
    body: Data? = nil,
    timeout: TimeInterval? = nil
  ) async throws -> T {
    let data = try await perform(path: path, query: query, method: method, body: body, timeout: timeout)
    do {
      return try JSONDecoder().decode(T.self, from: data)
    } catch {
      throw WatchAPIError(message: "Couldn’t read the server response.")
    }
  }

  private static func errorMessage(from data: Data, status: Int) -> String {
    if status == 401 { return "The server rejected these credentials." }
    if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
      if let message = object["message"] as? String, !message.isEmpty, message.count <= 200 {
        return message
      }
      if let nested = object["error"] as? [String: Any],
         let message = nested["message"] as? String, !message.isEmpty, message.count <= 200 {
        return message
      }
      if let message = object["error"] as? String, !message.isEmpty, message.count <= 200 {
        return message
      }
    }
    return "The server returned HTTP \(status)."
  }

  private func encoded<T: Encodable>(_ value: T) throws -> Data {
    do {
      return try JSONEncoder().encode(value)
    } catch {
      throw WatchAPIError(message: "Couldn’t encode the request.")
    }
  }

  // MARK: Health & location

  func health() async -> Bool {
    guard !Task.isCancelled else { return false }
    do {
      let info: WatchServerInfoDTO = try await request(path: "/api/info", timeout: 5)
      return !(info.version?.isEmpty ?? true) && info.pid != nil
    } catch {
      return false
    }
  }

  func defaultDirectory() async -> String? {
    let payload: WatchDefaultLocationDTO? = try? await request(path: "/api/location")
    guard let payload else { return nil }
    let trimmed = payload.directory.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }

  // MARK: Sessions

  func rootSessions(limit: Int = 50) async throws -> [WatchSession] {
    let payload: WatchSessionsPayload = try await request(
      path: "/api/session",
      query: [
        URLQueryItem(name: "parentID", value: "null"),
        URLQueryItem(name: "archived", value: "false"),
        URLQueryItem(name: "order", value: "desc"),
        URLQueryItem(name: "limit", value: String(limit)),
      ]
    )
    return payload.data
      .map(WatchSession.init(dto:))
      .filter { !$0.archived && $0.parentID == nil }
  }

  func childSessions(parentID: String) async throws -> [WatchSession] {
    let payload: WatchDataPayload<[WatchSessionDTO]> = try await request(
      path: "/api/session",
      query: [
        URLQueryItem(name: "parentID", value: parentID),
        URLQueryItem(name: "order", value: "desc"),
        URLQueryItem(name: "limit", value: "100"),
      ]
    )
    return payload.data.map(WatchSession.init(dto:)).filter { !$0.archived }
  }

  func session(id: String) async throws -> WatchSession {
    let payload: WatchDataPayload<WatchSessionDTO> = try await request(path: "/api/session/\(id)")
    return WatchSession(dto: payload.data)
  }

  func activeSessionIDs() async throws -> Set<String> {
    let payload: WatchDataPayload<[String: WatchActiveInfo]> = try await request(path: "/api/session/active")
    return Set(payload.data.keys)
  }

  func createSession(directory: String, id: String) async throws -> WatchSession {
    struct Body: Encodable {
      struct Location: Encodable { var directory: String }
      var id: String
      var location: Location
    }
    let body = try encoded(Body(id: id, location: .init(directory: directory)))
    let payload: WatchDataPayload<WatchSessionDTO> = try await request(
      path: "/api/session",
      method: "POST",
      body: body,
      timeout: 20
    )
    return WatchSession(dto: payload.data)
  }

  func interrupt(sessionID: String) async throws {
    _ = try await perform(
      path: "/api/session/\(sessionID)/interrupt",
      query: [URLQueryItem(name: "resume", value: "true")],
      method: "POST"
    )
  }

  // MARK: Transcript

  func messages(sessionID: String, limit: Int = 30) async throws -> [WatchServerMessage] {
    struct MessagesPayload: Decodable {
      var data: [WatchServerMessage]
      var cursor: WatchCursorDTO?
    }
    let payload: MessagesPayload = try await request(
      path: "/api/session/\(sessionID)/message",
      query: [
        URLQueryItem(name: "order", value: "desc"),
        URLQueryItem(name: "limit", value: String(limit)),
      ]
    )
    return payload.data
  }

  func sendPrompt(sessionID: String, text: String, messageID: String) async throws {
    struct Body: Encodable {
      var id: String
      var text: String
    }
    let payload = try encoded(Body(id: messageID, text: text))
    _ = try await perform(
      path: "/api/session/\(sessionID)/prompt",
      method: "POST",
      body: payload,
      timeout: 30
    )
  }

  // MARK: Pending requests

  func pendingRequests(directory: String) async throws -> WatchPendingRequests {
    async let permissionTask = permissionRequests(directory: directory)
    async let formTask = formRequests(directory: directory)
    let permissions = try await permissionTask
    let forms = try await formTask
    return WatchPendingRequests(permissions: permissions, forms: forms)
  }

  private func permissionRequests(directory: String) async throws -> [WatchPermissionRequest] {
    do {
      let payload: WatchDataPayload<[WatchPermissionRequest]> = try await request(
        path: "/api/permission/request",
        query: Self.locationQuery(directory),
        timeout: 60
      )
      return payload.data
    } catch let error as WatchAPIError where error.statusCode == 404 {
      return []
    }
  }

  private func formRequests(directory: String) async throws -> [WatchFormRequest] {
    do {
      let payload: WatchFormsPayload = try await request(
        path: "/api/form",
        query: Self.locationQuery(directory),
        timeout: 60
      )
      let location = payload.location?.directory
      return payload.data.map { form in
        guard form.isGlobal else { return form }
        var copy = form
        copy.locationDirectory = location ?? directory
        return copy
      }
    } catch let error as WatchAPIError where error.statusCode == 404 {
      return []
    }
  }

  func replyPermission(sessionID: String, requestID: String, decision: String) async throws {
    struct Body: Encodable { var decision: String }
    let payload = try encoded(Body(decision: decision))
    _ = try await perform(
      path: "/api/session/\(sessionID)/permission/\(requestID)/reply",
      method: "POST",
      body: payload,
      timeout: 20
    )
  }

  func replyForm(
    sessionID: String,
    formID: String,
    answer: [String: WatchFormValue],
    locationDirectory: String?
  ) async throws {
    struct Body: Encodable { var answer: [String: WatchFormValue] }
    let payload = try encoded(Body(answer: answer))
    let query = sessionID == "global" ? Self.locationQuery(locationDirectory) : []
    _ = try await perform(
      path: "/api/session/\(sessionID)/form/\(formID)/reply",
      query: query,
      method: "POST",
      body: payload,
      timeout: 20
    )
  }

  func cancelForm(
    sessionID: String,
    formID: String,
    message: String?,
    locationDirectory: String?
  ) async throws {
    var query = sessionID == "global" ? Self.locationQuery(locationDirectory) : []
    if let message, !message.isEmpty {
      query.append(URLQueryItem(name: "message", value: message))
    }
    _ = try await perform(
      path: "/api/session/\(sessionID)/form/\(formID)",
      query: query,
      method: "DELETE",
      timeout: 20
    )
  }

  // MARK: Info sources

  func runningShells(directory: String) async throws -> [WatchShell] {
    let payload: WatchDataPayload<[WatchShellDTO]> = try await request(
      path: "/api/shell",
      query: Self.locationQuery(directory),
      timeout: 20
    )
    return payload.data
      .filter { $0.status == "running" }
      .map { WatchShell(id: $0.id, command: $0.command, status: $0.status, sessionID: $0.metadata?.sessionID) }
  }

  func runningJobs(sessionID: String) async throws -> [WatchJob] {
    let payload: WatchDataPayload<[WatchJobDTO]> = try await request(
      path: "/api/experimental/job",
      query: [
        URLQueryItem(name: "sessionID", value: sessionID),
        URLQueryItem(name: "descendants", value: "true"),
        URLQueryItem(name: "status", value: "running"),
      ],
      timeout: 20
    )
    return payload.data
      .map { WatchJob(id: $0.id, kind: $0.kind, sessionID: $0.sessionID, status: $0.status, childSessionID: $0.childSessionID) }
      .filter(\.isRunning)
  }

  func modelCatalog(directory: String?) async throws -> [WatchModel] {
    let query = Self.locationQuery(directory)
    let models: WatchDataPayload<[WatchModelInfoDTO]> = try await request(path: "/api/model", query: query, timeout: 60)
    let providers = try? await request(WatchDataPayload<[WatchProviderDTO]>.self, path: "/api/provider", query: query, timeout: 10)
    var providerNames: [String: String] = [:]
    for provider in providers?.data ?? [] {
      let name = provider.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      if !name.isEmpty, name != provider.id { providerNames[provider.id] = name }
    }
    return models.data
      .filter { $0.enabled && $0.status == "active" }
      .map { info in
        WatchModel(
          modelID: info.modelID,
          providerID: info.providerID,
          name: info.name,
          contextLimit: info.limit?.context.flatMap { $0 > 0 ? $0 : nil },
          providerName: providerNames[info.providerID],
          catalogKey: info.catalogKey
        )
      }
  }

  func switchModel(sessionID: String, model: WatchModel) async throws {
    struct Body: Encodable { var model: WatchModelRef }
    let payload = try encoded(Body(model: model.ref))
    _ = try await perform(
      path: "/api/session/\(sessionID)/model",
      method: "POST",
      body: payload,
      timeout: 20
    )
  }

  // MARK: Derived views

  static func chatRows(from messages: [WatchServerMessage]) -> [WatchChatRow] {
    var rows: [WatchChatRow] = []
    for message in messages.reversed() {
      switch message.type {
      case "user":
        if let text = message.text?.trimmedNonEmpty {
          rows.append(.message(id: message.id, role: .user, text: text))
        }
      case "assistant":
        let textParts = (message.content ?? [])
          .filter { $0.type == "text" }
          .compactMap { $0.text?.trimmedNonEmpty }
        if !textParts.isEmpty {
          rows.append(.message(id: "\(message.id)-text", role: .assistant, text: textParts.joined(separator: "\n\n")))
        }
        var index = 0
        for part in message.content ?? [] where part.type == "tool" {
          let partID = part.id ?? "\(index)"
          rows.append(.tool(
            id: "\(message.id)-tool-\(partID)",
            name: part.name ?? "tool",
            status: part.state?.status ?? "done",
            detail: nil
          ))
          index += 1
        }
        if let error = message.error {
          let raw = error.message ?? ""
          let human = (raw.split(separator: "{").first.map(String.init) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
          let kind = error.type ?? "error"
          rows.append(.error(
            id: "\(message.id)-error",
            text: human.isEmpty ? "Run failed: \(kind)" : "Run failed: \(kind) — \(human)"
          ))
        }
      case "shell":
        rows.append(.tool(
          id: message.id,
          name: "shell",
          status: message.status ?? "done",
          detail: message.command
        ))
      case "skill":
        rows.append(.tool(id: message.id, name: "skill", status: "done", detail: message.name))
      case "compaction":
        let status = message.status ?? "completed"
        rows.append(.notice(id: message.id, text: status == "completed" ? "Context compacted" : "Compacting context"))
      case "model-switched":
        if let ref = message.model?.ref {
          rows.append(.notice(id: message.id, text: "Model: \(ref.id)"))
        }
      case "synthetic":
        if let description = message.description?.trimmedNonEmpty {
          rows.append(.notice(id: message.id, text: description))
        }
      case "idle":
        if message.outcome == "failed", let error = message.error {
          let raw = error.message ?? ""
          let human = (raw.split(separator: "{").first.map(String.init) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
          rows.append(.error(id: "\(message.id)-idle-error", text: human.isEmpty ? "Run failed" : human))
        }
      default:
        break
      }
    }
    return rows
  }

  /// Newest-first page, as `/message?order=desc` returns it.
  static func contextUsage(from messages: [WatchServerMessage]) -> WatchContextUsage {
    for message in messages.prefix(8) {
      if message.type == "compaction", message.status == "completed" { return .empty }
      guard message.type == "assistant",
            let tokens = message.tokens,
            let model = message.model?.ref
      else { continue }
      let total = tokens.input + tokens.output + tokens.reasoning + tokens.cache.read + tokens.cache.write
      guard total.isFinite, total > 0 else { return .empty }
      return .measured(tokens: Int(total), model: model)
    }
    return .empty
  }
}

extension String {
  var trimmedNonEmpty: String? {
    let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }
}
