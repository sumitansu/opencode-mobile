import SwiftUI
import WatchKit

enum WatchHaptics {
  static func click() { WKInterfaceDevice.current().play(.click) }
  static func selection() { WKInterfaceDevice.current().play(.click) }
  static func success() { WKInterfaceDevice.current().play(.success) }
  static func failure() { WKInterfaceDevice.current().play(.failure) }
}

@main
struct OpenCodeWatchApp: App {
  var body: some Scene {
    WindowGroup {
      RootView()
    }
  }
}

struct RootView: View {
  @StateObject private var model = WatchStore()
  @Environment(\.scenePhase) private var scenePhase

  var body: some View {
    TabView {
      NavigationStack {
        ChatView()
      }
      .tabItem {
        Label("Chat", systemImage: "bubble.left.and.bubble.right.fill")
      }

      NavigationStack {
        RequestsView()
      }
      .tabItem {
        Label("Requests", systemImage: "questionmark.bubble.fill")
      }
      .badge(model.info.pendingCount)

      NavigationStack {
        InfoView()
      }
      .tabItem {
        Label("Info", systemImage: "gauge")
      }

      NavigationStack {
        SessionsView()
      }
      .tabItem {
        Label("Sessions", systemImage: "list.bullet")
      }
    }
    .tabViewStyle(.verticalPage)
    .environmentObject(model)
    .onAppear {
      model.setActive(true)
    }
    .onChange(of: scenePhase) { _, phase in
      model.setActive(phase == .active)
    }
  }
}

// MARK: - Shared pieces

struct ConnectionPromptView: View {
  @EnvironmentObject var model: WatchStore
  @State private var requesting = false

  var body: some View {
    VStack(spacing: 8) {
      Image(systemName: "iphone.radiowaves.left.and.right")
        .font(.title3)
        .foregroundStyle(.orange)
      Text("Connect from iPhone")
        .font(.headline)
      Text(model.phoneReachable ? "Your iPhone is nearby. Open the OpenCode app to send this server." : "Open the OpenCode app on your paired iPhone with a server connected.")
        .font(.caption2)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
      Button {
        requesting = true
        model.requestPhoneCredentials()
        Task {
          try? await Task.sleep(nanoseconds: 700_000_000)
          requesting = false
        }
      } label: {
        HStack(spacing: 4) {
          if requesting { ProgressView() }
          Text(requesting ? "Asking iPhone…" : "Refresh from iPhone")
        }
      }
      .buttonStyle(.borderedProminent)
      .disabled(requesting)
    }
    .padding(.vertical, 4)
  }
}

struct EmptyStateView: View {
  let symbol: String
  let title: String
  let message: String

  var body: some View {
    VStack(spacing: 6) {
      Image(systemName: symbol)
        .font(.title3)
        .foregroundStyle(.secondary)
      Text(title)
        .font(.headline)
        .multilineTextAlignment(.center)
      Text(message)
        .font(.caption2)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
    }
    .padding(.vertical, 4)
  }
}

extension WatchAgentState {
  var title: String {
    switch self {
    case .noSession: "No Session"
    case .offline: "Offline"
    case .idle: "Idle"
    case .working: "Working"
    case .needsInput: "Needs Input"
    }
  }

  var symbol: String {
    switch self {
    case .noSession: "minus.circle"
    case .offline: "wifi.slash"
    case .idle: "checkmark.circle"
    case .working: "waveform"
    case .needsInput: "questionmark.circle.fill"
    }
  }

  var color: Color {
    switch self {
    case .noSession: .gray
    case .offline: .orange
    case .idle: .green
    case .working: .blue
    case .needsInput: .orange
    }
  }
}

struct StatusBadge: View {
  let state: WatchAgentState

  var body: some View {
    HStack(spacing: 3) {
      Image(systemName: state.symbol)
      Text(state.title)
    }
    .font(.caption2)
    .foregroundStyle(state.color)
  }
}

struct InfoMetricRow: View {
  let symbol: String
  let title: String
  let value: String
  var caption: String? = nil
  var tint: Color = .gray

  var body: some View {
    HStack(alignment: .top, spacing: 8) {
      Image(systemName: symbol)
        .font(.caption)
        .foregroundStyle(tint)
        .frame(width: 18)
      VStack(alignment: .leading, spacing: 1) {
        Text(title)
          .font(.caption2)
          .foregroundStyle(.secondary)
        Text(value)
          .font(.footnote)
          .fontWeight(.semibold)
          .lineLimit(2)
        if let caption, !caption.isEmpty {
          Text(caption)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(2)
        }
      }
      Spacer(minLength: 0)
    }
    .padding(8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 12).fill(Color.gray.opacity(0.16)))
  }
}
