import SwiftUI

struct RequestsView: View {
  @EnvironmentObject var model: WatchStore

  var body: some View {
    Group {
      if model.server == nil {
        ConnectionPromptView()
      } else if model.permissions.isEmpty && model.forms.isEmpty {
        ScrollView {
          VStack(spacing: 8) {
            EmptyStateView(
              symbol: model.info.state == .needsInput ? "questionmark.bubble" : "checkmark.circle",
              title: "No Pending Requests",
              message: stateMessage
            )
            if model.info.isWorking {
              Button("Stop") {
                Task { _ = await model.interruptActiveSession() }
              }
              .buttonStyle(.bordered)
              .tint(.red)
            }
            Button("Refresh") {
              Task { await model.refresh(full: true) }
            }
            .buttonStyle(.bordered)
          }
          .padding(.horizontal, 2)
        }
      } else {
        List {
          if !model.permissions.isEmpty {
            Section("Permissions") {
              ForEach(model.permissions) { request in
                NavigationLink {
                  PermissionRequestView(request: request)
                } label: {
                  RequestSummaryRow(
                    symbol: "lock.shield.fill",
                    title: request.action,
                    subtitle: request.resources.first ?? "Approval needed",
                    tint: .orange
                  )
                }
              }
            }
          }
          if !model.forms.isEmpty {
            Section("Questions & Forms") {
              ForEach(model.forms) { form in
                NavigationLink {
                  FormRequestView(form: form)
                } label: {
                  RequestSummaryRow(
                    symbol: form.isQuestion ? "questionmark.bubble.fill" : "list.bullet.rectangle.fill",
                    title: form.title,
                    subtitle: form.isQuestion ? "Question" : "\(form.fields.count) field\(form.fields.count == 1 ? "" : "s")",
                    tint: .blue
                  )
                }
              }
            }
          }
        }
      }
    }
    .navigationTitle("Requests")
  }

  private var stateMessage: String {
    switch model.info.state {
    case .working: "The agent is working."
    case .needsInput: "Waiting for your input."
    case .idle: "The agent is idle."
    case .offline: "Couldn’t reach the server."
    case .noSession: "No session selected."
    }
  }
}

struct RequestSummaryRow: View {
  let symbol: String
  let title: String
  let subtitle: String
  let tint: Color

  var body: some View {
    HStack(alignment: .top, spacing: 6) {
      Image(systemName: symbol)
        .font(.caption)
        .foregroundStyle(tint)
        .frame(width: 18)
      VStack(alignment: .leading, spacing: 1) {
        Text(title)
          .font(.footnote)
          .fontWeight(.semibold)
          .lineLimit(2)
        Text(subtitle)
          .font(.caption2)
          .foregroundStyle(.secondary)
          .lineLimit(2)
      }
      Spacer(minLength: 0)
    }
    .padding(.vertical, 2)
  }
}

struct PermissionRequestView: View {
  @EnvironmentObject var model: WatchStore
  @Environment(\.dismiss) private var dismiss
  let request: WatchPermissionRequest

  @State private var submitting = false
  @State private var errorMessage: String?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 9) {
        Text("Needs Your Input")
          .font(.caption2)
          .foregroundStyle(.orange)
        Text(request.action)
          .font(.headline)
        if !request.resources.isEmpty {
          VStack(alignment: .leading, spacing: 2) {
            Text("Resources")
              .font(.caption2)
              .foregroundStyle(.secondary)
            ForEach(request.resources, id: \.self) { resource in
              Text(resource)
                .font(.caption2)
                .lineLimit(2)
            }
          }
        }
        if let errorMessage {
          Text(errorMessage)
            .font(.caption2)
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
        }
        if submitting {
          HStack(spacing: 4) {
            ProgressView()
            Text("Sending…").font(.caption2).foregroundStyle(.secondary)
          }
        }
        Button("Allow Once") {
          submit("once")
        }
        .buttonStyle(.borderedProminent)
        .tint(.green)
        .disabled(submitting)

        Button("Always Allow") {
          submit("always")
        }
        .buttonStyle(.bordered)
        .tint(.green)
        .disabled(submitting)

        Button("Deny") {
          submit("reject")
        }
        .buttonStyle(.bordered)
        .tint(.red)
        .disabled(submitting)
      }
      .padding(.horizontal, 2)
    }
    .navigationTitle("Permission")
  }

  private func submit(_ decision: String) {
    guard !submitting else { return }
    submitting = true
    errorMessage = nil
    Task {
      let error = await model.replyPermission(request, decision: decision)
      submitting = false
      if let error {
        errorMessage = error
      } else {
        dismiss()
      }
    }
  }
}

struct FormRequestView: View {
  @EnvironmentObject var model: WatchStore
  @Environment(\.dismiss) private var dismiss
  let form: WatchFormRequest

  @State private var answers: [String: WatchFormValue] = [:]
  @State private var customText: [String: String] = [:]
  @State private var errorMessage: String?
  @State private var submitting = false
  @State private var loadedDefaults = false

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 9) {
        if let message = form.message, message != form.title {
          Text(message)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        if form.hasExternalField {
          HStack(alignment: .top, spacing: 5) {
            Image(systemName: "iphone")
              .font(.caption2)
            Text("Finish the external step, mark it completed, then submit.")
              .font(.caption2)
              .fixedSize(horizontal: false, vertical: true)
          }
          .foregroundStyle(.orange)
        }
        ForEach(form.activeFields(answers: answers)) { field in
          FormFieldView(
            field: field,
            value: Binding(
              get: { answers[field.key] },
              set: { newValue in
                answers[field.key] = newValue
                errorMessage = nil
              }
            ),
            customText: Binding(
              get: { customText[field.key] ?? "" },
              set: { customText[field.key] = $0 }
            )
          )
        }
        if let errorMessage {
          Text(errorMessage)
            .font(.caption2)
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
        }
        Button {
          submit()
        } label: {
          HStack(spacing: 4) {
            if submitting { ProgressView() }
            Text(submitting ? "Sending…" : "Submit")
          }
          .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .disabled(submitting)
        Button(role: .destructive) {
          dismissForm()
        } label: {
          Text("Dismiss Request")
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .disabled(submitting)
      }
      .padding(.horizontal, 2)
    }
    .navigationTitle(form.isQuestion ? "Question" : "Request")
    .onAppear {
      guard !loadedDefaults else { return }
      loadedDefaults = true
      answers = form.defaultAnswers
      for (key, value) in answers where customText[key] == nil {
        customText[key] = textValue(value)
      }
    }
  }

  private func textValue(_ value: WatchFormValue) -> String {
    switch value {
    case let .string(text): return text
    case let .number(number): return String(format: "%.15g", number)
    case .boolean, .strings: return ""
    }
  }

  private func submit() {
    guard !submitting else { return }
    switch form.validatedAnswer(answers) {
    case let .failure(error):
      errorMessage = error.message
      WatchHaptics.failure()
    case let .success(clean):
      submitting = true
      errorMessage = nil
      Task {
        let error = await model.replyForm(form, answer: clean)
        submitting = false
        if let error {
          errorMessage = error
        } else {
          dismiss()
        }
      }
    }
  }

  private func dismissForm() {
    guard !submitting else { return }
    submitting = true
    errorMessage = nil
    Task {
      let error = await model.cancelForm(form)
      submitting = false
      if let error {
        errorMessage = error
      } else {
        dismiss()
      }
    }
  }
}

struct FormFieldView: View {
  let field: WatchFormField
  @Binding var value: WatchFormValue?
  @Binding var customText: String

  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(alignment: .firstTextBaseline, spacing: 2) {
        Text(field.prompt)
          .font(.caption)
          .fontWeight(.semibold)
          .fixedSize(horizontal: false, vertical: true)
        if field.required == true {
          Text("*")
            .font(.caption)
            .foregroundStyle(.red)
        }
      }
      if let description = field.description?.trimmedNonEmpty, description != field.prompt {
        Text(description)
          .font(.caption2)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      switch field.type {
      case .boolean:
        optionButtons(field.resolvedOptions)
      case .string, .multiselect:
        let options = field.resolvedOptions
        if !options.isEmpty {
          optionButtons(options)
        }
        if options.isEmpty || field.custom == true {
          textEntry(placeholder: options.isEmpty ? "Type an answer" : "Other")
        }
      case .number, .integer:
        textEntry(placeholder: field.type == .integer ? "Whole number" : "Number")
      case .external:
        VStack(alignment: .leading, spacing: 5) {
          if let url = field.url {
            Link(destination: url) {
              Label("Open Link", systemImage: "arrow.up.right.square")
                .font(.caption)
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            }
            .buttonStyle(.bordered)
          }
          Button {
            value = .boolean(true)
          } label: {
            HStack(spacing: 5) {
              Image(systemName: isExternalDone ? "checkmark.circle.fill" : "circle")
                .font(.caption)
              Text("Completed on iPhone")
                .font(.caption)
              Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
          }
          .buttonStyle(.bordered)
        }
      }
    }
    .padding(8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 12).fill(Color.gray.opacity(0.14)))
  }

  private func optionButtons(_ options: [WatchFormOption]) -> some View {
    VStack(spacing: 4) {
      ForEach(options) { option in
        Button {
          pick(option)
        } label: {
          HStack(spacing: 5) {
            Text(option.label.isEmpty ? option.value : option.label)
              .font(.caption)
              .lineLimit(2)
              .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if isSelected(option) {
              Image(systemName: "checkmark.circle.fill")
                .font(.caption)
            }
          }
          .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
        }
        .buttonStyle(.bordered)
        .tint(isSelected(option) ? Color.accentColor : Color.gray)
      }
    }
  }

  private func textEntry(placeholder: String) -> some View {
    TextField(placeholder, text: Binding(
      get: { bindingText },
      set: { newText in
        customText = newText
        switch field.type {
        case .string:
          value = newText.trimmedNonEmpty.map { .string($0) }
        case .multiselect:
          let known = Set((field.options ?? []).map(\.value))
          var current = Set<String>()
          if case let .strings(values) = value {
            current.formUnion(values.filter(known.contains))
          }
          if let custom = newText.trimmedNonEmpty {
            current.insert(custom)
          }
          value = current.isEmpty ? nil : .strings(Array(current))
        case .number, .integer:
          if let parsed = WatchFormValue.typed(newText), case .number = parsed {
            value = parsed
          } else {
            value = nil
          }
        default:
          value = newText.trimmedNonEmpty.map { .string($0) }
        }
      }
    ))
    .font(.caption)
  }

  private var isExternalDone: Bool {
    if case .boolean(true) = value { return true }
    return false
  }

  private var bindingText: String {
    if !customText.isEmpty { return customText }
    switch value {
    case let .string(text):
      if let options = field.options, options.contains(where: { $0.value == text }) {
        return ""
      }
      return text
    case let .number(number):
      return String(format: "%.15g", number)
    default:
      return ""
    }
  }

  private func pick(_ option: WatchFormOption) {
    switch field.type {
    case .boolean:
      value = .boolean(option.value == "true")
    case .multiselect:
      var current: [String] = {
        if case let .strings(values) = value { return values }
        return []
      }()
      if let index = current.firstIndex(of: option.value) {
        current.remove(at: index)
      } else {
        current.append(option.value)
      }
      value = current.isEmpty ? nil : .strings(current)
    default:
      customText = ""
      value = option.value.isEmpty ? nil : .string(option.value)
    }
  }

  private func isSelected(_ option: WatchFormOption) -> Bool {
    switch value {
    case let .string(text):
      return text == option.value
    case let .strings(values):
      return values.contains(option.value)
    case let .boolean(flag):
      return String(flag) == option.value
    default:
      return false
    }
  }
}
