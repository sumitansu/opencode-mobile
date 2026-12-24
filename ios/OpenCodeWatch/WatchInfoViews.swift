import SwiftUI

struct InfoView: View {
  @EnvironmentObject var model: WatchStore
  @State private var actionError: String?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 8) {
        if model.server == nil {
          ConnectionPromptView()
        } else if let session = model.activeSession {
          header(session: session)
          if let error = model.connectionError {
            HStack(alignment: .top, spacing: 4) {
              Image(systemName: "wifi.exclamationmark")
                .font(.caption2)
              Text(error)
                .font(.caption2)
                .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(.orange)
          }
          InfoMetricRow(
            symbol: model.info.state.symbol,
            title: "Agent State",
            value: model.info.state.title,
            caption: stateCaption,
            tint: model.info.state.color
          )
          InfoMetricRow(
            symbol: "person.2.fill",
            title: "Subagents",
            value: subagentValue,
            caption: subagentCaption,
            tint: .purple
          )
          InfoMetricRow(
            symbol: "terminal.fill",
            title: "Background Shells",
            value: "\(model.info.shellsRunning) running",
            tint: .teal
          )
          InfoMetricRow(
            symbol: "gearshape.2.fill",
            title: "Running Jobs",
            value: "\(model.info.jobsRunning) running",
            tint: .indigo
          )
          contextRow
          InfoMetricRow(
            symbol: "cpu",
            title: "Model",
            value: model.currentModel?.shortName ?? model.info.currentModelName ?? "—",
            caption: model.currentModel?.providerTitle,
            tint: .blue
          )
          InfoMetricRow(
            symbol: "questionmark.bubble.fill",
            title: "Pending Requests",
            value: model.info.pendingCount == 0 ? "None" : "\(model.info.pendingCount) waiting",
            tint: model.info.pendingCount > 0 ? .orange : .gray
          )
          if let cost = model.info.cost {
            InfoMetricRow(
              symbol: "dollarsign.circle.fill",
              title: "Session Cost",
              value: String(format: "$%.2f", cost),
              tint: .green
            )
          }
          if let actionError {
            Text(actionError)
              .font(.caption2)
              .foregroundStyle(.red)
          }
          if model.info.isWorking || model.info.state == .working {
            Button {
              Task { actionError = await model.interruptActiveSession() }
            } label: {
              Label(model.isInterrupting ? "Stopping…" : "Stop Run", systemImage: "stop.circle")
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(.red)
            .disabled(model.isInterrupting)
          }
          NavigationLink {
            ModelPickerView()
          } label: {
            HStack(spacing: 6) {
              Image(systemName: "cpu")
              Text("Change Model")
                .font(.footnote)
              Spacer(minLength: 0)
              Image(systemName: "chevron.right")
                .font(.caption2)
            }
            .frame(maxWidth: .infinity)
          }
          .buttonStyle(.bordered)
          Button {
            Task { await model.refresh(full: true) }
          } label: {
            Label("Refresh", systemImage: "arrow.clockwise")
              .frame(maxWidth: .infinity)
          }
          .buttonStyle(.bordered)
          if let refreshed = model.lastRefreshed {
            Text("Updated \(refreshed.formatted(date: .omitted, time: .shortened))")
              .font(.caption2)
              .foregroundStyle(.secondary)
          }
        } else {
          EmptyStateView(
            symbol: "gauge",
            title: model.info.state == .offline ? "Offline" : "No Session",
            message: model.connectionError ?? "Pick a session in Sessions, or start a new one."
          )
          Button {
            Task { actionError = await model.createNewSession() }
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
          }
          Button("Refresh") {
            Task { await model.refresh(full: true) }
          }
          .buttonStyle(.bordered)
        }
      }
      .padding(.horizontal, 2)
    }
    .navigationTitle("Info")
  }

  private func header(session: WatchSession) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(session.title)
        .font(.headline)
        .lineLimit(2)
      HStack(spacing: 4) {
        StatusBadge(state: model.info.state)
        if model.info.pendingCount > 0 {
          Text("· \(model.info.pendingCount) pending")
            .font(.caption2)
            .foregroundStyle(.orange)
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var stateCaption: String {
    if let session = model.activeSession, let agent = session.agent, !agent.isEmpty {
      return "Agent: \(agent)"
    }
    return model.info.isWorking ? "A run is in progress" : "Waiting for the next message"
  }

  private var subagentValue: String {
    if model.info.subagentsTotal == 0 { return "None" }
    return "\(model.info.subagentsTotal) subagent\(model.info.subagentsTotal == 1 ? "" : "s")"
  }

  private var subagentCaption: String {
    guard model.info.subagentsTotal > 0 else { return "No child sessions" }
    return "\(model.info.subagentsRunning) running"
  }

  @ViewBuilder private var contextRow: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(alignment: .top, spacing: 8) {
        Image(systemName: "gauge.with.dots.needle.67percent")
          .font(.caption)
          .foregroundStyle(contextColor)
          .frame(width: 18)
        VStack(alignment: .leading, spacing: 1) {
          Text("Context Window")
            .font(.caption2)
            .foregroundStyle(.secondary)
          Text(contextValue)
            .font(.footnote)
            .fontWeight(.semibold)
          if let percent = model.info.contextPercent {
            Text("\(Int((percent * 100).rounded()))% filled")
              .font(.caption2)
              .foregroundStyle(.secondary)
          }
        }
        Spacer(minLength: 0)
      }
      if let percent = model.info.contextPercent {
        ProgressView(value: min(1, max(0, percent)))
          .tint(contextColor)
      }
    }
    .padding(8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 12).fill(Color.gray.opacity(0.16)))
  }

  private var contextValue: String {
    guard let tokens = model.info.contextTokens else { return "No recent reply" }
    if let limit = model.info.contextLimit {
      return "\(tokens.formatted()) / \(limit.formatted()) tokens"
    }
    return "\(tokens.formatted()) tokens"
  }

  private var contextColor: Color {
    guard let percent = model.info.contextPercent else { return .gray }
    if percent >= 0.85 { return .red }
    if percent >= 0.6 { return .yellow }
    return .green
  }
}

struct SessionsView: View {
  @EnvironmentObject var model: WatchStore
  @State private var errorMessage: String?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 8) {
        if model.server == nil {
          ConnectionPromptView()
        } else {
          if let errorMessage {
            Text(errorMessage)
              .font(.caption2)
              .foregroundStyle(.red)
              .fixedSize(horizontal: false, vertical: true)
          }
          Button {
            createSession()
          } label: {
            HStack(spacing: 5) {
              if model.isCreatingSession {
                ProgressView()
              } else {
                Image(systemName: "plus.circle.fill")
              }
              Text(model.isCreatingSession ? "Creating…" : "New Session")
                .font(.footnote)
              Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 38)
          }
          .buttonStyle(.borderedProminent)
          .disabled(model.isCreatingSession)

          NavigationLink {
            ModelPickerView()
          } label: {
            HStack(spacing: 6) {
              Image(systemName: "cpu")
                .font(.caption)
              VStack(alignment: .leading, spacing: 1) {
                Text("Model")
                  .font(.caption2)
                  .foregroundStyle(.secondary)
                Text(model.currentModel?.shortName ?? model.info.currentModelName ?? "Choose a Model")
                  .font(.footnote)
                  .lineLimit(1)
              }
              Spacer(minLength: 0)
              Image(systemName: "chevron.right")
                .font(.caption2)
            }
            .frame(maxWidth: .infinity, minHeight: 38)
          }
          .buttonStyle(.bordered)

          if let session = model.activeSession {
            Text("Active: \(session.title)")
              .font(.caption2)
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }

          HStack {
            Text("Sessions")
              .font(.caption2)
              .fontWeight(.semibold)
              .foregroundStyle(.secondary)
            Spacer()
            Button {
              Task { await model.refresh(full: true) }
            } label: {
              Image(systemName: "arrow.clockwise")
                .font(.caption2)
                .frame(minWidth: 32, minHeight: 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Refresh sessions")
          }

          if model.sessions.isEmpty {
            Text("No sessions yet")
              .font(.caption)
              .foregroundStyle(.secondary)
              .frame(maxWidth: .infinity, alignment: .center)
              .padding(.vertical, 4)
          } else {
            ForEach(model.sessions) { session in
              SessionRowView(
                session: session,
                isCurrent: session.id == model.activeSessionID,
                isWorking: model.activeSessionIDs.contains(session.id)
              ) {
                errorMessage = nil
                model.switchSession(session.id)
              }
            }
          }

          if let error = model.connectionError {
            Text(error)
              .font(.caption2)
              .foregroundStyle(.orange)
          }
          Text(model.phoneReachable ? "iPhone reachable" : "iPhone not reachable")
            .font(.caption2)
            .foregroundStyle(.secondary)
          Button("Refresh from iPhone") {
            model.requestPhoneCredentials()
          }
          .buttonStyle(.bordered)
        }
      }
      .padding(.horizontal, 2)
    }
    .navigationTitle("Sessions")
  }

  private func createSession() {
    errorMessage = nil
    Task {
      errorMessage = await model.createNewSession()
    }
  }
}

struct SessionRowView: View {
  let session: WatchSession
  let isCurrent: Bool
  let isWorking: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 6) {
        VStack(alignment: .leading, spacing: 1) {
          Text(session.title)
            .font(.footnote)
            .lineLimit(2)
            .multilineTextAlignment(.leading)
          if isCurrent || isWorking {
            Text(isWorking ? "Working" : "Current")
              .font(.caption2)
              .foregroundStyle(isWorking ? Color.blue : Color.gray)
          }
        }
        Spacer(minLength: 0)
        if isWorking {
          Image(systemName: "waveform")
            .font(.caption2)
            .foregroundStyle(.blue)
        }
        if isCurrent {
          Image(systemName: "checkmark.circle.fill")
            .font(.caption)
            .foregroundStyle(Color.accentColor)
        }
      }
      .padding(.vertical, 3)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .buttonStyle(.bordered)
  }
}

struct ModelPickerView: View {
  @EnvironmentObject var model: WatchStore
  @Environment(\.dismiss) private var dismiss
  @State private var errorMessage: String?
  @State private var requested = false

  var body: some View {
    Group {
      if model.activeSessionID == nil && model.activeSession == nil {
        VStack(spacing: 8) {
          EmptyStateView(
            symbol: "cpu",
            title: "No Session",
            message: "Start a session first, then choose its model."
          )
          Button {
            createAndLoad()
          } label: {
            HStack(spacing: 4) {
              if model.isCreatingSession { ProgressView() }
              Text(model.isCreatingSession ? "Creating…" : "New Session")
            }
          }
          .buttonStyle(.borderedProminent)
          .disabled(model.isCreatingSession)
          if let errorMessage {
            Text(errorMessage)
              .font(.caption2)
              .foregroundStyle(.red)
          }
        }
      } else if model.modelsLoading && model.models.isEmpty {
        VStack(spacing: 8) {
          ProgressView()
          Text("Loading models…")
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
      } else if let error = model.modelError, model.models.isEmpty {
        VStack(spacing: 8) {
          Image(systemName: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange)
          Text(error)
            .font(.caption2)
            .multilineTextAlignment(.center)
          Button("Try Again") {
            Task { await model.loadModelsIfNeeded(force: true) }
          }
          .buttonStyle(.bordered)
        }
      } else if model.models.isEmpty {
        VStack(spacing: 8) {
          Text("No Models Available")
            .font(.headline)
          Button("Refresh") {
            Task { await model.loadModelsIfNeeded(force: true) }
          }
          .buttonStyle(.bordered)
        }
      } else {
        ScrollView {
          VStack(alignment: .leading, spacing: 6) {
            if let error = model.modelError {
              Text(error)
                .font(.caption2)
                .foregroundStyle(.red)
            }
            if let errorMessage {
              Text(errorMessage)
                .font(.caption2)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
            }
            if model.isSwitchingModel {
              HStack(spacing: 4) {
                ProgressView()
                Text("Switching…")
                  .font(.caption2)
                  .foregroundStyle(.secondary)
              }
            }
            ForEach(model.models) { item in
              Button {
                choose(item)
              } label: {
                HStack(spacing: 6) {
                  VStack(alignment: .leading, spacing: 1) {
                    Text(item.shortName)
                      .font(.footnote)
                      .lineLimit(2)
                      .multilineTextAlignment(.leading)
                    Text(item.detail)
                      .font(.caption2)
                      .foregroundStyle(.secondary)
                      .lineLimit(1)
                  }
                  Spacer(minLength: 0)
                  if isCurrent(item) {
                    Image(systemName: "checkmark.circle.fill")
                      .font(.caption)
                      .foregroundStyle(Color.accentColor)
                  }
                }
                .padding(.vertical, 3)
                .frame(maxWidth: .infinity, alignment: .leading)
              }
              .buttonStyle(.bordered)
              .disabled(model.isSwitchingModel)
            }
          }
          .padding(.horizontal, 2)
        }
      }
    }
    .navigationTitle("Model")
    .onAppear {
      guard !requested else { return }
      requested = true
      Task { await model.loadModelsIfNeeded(force: false) }
    }
  }

  private func isCurrent(_ item: WatchModel) -> Bool {
    item.matches(model.activeSession?.model ?? model.info.currentModelRef)
  }

  private func choose(_ item: WatchModel) {
    guard !model.isSwitchingModel else { return }
    errorMessage = nil
    Task {
      let error = await model.switchModel(item)
      if let error {
        errorMessage = error
      } else {
        dismiss()
      }
    }
  }

  private func createAndLoad() {
    errorMessage = nil
    Task {
      if let error = await model.createNewSession() {
        errorMessage = error
      } else {
        await model.loadModelsIfNeeded(force: true)
      }
    }
  }
}
