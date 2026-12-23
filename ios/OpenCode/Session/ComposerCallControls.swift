import SwiftUI

/// How long a press on the run's Stop may last. A thumb or palm resting on
/// the bottom corner while the phone is held stays down far longer than a
/// tap; its release must do nothing.
nonisolated enum ComposerCallPress {
  /// A press released within this is a tap. Past it the release does
  /// nothing, however far the finger drifted.
  static let tapWindow: TimeInterval = 0.35

  /// Whether a press that began at `began` and was released at `released`
  /// was a tap. A release with no touch-down seen (hardware keyboard,
  /// assistive activation) counts as one.
  static func isTap(began: Date?, released: Date) -> Bool {
    guard let began else { return true }
    return released.timeIntervalSince(began) < tapWindow
  }
}

/// Notes when each press touched down. A reference, so the gesture writes it
/// without redrawing the button.
@MainActor
private final class PressStart {
  var date: Date?
  /// Result of a touch release, kept briefly so the Button action for that release
  /// still sees it even if the gesture ends first; a later hardware-keyboard
  /// activation ignores it and counts as a tap.
  private var release: (wasTap: Bool, at: Date)?

  func pressBegan(at now: Date = .now) {
    date = now
    release = nil
  }

  /// Notes that the touch ended or was cancelled, so its stale touch-down date
  /// cannot swallow a later hardware-keyboard activation.
  func pressEnded(at now: Date = .now) {
    guard let began = date else { return }
    date = nil
    release = (ComposerCallPress.isTap(began: began, released: now), now)
  }

  /// Whether the press that just released was a tap; clears it for the next.
  func releasedAsTap(at now: Date = .now) -> Bool {
    defer {
      date = nil
      release = nil
    }
    if let release, now.timeIntervalSince(release.at) < 0.05 {
      return release.wasTap
    }
    return ComposerCallPress.isTap(began: date, released: now)
  }
}

/// Times each press from touch-down. The long press never fails on movement
/// (`maximumDistance: .infinity`) or completes (`minimumDuration: .infinity`),
/// so a thumb that drifts while resting is still timed from when it landed;
/// it only reports the touch-down. A zero-distance drag reports when the touch
/// ends, including when it slides off the button and cancels.
private struct PressTiming: ViewModifier {
  let start: PressStart

  func body(content: Content) -> some View {
    content
      .simultaneousGesture(
        LongPressGesture(minimumDuration: .infinity, maximumDistance: .infinity)
          .onChanged { _ in start.pressBegan() }
      )
      .simultaneousGesture(
        DragGesture(minimumDistance: 0)
          .onEnded { _ in start.pressEnded() }
      )
  }
}

/// The run's Stop. Only a tap stops the run: a press held past
/// `ComposerCallPress.tapWindow` (a resting thumb, drifting or not) does
/// nothing on release. Its state lives and dies with the view, which leaves
/// whenever the control changes. Assistive activation always stops.
struct ComposerStopButton<Label: View>: View {
  let onStop: () -> Void
  @ViewBuilder let label: Label
  @State private var start = PressStart()

  var body: some View {
    Button {
      if start.releasedAsTap() { onStop() }
    } label: {
      label
    }
    .modifier(PressTiming(start: start))
    .accessibilityAction { onStop() }
  }
}
