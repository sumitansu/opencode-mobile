import ComposableArchitecture
import Sharing
import SwiftUI

/// Resolves the theme colours for the composer's command popups, the same way
/// Settings resolves them, and paints the matched canvas and tint.
private struct ThemedPickerSheet<Content: View>: View {
  @Shared(.appTheme) private var appTheme = .system
  @Shared(.appearanceColorScheme) private var appearanceColorScheme = .system
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.colorSchemeContrast) private var contrast
  let content: (SettingsThemeSurface) -> Content

  init(@ViewBuilder content: @escaping (SettingsThemeSurface) -> Content) {
    self.content = content
  }

  var body: some View {
    let isDark = switch appearanceColorScheme {
    case .system: colorScheme == .dark
    case .light: false
    case .dark: true
    }
    let surface = SettingsThemeSurface(
      theme: appTheme, isDark: isDark, highContrast: contrast == .increased
    )
    content(surface)
      .background(surface.groupedCanvas.ignoresSafeArea())
      .tint(surface.accent)
  }
}

/// The `/cd` popup: browse the server's folders from its default folder, with
/// back/forward history and Select to move the session there.
struct DirectoryPickerSheet: View {
  @Bindable var store: StoreOf<SessionFeature>

  var body: some View {
    ThemedPickerSheet { surface in
      if let browser = store.scope(state: \.folderBrowser, action: \.folderBrowser.presented) {
        DirectoryPickerContent(store: store, browser: browser, surface: surface)
      } else {
        Color.clear
      }
    }
    .presentationDetents([.medium, .large])
  }
}

private struct DirectoryPickerContent: View {
  let store: StoreOf<SessionFeature>
  let browser: StoreOf<FolderBrowserFeature>
  let surface: SettingsThemeSurface

  var body: some View {
    let route = browser.state.currentRoute ?? FolderBrowserFeature.Route(path: nil)
    let directory = browser.state.directory(route)
    VStack(spacing: 0) {
      topBar(route: route, directory: directory)
      Rectangle()
        .fill(surface.border)
        .frame(height: 0.5)
      if let error = store.directoryMoveError {
        errorBanner(error)
      }
      folderList(route: route, directory: directory)
    }
    .task(id: route) { browser.send(.folderAppeared(route)) }
  }

  private func topBar(route: FolderBrowserFeature.Route, directory: String?) -> some View {
    ZStack {
      VStack(spacing: 1) {
        Text(directory.map(FolderBrowserFeature.name(of:)) ?? "Folder")
          .font(.headline)
          .foregroundStyle(surface.primaryText)
          .lineLimit(1)
        if let directory {
          Text(directory)
            .font(.caption)
            .foregroundStyle(surface.secondaryText)
            .lineLimit(1)
            .truncationMode(.head)
        }
      }
      .padding(.horizontal, 96)
      .accessibilityElement(children: .combine)
      .accessibilityLabel("Path")
      .accessibilityValue(directory ?? "")

      HStack(spacing: 6) {
        historyButton(
          systemName: "chevron.left", label: "Back",
          enabled: browser.state.canGoBack
        ) { browser.send(.backTapped) }
        historyButton(
          systemName: "chevron.right", label: "Forward",
          enabled: browser.state.canGoForward
        ) { browser.send(.forwardTapped) }
        Spacer()
        selectButton(route: route, directory: directory)
      }
    }
    .padding(.top, 12)
    .padding(.horizontal, 12)
    .frame(minHeight: 56)
  }

  private func historyButton(
    systemName: String,
    label: String,
    enabled: Bool,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Image(systemName: systemName)
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(enabled ? surface.primaryText : surface.tertiaryText)
        .frame(width: 32, height: 32)
        .openCodeGlass(in: .circle, interactive: enabled)
        .openCodeTapTarget()
    }
    .buttonStyle(.plain)
    .disabled(!enabled)
    .accessibilityLabel(label)
  }

  private func selectButton(route: FolderBrowserFeature.Route, directory: String?) -> some View {
    let canSelect = browser.state.canSelect(route) && !store.isMovingDirectory
    return Button {
      browser.send(.selectTapped(route))
    } label: {
      Group {
        if store.isMovingDirectory {
          ProgressView()
            .controlSize(.small)
        } else {
          Text("Select")
            .font(.subheadline.weight(.semibold))
        }
      }
      .foregroundStyle(canSelect ? ThemePalette.sendButtonForeground : surface.secondaryText)
      .padding(.horizontal, 14)
      .frame(minWidth: 64, minHeight: 32)
      .background {
        Capsule().fill(canSelect ? surface.accent : surface.groupedCard)
      }
      .openCodeTapTarget()
    }
    .buttonStyle(.plain)
    .disabled(!canSelect)
    .accessibilityLabel("Select Folder")
    .accessibilityValue(directory ?? "")
  }

  private func errorBanner(_ message: String) -> some View {
    Text(message)
      .font(.footnote)
      .foregroundStyle(.red)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 16)
      .padding(.vertical, 8)
      .background(surface.groupedCard)
  }

  @ViewBuilder
  private func folderList(route: FolderBrowserFeature.Route, directory: String?) -> some View {
    switch browser.state.listings[route] {
    case nil, .loading?:
      VStack {
        Spacer()
        ProgressView()
          .tint(surface.accent)
        Spacer()
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    case let .failed(message)?:
      ContentUnavailableView {
        Label("Couldn’t Open Folder", systemImage: "exclamationmark.triangle")
      } description: {
        Text(message)
      } actions: {
        Button("Try Again") { browser.send(.retryTapped(route)) }
      }
      .foregroundStyle(surface.primaryText)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    case let .loaded(listing)?:
      if listing.folders.isEmpty {
        ContentUnavailableView("No Folders", systemImage: "folder")
          .foregroundStyle(surface.primaryText)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(listing.folders, id: \.self) { folder in
              Button {
                browser.send(.folderOpened(folder))
              } label: {
                HStack(spacing: 10) {
                  Image(systemName: "folder.fill")
                    .foregroundStyle(surface.accent)
                  Text(FolderBrowserFeature.name(of: folder))
                    .foregroundStyle(surface.primaryText)
                    .lineLimit(1)
                  Spacer(minLength: 8)
                  Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(surface.tertiaryText)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .contentShape(.rect)
              }
              .buttonStyle(.plain)
              Rectangle()
                .fill(surface.border)
                .frame(height: 0.5)
                .padding(.leading, 46)
            }
          }
        }
      }
    }
  }
}

/// The `/thinking` and `/effort` popup: the current model's reasoning levels.
struct LevelPickerSheet: View {
  @Bindable var store: StoreOf<SessionFeature>

  var body: some View {
    ThemedPickerSheet { surface in
      VStack(spacing: 0) {
        topBar(surface)
        Rectangle()
          .fill(surface.border)
          .frame(height: 0.5)
        levels(surface)
      }
    }
    .presentationDetents([.medium, .large])
  }

  private func topBar(_ surface: SettingsThemeSurface) -> some View {
    ZStack {
      VStack(spacing: 1) {
        Text("Thinking Level")
          .font(.headline)
          .foregroundStyle(surface.primaryText)
        Text(store.currentModelName)
          .font(.caption)
          .foregroundStyle(surface.secondaryText)
          .lineLimit(1)
          .truncationMode(.middle)
      }
      .padding(.horizontal, 76)
      .accessibilityElement(children: .combine)

      HStack {
        Spacer()
        Button("Done") { store.activePicker = nil }
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(surface.accent)
          .padding(.horizontal, 12)
          .frame(minHeight: 32)
          .openCodeGlass(in: .capsule, interactive: true)
          .openCodeTapTarget()
          .buttonStyle(.plain)
      }
    }
    .padding(.top, 12)
    .padding(.horizontal, 12)
    .frame(minHeight: 56)
  }

  @ViewBuilder
  private func levels(_ surface: SettingsThemeSurface) -> some View {
    if let model = store.currentModelInfo {
      let scale = ModelLevelScale(variants: model.variants)
      if scale.isAdjustable {
        let current = store.currentLevel.flatMap { scale.levels.contains($0) ? $0 : nil }
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(Array(scale.levels.enumerated()), id: \.offset) { _, level in
              let selected = level == current
              Button {
                store.send(.modelRowLevelChanged(model, level))
                store.activePicker = nil
              } label: {
                HStack {
                  Text(ModelLevelScale.label(level))
                    .foregroundStyle(surface.primaryText)
                  Spacer()
                  if selected {
                    Image(systemName: "checkmark")
                      .font(.subheadline.weight(.semibold))
                      .foregroundStyle(surface.accent)
                  }
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .contentShape(.rect)
              }
              .buttonStyle(.plain)
              .accessibilityAddTraits(selected ? .isSelected : [])
              Rectangle()
                .fill(surface.border)
                .frame(height: 0.5)
                .padding(.leading, 16)
            }
          }
        }
      } else {
        ContentUnavailableView(
          "No Thinking Levels",
          systemImage: "brain",
          description: Text("This model doesn’t offer adjustable reasoning levels.")
        )
        .foregroundStyle(surface.primaryText)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    } else {
      ContentUnavailableView(
        "No Model",
        systemImage: "brain",
        description: Text("Choose a model to see its thinking levels.")
      )
      .foregroundStyle(surface.primaryText)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }
}

/// The `/btw` popup: a quick side answer, kept out of the conversation.
struct BtwAnswerSheet: View {
  @Bindable var store: StoreOf<SessionFeature>

  var body: some View {
    ThemedPickerSheet { surface in
      VStack(spacing: 0) {
        topBar(surface, canClose: store.btw?.isFinished == true)
        Rectangle()
          .fill(surface.border)
          .frame(height: 0.5)
        content(surface)
      }
    }
    .presentationDetents([.medium, .large])
    .interactiveDismissDisabled(true)
  }

  private func topBar(_ surface: SettingsThemeSurface, canClose: Bool) -> some View {
    ZStack {
      Text("By the way")
        .font(.headline)
        .foregroundStyle(surface.primaryText)

      HStack {
        Spacer()
        Button("Close") { store.send(.btwDismissed) }
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(canClose ? surface.accent : surface.tertiaryText)
          .padding(.horizontal, 12)
          .frame(minHeight: 32)
          .openCodeGlass(in: .capsule, interactive: canClose)
          .openCodeTapTarget()
          .buttonStyle(.plain)
          .disabled(!canClose)
      }
    }
    .padding(.top, 12)
    .padding(.horizontal, 12)
    .frame(minHeight: 56)
  }

  @ViewBuilder
  private func content(_ surface: SettingsThemeSurface) -> some View {
    if let btw = store.btw {
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          Text(btw.question)
            .font(.subheadline)
            .foregroundStyle(surface.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
          if btw.isLoading {
            HStack(spacing: 10) {
              ProgressView()
                .tint(surface.accent)
              Text("Thinking…")
                .font(.subheadline)
                .foregroundStyle(surface.secondaryText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
          } else if let answer = btw.answer, !answer.isEmpty {
            MarkdownBlocksView(
              blocks: OpenCodeMarkdownBlock.blocks(from: answer),
              server: store.server,
              directory: store.session?.directory
            )
          } else if let error = btw.error {
            Label(error, systemImage: "exclamationmark.triangle")
              .font(.subheadline)
              .foregroundStyle(.red)
          }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    } else {
      Spacer()
    }
  }
}
