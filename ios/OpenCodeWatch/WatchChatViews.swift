import SwiftUI

struct ChatView: View {
  @EnvironmentObject var model: WatchStore
  @State private var actionError: String?

  var body: some View {
    Group {
      if model.server == nil {
        ConnectionPromptView()
      } else if let session = model.activeSession {
        chat(session: session)
      } else if model.activeSessionID != nil, model.info.state == .offline {
        VStack(spacing: 8) {
          EmptyStateView(
            symbol: "wifi.slash",
            title: "Offline",
            message: model.connectionError ?? "Couldn’t reach the OpenCode server."
          )
          Button("Refresh") {
            Task { await model.refresh(full: true) }
          }
          .buttonStyle(.bordered)
        }
      } else {
        noSession
      }
    }
    .navigationTitle("Chat")
  }

  private var noSession: some View {
    ScrollView {
      VStack(spacing: 8) {
        EmptyStateView(
          symbol: "bubble.left.and.bubble.right",
          title: "No Session",
          message: "Pick a session in Sessions, or start a new one."
        )
        Button {
          Task {
            actionError = await model.createNewSession()
          }
        } label: {
          HStack(spacing: 4) {
            if model.isCreatingSession { ProgressView() }
            Text(model.isCreatingSession ? "Creating…" : "New Session")
          }
        }
        .buttonStyle(.borderedProminent)
        .disabled(model.isCreatingSession)
        if let actionError {
          Text(actionError)
            .font(.caption2)
            .foregroundStyle(.red)
            .multilineTextAlignment(.center)
        }
        Button("Refresh from iPhone") {
          model.requestPhoneCredentials()
        }
        .buttonStyle(.bordered)
      }
    }
  }

  private func chat(session: WatchSession) -> some View {
    VStack(spacing: 6) {
      header(session: session)
      ScrollViewReader { proxy in
        ScrollView {
          VStack(alignment: .leading, spacing: 7) {
            if model.rows.isEmpty {
              Text("No messages yet")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 8)
            }
            ForEach(model.rows) { row in
              ChatRowView(row: row)
            }
            Color.clear
              .frame(height: 1)
              .id("bottom")
          }
          .padding(.horizontal, 2)
        }
        .onAppear {
          proxy.scrollTo("bottom", anchor: .bottom)
        }
        .onChange(of: model.transcriptRevision) { _, _ in
          withAnimation(.easeOut(duration: 0.2)) {
            proxy.scrollTo("bottom", anchor: .bottom)
          }
        }
      }
      NavigationLink {
        ComposerView()
      } label: {
        Label("Reply", systemImage: "mic.fill")
          .frame(maxWidth: .infinity)
      }
      .buttonStyle(.borderedProminent)
    }
  }

  private func header(session: WatchSession) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        Text(session.title)
          .font(.footnote)
          .fontWeight(.semibold)
          .lineLimit(1)
        Spacer(minLength: 0)
        StatusBadge(state: model.info.state)
      }
      if let connectionError = model.connectionError {
        HStack(spacing: 4) {
          Image(systemName: "wifi.slash")
            .font(.caption2)
          Text(connectionError)
            .font(.caption2)
            .lineLimit(2)
          Spacer(minLength: 0)
          Button("Retry") {
            Task { await model.refresh(full: true) }
          }
          .buttonStyle(.bordered)
          .font(.caption2)
        }
        .foregroundStyle(.orange)
      }
      if model.info.isWorking || model.info.pendingCount > 0 {
        HStack(spacing: 6) {
          if model.info.isWorking {
            Button("Stop") {
              Task {
                actionError = await model.interruptActiveSession()
              }
            }
            .buttonStyle(.bordered)
            .tint(.red)
            .font(.caption2)
          }
          if model.info.pendingCount > 0 {
            Text("\(model.info.pendingCount) pending request\(model.info.pendingCount == 1 ? "" : "s")")
              .font(.caption2)
              .foregroundStyle(.orange)
          }
        }
      }
      if let actionError {
        Text(actionError)
          .font(.caption2)
          .foregroundStyle(.red)
      }
    }
    .padding(.horizontal, 2)
  }
}

struct ChatRowView: View {
  let row: WatchChatRow

  var body: some View {
    switch row {
    case let .message(_, role, text):
      VStack(alignment: .leading, spacing: 3) {
        Text(role == .user ? "You" : "OpenCode")
          .font(.caption2)
          .fontWeight(.semibold)
          .foregroundStyle(role == .user ? Color.accentColor : Color.gray)
        Text(text)
          .font(.footnote)
          .fixedSize(horizontal: false, vertical: true)
      }
      .padding(8)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        RoundedRectangle(cornerRadius: 12)
          .fill(role == .user ? Color.accentColor.opacity(0.22) : Color.gray.opacity(0.16))
      )
    case let .tool(_, name, status, detail):
      HStack(alignment: .top, spacing: 5) {
        Image(systemName: toolSymbol(status: status))
          .font(.caption2)
          .foregroundStyle(toolColor(status: status))
        VStack(alignment: .leading, spacing: 1) {
          Text(name)
            .font(.caption2)
            .fontWeight(.semibold)
            .lineLimit(1)
          if let detail, !detail.isEmpty {
            Text(detail)
              .font(.caption2)
              .foregroundStyle(.secondary)
              .lineLimit(2)
          }
          Text(status)
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        Spacer(minLength: 0)
      }
      .padding(6)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(RoundedRectangle(cornerRadius: 10).fill(Color.gray.opacity(0.10)))
    case let .notice(_, text):
      Text(text)
        .font(.caption2)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    case let .error(_, text):
      HStack(alignment: .top, spacing: 4) {
        Image(systemName: "exclamationmark.triangle.fill")
          .font(.caption2)
          .foregroundStyle(.red)
        Text(text)
          .font(.caption2)
          .foregroundStyle(.red)
          .fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private func toolSymbol(status: String) -> String {
    switch status {
    case "completed", "done": return "checkmark.circle.fill"
    case "error", "failed": return "exclamationmark.circle.fill"
    case "running", "pending": return "clock.fill"
    default: return "wrench.and.screwdriver.fill"
    }
  }

  private func toolColor(status: String) -> Color {
    switch status {
    case "completed", "done": return .green
    case "error", "failed": return .red
    default: return .gray
    }
  }
}

struct ComposerView: View {
  @EnvironmentObject var model: WatchStore
  @Environment(\.dismiss) private var dismiss
  @State private var text = ""
  @State private var errorMessage: String?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 9) {
        if let session = model.activeSession {
          Text(session.title)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        TextField("Reply", text: $text)
          .font(.footnote)
        Text("Type, or tap Dictate for Apple’s system dictation.")
          .font(.caption2)
          .foregroundStyle(.secondary)
        TextFieldLink(prompt: Text("Dictate a reply")) {
          Label("Dictate", systemImage: "mic.fill")
            .frame(maxWidth: .infinity)
        } onSubmit: { dictated in
          let trimmed = dictated.trimmingCharacters(in: .whitespacesAndNewlines)
          guard !trimmed.isEmpty else { return }
          if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            text = trimmed
          } else {
            text += " \(trimmed)"
          }
        }
        .buttonStyle(.bordered)
        if let errorMessage {
          Text(errorMessage)
            .font(.caption2)
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
        }
        Button {
          send()
        } label: {
          HStack(spacing: 4) {
            if model.isSending { ProgressView() }
            Text(model.isSending ? "Sending…" : "Send")
          }
          .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.isSending)
      }
      .padding(.horizontal, 2)
    }
    .navigationTitle("Reply")
  }

  private func send() {
    let value = text
    errorMessage = nil
    Task {
      if let error = await model.sendReply(value) {
        errorMessage = error
      } else {
        text = ""
        dismiss()
      }
    }
  }
}
