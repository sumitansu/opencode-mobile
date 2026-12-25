import Foundation

// MARK: - Errors

struct WatchAPIError: Error, Equatable {
  var message: String
  var statusCode: Int? = nil
  var isTransport: Bool = false
}

// MARK: - Wire helpers

struct WatchDataPayload<Value: Decodable>: Decodable {
  var data: Value
}

struct WatchLocationDTO: Decodable {
  var directory: String
}

struct WatchCursorDTO: Decodable {
  var next: String?
}

// MARK: - Sessions

struct WatchSessionDTO: Decodable {
  struct Time: Decodable {
    var updated: Double
    var idle: Int64?
    var viewed: Int64?
    var archived: Int64?
  }

  var id: String
  var projectID: String?
  var title: String?
  var time: Time
  var location: WatchLocationDTO
  var model: WatchModelRef?
  var parentID: String?
  var agent: String?
  var cost: Double?
}

struct WatchSessionsPayload: Decodable {
  var data: [WatchSessionDTO]
  var cursor: WatchCursorDTO?
}

struct WatchSession: Equatable, Identifiable {
  var id: String
  var title: String
  var projectID: String
  var directory: String
  var updatedAt: Date
  var model: WatchModelRef?
  var parentID: String?
  var agent: String?
  var cost: Double?
  var archived: Bool = false

  init(dto: WatchSessionDTO) {
    id = dto.id
    let trimmed = dto.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    title = trimmed.isEmpty ? "Untitled session" : trimmed
    projectID = dto.projectID ?? ""
    directory = dto.location.directory
    updatedAt = Date(timeIntervalSince1970: dto.time.updated / 1_000)
    model = dto.model
    parentID = dto.parentID
    agent = dto.agent
    cost = dto.cost
    archived = dto.time.archived != nil
  }

  init(id: String, title: String, projectID: String = "", directory: String, updatedAt: Date = .distantPast, model: WatchModelRef? = nil) {
    self.id = id
    self.title = title
    self.projectID = projectID
    self.directory = directory
    self.updatedAt = updatedAt
    self.model = model
    self.parentID = nil
    self.agent = nil
    self.cost = nil
    self.archived = false
  }
}

struct WatchActiveInfo: Decodable {
  var type: String?
}

// MARK: - Models

struct WatchModelRef: Codable, Hashable {
  var id: String
  var providerID: String
  var variant: String?
}

struct WatchModelInfoDTO: Decodable {
  struct Limit: Decodable {
    var context: Int?
  }

  var id: String?
  var modelID: String
  var providerID: String
  var name: String
  var enabled: Bool
  var status: String
  var limit: Limit?

  var catalogKey: String {
    if let id, !id.isEmpty, id != modelID { return id }
    return modelID
  }
}

struct WatchProviderDTO: Decodable {
  var id: String
  var name: String?
}

struct WatchModel: Equatable, Identifiable {
  var modelID: String
  var providerID: String
  var name: String
  var contextLimit: Int?
  var providerName: String?

  var key: String { catalogKey }
  var catalogKey: String
  var ref: WatchModelRef { WatchModelRef(id: catalogKey, providerID: providerID, variant: nil) }
  var id: String { "\(providerID)/\(catalogKey)" }

  var shortName: String {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? modelID : trimmed
  }

  var providerTitle: String {
    let candidate = providerName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if !candidate.isEmpty { return candidate }
    return providerID == "opencode" ? "OpenCode" : providerID
  }

  var detail: String {
    if let contextLimit {
      return "\(providerTitle) · \(contextLimit.formatted()) tokens"
    }
    return providerTitle
  }

  func matches(_ ref: WatchModelRef?) -> Bool {
    guard let ref else { return false }
    return providerID == ref.providerID && catalogKey == ref.id
  }
}

// MARK: - Messages

struct WatchErrorPayload: Decodable, Equatable {
  var type: String?
  var message: String?
}

struct WatchTokensPayload: Decodable, Equatable {
  struct Cache: Decodable, Equatable {
    var read: Double = 0
    var write: Double = 0

    init() {}

    init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      read = (try? container.decodeIfPresent(Double.self, forKey: .read)) ?? 0
      write = (try? container.decodeIfPresent(Double.self, forKey: .write)) ?? 0
    }

    private enum CodingKeys: String, CodingKey { case read, write }
  }

  var input: Double = 0
  var output: Double = 0
  var reasoning: Double = 0
  var cache = Cache()

  init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    input = (try? container.decodeIfPresent(Double.self, forKey: .input)) ?? 0
    output = (try? container.decodeIfPresent(Double.self, forKey: .output)) ?? 0
    reasoning = (try? container.decodeIfPresent(Double.self, forKey: .reasoning)) ?? 0
    if let cached = try? container.decodeIfPresent(Cache.self, forKey: .cache) {
      cache = cached
    }
  }

  private enum CodingKeys: String, CodingKey { case input, output, reasoning, cache }
}

struct WatchFlexibleModelRef: Decodable, Equatable {
  var ref: WatchModelRef?

  init(from decoder: any Decoder) throws {
    ref = try? WatchModelRef(from: decoder)
  }
}

struct WatchToolStateDTO: Decodable, Equatable {
  var status: String?
}

struct WatchMessageContentDTO: Decodable, Equatable {
  var type: String
  var id: String?
  var text: String?
  var name: String?
  var state: WatchToolStateDTO?
}

struct WatchServerMessage: Decodable, Identifiable, Equatable {
  var id: String
  var type: String
  var text: String?
  var description: String?
  var status: String?
  var outcome: String?
  var content: [WatchMessageContentDTO]?
  var error: WatchErrorPayload?
  var tokens: WatchTokensPayload?
  var model: WatchFlexibleModelRef?
  var command: String?
  var name: String?
  var exit: Int?

  private enum CodingKeys: String, CodingKey {
    case id, type, text, description, status, outcome, content, error, tokens, model, command, name, exit
  }
}

enum WatchChatRow: Identifiable, Equatable {
  enum Role: Equatable {
    case user
    case assistant
  }

  case message(id: String, role: Role, text: String)
  case tool(id: String, name: String, status: String, detail: String?)
  case notice(id: String, text: String)
  case error(id: String, text: String)

  var id: String {
    switch self {
    case let .message(id, _, _), let .tool(id, _, _, _), let .notice(id, _), let .error(id, _):
      return id
    }
  }
}

// MARK: - Context usage

enum WatchContextUsage: Equatable {
  case empty
  case measured(tokens: Int, model: WatchModelRef)
}

// MARK: - Pending requests

struct WatchPermissionRequest: Decodable, Identifiable, Equatable {
  var id: String
  var sessionID: String
  var action: String
  var resources: [String]

  private enum CodingKeys: String, CodingKey { case id, sessionID, action, resources }

  init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(String.self, forKey: .id)
    sessionID = try container.decode(String.self, forKey: .sessionID)
    action = try container.decode(String.self, forKey: .action)
    resources = (try? container.decodeIfPresent([String].self, forKey: .resources)) ?? []
  }
}

enum WatchFormValue: Equatable, Codable {
  case string(String)
  case number(Double)
  case boolean(Bool)
  case strings([String])

  init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let value = try? container.decode(Bool.self) { self = .boolean(value) }
    else if let value = try? container.decode(Double.self) { self = .number(value) }
    else if let value = try? container.decode(String.self) { self = .string(value) }
    else { self = .strings(try container.decode([String].self)) }
  }

  func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case let .string(value): try container.encode(value)
    case let .number(value): try container.encode(value)
    case let .boolean(value): try container.encode(value)
    case let .strings(value): try container.encode(value)
    }
  }

  static func typed(_ text: String, locale: Locale = .current) -> WatchFormValue? {
    var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty else { return nil }
    let grouping = locale.groupingSeparator ?? ""
    let decimal = locale.decimalSeparator ?? "."
    if !grouping.isEmpty, value.contains(grouping) {
      value = value.replacingOccurrences(of: grouping, with: "")
    }
    if decimal != "." {
      value = value.replacingOccurrences(of: decimal, with: ".")
    }
    if let number = Double(value), number.isFinite { return .number(number) }
    return .string(text)
  }
}

struct WatchFormOption: Decodable, Equatable, Identifiable {
  var value: String
  var label: String
  var description: String? = nil
  var id: String { value }
}

struct WatchFormCondition: Decodable, Equatable {
  enum Operation: String, Decodable { case eq, neq }
  var key: String
  var op: Operation
  var value: WatchFormValue
}

struct WatchFormField: Decodable, Equatable, Identifiable {
  enum FieldType: String, Decodable {
    case string, number, integer, boolean, multiselect, external
  }

  var key: String
  var type: FieldType
  var title: String?
  var description: String?
  var required: Bool?
  var when: [WatchFormCondition]?
  var format: String?
  var pattern: String?
  var minLength: Int?
  var maxLength: Int?
  var options: [WatchFormOption]?
  var custom: Bool?
  var minimum: Double?
  var maximum: Double?
  var minItems: Int?
  var maxItems: Int?
  var url: URL?
  var defaultValue: WatchFormValue?

  private enum CodingKeys: String, CodingKey {
    case key, type, title, description, required, when, format, pattern
    case minLength, maxLength, options, custom, minimum, maximum, minItems, maxItems, url
    case defaultValue = "default"
  }

  var id: String { key }

  var prompt: String {
    let titled = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if !titled.isEmpty { return titled }
    let described = description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return described.isEmpty ? key : described
  }

  var resolvedOptions: [WatchFormOption] {
    if type == .boolean {
      return [WatchFormOption(value: "true", label: "Yes"), WatchFormOption(value: "false", label: "No")]
    }
    return options ?? []
  }

  func isVisible(answers: [String: WatchFormValue]) -> Bool {
    (when ?? []).allSatisfy { condition in
      guard let answer = answers[condition.key] else { return false }
      let matches: Bool
      if case let .strings(values) = answer, case let .string(expected) = condition.value {
        matches = values.contains(expected)
      } else {
        matches = answer == condition.value
      }
      return condition.op == .neq ? !matches : matches
    }
  }

  func validationError(value: WatchFormValue?) -> String? {
    if type == .external, value != .boolean(true) { return "Complete this step on your iPhone" }
    if required == true, value == nil { return "Required" }
    guard let value else { return nil }
    switch (type, value) {
    case (.string, let .string(text)):
      if required == true, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Required" }
      if let minLength, text.count < minLength { return "Enter at least \(minLength) characters" }
      if let maxLength, text.count > maxLength { return "Enter no more than \(maxLength) characters" }
      if let options, custom != true, !options.contains(where: { $0.value == text }) { return "Choose an option" }
      if let pattern, let regex = try? NSRegularExpression(pattern: pattern),
         regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)) == nil {
        return "Invalid format"
      }
      if format == "email", !text.contains("@") { return "Enter an email address" }
      if format == "uri", URL(string: text)?.scheme == nil { return "Enter a valid link" }
      if format == "date",
         text.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) == nil {
        return "Enter a date as YYYY-MM-DD"
      }
      if format == "date-time", ISO8601DateFormatter().date(from: text) == nil {
        return "Enter a valid date and time"
      }
    case (.number, let .number(number)), (.integer, let .number(number)):
      guard number.isFinite else { return "Enter a number" }
      if let minimum, number < minimum { return "Too small" }
      if let maximum, number > maximum { return "Too large" }
      if type == .integer, number.rounded() != number { return "Enter a whole number" }
    case (.multiselect, let .strings(values)):
      if required == true, values.isEmpty { return "Required" }
      if let minItems, values.count < minItems { return "Choose more options" }
      if let maxItems, values.count > maxItems { return "Choose fewer options" }
    case (.boolean, .boolean):
      break
    default:
      return "Invalid answer"
    }
    return nil
  }
}

struct WatchFormRequest: Decodable, Identifiable, Equatable {
  struct Metadata: Decodable, Equatable {
    var kind: String?
    var message: String?
    var server: String?
  }

  var id: String
  var sessionID: String
  var title: String
  var fields: [WatchFormField]
  var metadata: Metadata?
  var locationDirectory: String?

  private enum CodingKeys: String, CodingKey { case id, sessionID, title, fields, metadata }

  init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(String.self, forKey: .id)
    sessionID = try container.decode(String.self, forKey: .sessionID)
    title = try container.decode(String.self, forKey: .title)
    fields = try container.decode([WatchFormField].self, forKey: .fields)
    if let meta = try? container.decode(Metadata.self, forKey: .metadata) {
      metadata = meta
    } else {
      metadata = nil
    }
    locationDirectory = nil
  }

  var isQuestion: Bool { metadata?.kind == "question" }
  var isGlobal: Bool { sessionID == "global" }
  var hasExternalField: Bool { fields.contains { $0.type == .external } }

  var message: String? {
    let text = metadata?.message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return text.isEmpty ? nil : text
  }

  var defaultAnswers: [String: WatchFormValue] {
    var answers: [String: WatchFormValue] = [:]
    for field in fields {
      if let value = field.defaultValue { answers[field.key] = value }
    }
    return answers
  }

  func activeFields(answers: [String: WatchFormValue]) -> [WatchFormField] {
    var active: [WatchFormField] = []
    var resolved = answers
    for field in fields {
      if field.isVisible(answers: resolved) {
        active.append(field)
      } else {
        resolved[field.key] = nil
      }
    }
    return active
  }

  struct ValidationError: Error, Equatable {
    var message: String
  }

  func validatedAnswer(_ answers: [String: WatchFormValue]) -> Result<[String: WatchFormValue], ValidationError> {
    let active = activeFields(answers: answers)
    for field in active {
      if let error = field.validationError(value: answers[field.key]) {
        return .failure(ValidationError(message: error))
      }
    }
    var cleaned: [String: WatchFormValue] = [:]
    for field in active {
      if let value = answers[field.key] { cleaned[field.key] = value }
    }
    return .success(cleaned)
  }
}

struct WatchPendingRequests: Equatable {
  var permissions: [WatchPermissionRequest] = []
  var forms: [WatchFormRequest] = []
  var isEmpty: Bool { permissions.isEmpty && forms.isEmpty }
}

// MARK: - Shells & jobs

struct WatchShellDTO: Decodable {
  struct Metadata: Decodable {
    var sessionID: String?
  }

  var id: String
  var command: String
  var status: String
  var metadata: Metadata?
}

struct WatchShell: Equatable, Identifiable {
  var id: String
  var command: String
  var status: String
  var sessionID: String?
}

struct WatchJobDTO: Decodable {
  var id: String
  var kind: String?
  var sessionID: String
  var status: String
  var childSessionID: String?
}

struct WatchJob: Equatable, Identifiable {
  var id: String
  var kind: String?
  var sessionID: String
  var status: String
  var childSessionID: String?
  var isRunning: Bool { status == "running" }
}

// MARK: - Misc

struct WatchServerInfoDTO: Decodable {
  var version: String?
  var pid: Int?
}

struct WatchDefaultLocationDTO: Decodable {
  var directory: String
}

struct WatchFormsPayload: Decodable {
  var location: WatchLocationDTO?
  var data: [WatchFormRequest]
}

enum WatchAgentState: Equatable {
  case noSession
  case offline
  case idle
  case working
  case needsInput
}
