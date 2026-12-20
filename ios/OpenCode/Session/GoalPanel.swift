import ComposableArchitecture
import SwiftUI
import UIKit

/// The goal capsule's bounds, so the panel can grow out of it.
private struct GoalActivityAnchorKey: PreferenceKey {
  static let defaultValue: Anchor<CGRect>? = nil
  static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
    value = value ?? nextValue()
  }
}

extension View {
  /// Marks the goal capsule the goal panel anchors to.
  func goalActivityAnchor() -> some View {
    anchorPreference(key: GoalActivityAnchorKey.self, value: .bounds) { $0 }
  }

  /// The goal capsule and its panel above the composer.
  /// `isCovered`: another panel grown out of the composer stands over the
  /// capsule's place, so it hides like the pills.
  func goalPresentation(
    store: StoreOf<SessionFeature>, isPresented: Binding<Bool>, isCovered: Bool = false,
    transcript: SessionScrollEdgeBridge? = nil, sideMargin: CGFloat = 0,
    onToggle: @escaping () -> Void = {}
  ) -> some View {
    modifier(GoalPresentation(
      store: store, isPresented: isPresented, isCovered: isCovered,
      transcript: transcript, sideMargin: sideMargin, onToggle: onToggle
    ))
  }
}

extension OpenCodeGoal.Status {
  /// The capsule and panel header’s status words.
  var capsuleLabel: String {
    switch self {
    case .active: "Following goal"
    case .paused: "Goal paused"
    case .complete: "Goal reached"
    }
  }
}

/// The goal capsule's place in the composer pill row: its size, invisible.
/// The capsule itself is drawn, and tapped, in the presentation's glass
/// container above, beside background work's.
struct GoalCapsuleSpace: View {
  let status: OpenCodeGoal.Status

  var body: some View {
    GoalCapsuleLabel(status: status) { Color.clear.frame(height: 18) }
      .padding(.vertical, BackgroundWorkMotion.capsuleInset)
      .hidden()
      .accessibilityHidden(true)
  }
}

/// The capsule's glyph and status, laid out like background work's.
struct GoalCapsuleLabel<Leading: View>: View {
  let status: OpenCodeGoal.Status
  @ViewBuilder let leading: Leading

  var body: some View {
    HStack(spacing: ComposerTunables.pillGlyphGap.value) {
      leading
        .frame(width: 18)
        .accessibilityHidden(true)
      Text(status.capsuleLabel)
        .font(.subheadline.weight(.medium))
        .lineLimit(1)
        .fixedSize()
        .offset(y: BackgroundWorkTunables.countNudge.value)
    }
    .padding(.leading, BackgroundWorkTunables.glyphLeading.value)
    .padding(.trailing, ComposerTunables.pillTrailing.value)
    .frame(minHeight: 34)
  }
}

private struct GoalPresentation: ViewModifier {
  @Bindable var store: StoreOf<SessionFeature>
  @Binding var isPresented: Bool
  let isCovered: Bool
  let transcript: SessionScrollEdgeBridge?
  /// The composer column's side margin; the panel spans its width, not the
  /// goal capsule's, so a preceding pill never squeezes it.
  let sideMargin: CGFloat
  /// Before the capsule toggles the panel (the composer gives up focus).
  let onToggle: () -> Void

  init(
    store: StoreOf<SessionFeature>, isPresented: Binding<Bool>, isCovered: Bool,
    transcript: SessionScrollEdgeBridge?, sideMargin: CGFloat, onToggle: @escaping () -> Void
  ) {
    _store = Bindable(store)
    _isPresented = isPresented
    self.isCovered = isCovered
    self.transcript = transcript
    self.sideMargin = sideMargin
    self.onToggle = onToggle
    // A session that opens on a goal shows its capsule at once.
    _capsuleShown = State(initialValue: store.goal != nil)
    _capsuleMounted = State(initialValue: store.goal != nil)
    BackgroundWorkTunables.register()
  }

  @State private var stage = BackgroundWorkStage.closed
  /// Landed open: accessibility meets the panel.
  @State private var settled = false
  /// The panel's height, measured while the capsule shows, so opening lays
  /// the panel out at its real height at once.
  @State private var contentHeight: CGFloat?
  @State private var retained = Retained()
  /// The session whose goal the glass shows.
  @State private var glassSession: String?
  /// Each open, close, or reset starts a new motion; a superseded one's
  /// completion must not settle or close the glass mid-flight.
  @State private var motion = 0
  @State private var dragController = BackgroundWorkDragController()
  @GestureState private var isGestureActive = false
  @State private var scrollOffset = BackgroundWorkScrollOffset()
  @State private var capsuleShown = false
  @State private var capsuleMounted = false
  /// UIKit draws the session: false under a pushed subagent or web page,
  /// behind Catch Up's card or under Settings, so the glyph holds still.
  @State private var isDrawn = true
  @Namespace private var glassNamespace
  @Environment(\.accessibilityReduceMotion) private var reducedMotion
  @Environment(\.colorScheme) private var colorScheme

  /// What the glass last showed. When the goal clears, the capsule leaves at
  /// once; the panel closes over what it had.
  final class Retained {
    nonisolated deinit {}
    var capsule: CGRect?
    var goal: OpenCodeGoal?
  }

  func body(content: Content) -> some View {
    let currentDrag = dragController.drag
    let liveGoal = store.goal
    let hasGoal = liveGoal != nil
    let goalSignature = [liveGoal?.objective, liveGoal?.reason ?? "", liveGoal?.status.rawValue ?? ""]
    content
      .overlayPreferenceValue(GoalActivityAnchorKey.self) { anchor in
        GeometryReader { proxy in
          surface(live: anchor.map { proxy[$0] }, liveGoal: liveGoal, hasGoal: hasGoal, drag: currentDrag, in: proxy)
        }
      }
      .onChange(of: isPresented) { _, presented in
        if presented {
          guard stage != .panel else { return }
          open()
        } else if stage == .panel {
          close()
        }
      }
      .onChange(of: hasGoal) { _, hasGoal in
        if hasGoal {
          // A goal returning mid-fade starts a capsule at rest.
          motion += 1
          if !isPresented {
            stage = .closed
            dragController.reset()
          }
          capsuleMounted = true
          withAnimation(Motion.microIn.animation(reduceMotion: reducedMotion)) { capsuleShown = true }
        } else if isPresented {
          // The binding's change closes it.
          isPresented = false
        } else if stage != .closed {
          close()
        } else {
          dismissCapsule()
        }
      }
      // Opening taps, closing is quiet, like the attachment menu.
      .haptic(.tap, trigger: isPresented) { _, open in open }
      // The goal changed while the panel is closed: measure the new height once.
      .onChange(of: goalSignature) { _, _ in
        if !isPresented, contentHeight != nil { contentHeight = nil }
      }
      .onChange(of: store.session?.id) { _, _ in reset() }
      .onChange(of: store.taskIdentity) { _, _ in reset() }
      .onChange(of: store.voice != nil) { _, inCall in
        if inCall { isPresented = false }
      }
      .onChange(of: isCovered) { _, covered in
        if covered {
          dragController.reset()
          if isPresented {
            isPresented = false
          } else if stage != .closed {
            close()
          }
        } else if store.goal != nil {
          capsuleShown = true
        }
      }
      .onChange(of: store.isCovered) { _, covered in
        if covered { settleClosedImmediately() }
      }
      .onChange(of: isDrawn) { _, drawn in
        if !drawn, isPresented || stage != .closed || dragController.drag.isDragging {
          settleClosedImmediately()
        }
      }
      .onDisappear {
        settleClosedImmediately()
      }
      .onChange(of: isGestureActive) { _, active in
        if !active, dragController.drag.isDragging, stage == .panel {
          finishDrag(velocity: 0)
        }
      }
  }

  /// The capsule's frame, or while the panel is up or closing, where it last was.
  private func capsule(_ live: CGRect?) -> CGRect? {
    if let live { retained.capsule = live }
    return live ?? (stage == .closed && !capsuleMounted ? nil : retained.capsule)
  }

  private func shownGoal(_ live: OpenCodeGoal?) -> OpenCodeGoal? {
    if let live { retained.goal = live; return live }
    return stage == .closed && !capsuleMounted ? nil : retained.goal
  }

  @ViewBuilder
  private func surface(live: CGRect?, liveGoal: OpenCodeGoal?, hasGoal: Bool, drag: BackgroundWorkDrag, in proxy: GeometryProxy) -> some View {
    let capsule = capsule(live)
    let goal = shownGoal(liveGoal)
    let isPanel = stage == .panel
    if capsule != nil || capsuleMounted {
      ZStack(alignment: .topLeading) {
        Color.black.opacity(colorScheme == .dark ? 0.32 : 0.1)
          .opacity(isPanel ? 1 : 0)
          .animation(Motion.dim.animation(isPanel ? .enter : .exit, reduceMotion: reducedMotion), value: isPanel)
          .ignoresSafeArea()
          .contentShape(.rect)
          .onTapGesture { isPresented = false }
          .allowsHitTesting(isPanel && isPresented)
          .accessibilityHidden(true)
        OpenCodeGlassContainer {
          ZStack(alignment: .topLeading) {
            if let capsule, let goal {
              glass(capsule: capsule, live: live != nil, goal: goal, hasGoal: hasGoal, isPanel: isPanel, drag: drag, in: proxy)
            }
          }
          .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
        // Like the pills it grows from, it hides under a panel grown out of
        // the composer.
        .hiddenUnderComposerPanel(isCovered)
      }
      .frame(width: proxy.size.width, height: proxy.size.height)
      // The probe is only a visibility observer; it must never take touches
      // meant for the header, transcript or composer below the overlay.
      .background { DrawnProbe { isDrawn = $0 }.allowsHitTesting(false) }
    }
  }

  @ViewBuilder
  private func glass(capsule: CGRect, live: Bool, goal: OpenCodeGoal, hasGoal: Bool, isPanel: Bool, drag: BackgroundWorkDrag, in proxy: GeometryProxy) -> some View {
    let pill = capsule.insetBy(dx: 0, dy: BackgroundWorkMotion.capsuleInset)
    let maxHeight = max(160, pill.maxY - proxy.safeAreaInsets.top - 72)
    let height = max(pill.height, min(contentHeight ?? GoalPanelContent.estimatedHeight(goal), maxHeight))
    // Rooted on the capsule and spanning the composer's column: the goal
    // pill can sit right of background work, so its own x is not the column's.
    let panel = GoalPanelLayout.panelFrame(
      pill: pill, height: height, containerWidth: proxy.size.width, sideMargin: sideMargin
    )
    ZStack(alignment: .topLeading) {
      if isPanel {
        panelGlass(goal: goal, panel: panel, pill: pill, maxHeight: maxHeight, drag: drag)
      }
    }
    .allowsHitTesting(isPanel && isPresented)
    if !isPanel, capsuleShown {
      capsuleButton(capsule: capsule, status: goal.status, hasGoal: hasGoal, in: proxy)
    }
    if !isPanel, live, contentHeight == nil {
      GoalPanelContent(
        goal: goal, maxHeight: maxHeight, isLive: false, isScrollable: false,
        onContentHeight: measured, onCommand: { _ in }, isSending: false
      )
      .frame(width: panel.width)
      .fixedSize(horizontal: false, vertical: true)
      .hidden()
      .allowsHitTesting(false)
      .accessibilityHidden(true)
    }
  }

  private func capsuleButton(capsule: CGRect, status: OpenCodeGoal.Status, hasGoal: Bool, in proxy: GeometryProxy) -> some View {
    let summary = status.capsuleLabel
    let height = max(0, capsule.height - 2 * BackgroundWorkMotion.capsuleInset)
    let shape = RoundedRectangle(cornerRadius: GlassGeometry.radius(BackgroundWorkMotion.panelRadius, height: height), style: .continuous)
    let room = max(capsule.width, proxy.size.width - capsule.minX)
    return Button {
      onToggle()
      isPresented.toggle()
    } label: {
      GoalCapsuleLabel(status: status) {
        GoalGlyph(status: status, size: 18, isPaused: !isDrawn || isCovered)
          .offset(y: BackgroundWorkTunables.orbGlyphNudgeY.value)
      }
      .frame(height: height)
      .clipShape(shape)
      .openCodeGlass(in: shape, interactive: true)
      .openCodeGlassID("goal", in: glassNamespace)
      .openCodeGlassTransition(reducedMotion || !hasGoal ? .materialize : .matchedGeometry)
      .padding(.vertical, BackgroundWorkMotion.capsuleInset)
      .openCodeTapTarget(accessibility: false)
    }
    .buttonStyle(.plain)
    .openCodeAccessibilityTarget()
    .modifier(CapsuleDragsTranscript(bridge: transcript))
    .accessibilityIdentifier("goal-capsule")
    .accessibilityLabel(summary)
    .accessibilityValue("Collapsed")
    .accessibilityHint("Shows the goal")
    .animation(Motion.layout.animation(reduceMotion: reducedMotion), value: status)
    .frame(width: room, height: capsule.height, alignment: .leading)
    .position(x: capsule.minX + room / 2, y: capsule.midY)
  }

  private func panelGlass(goal: OpenCodeGoal, panel: CGRect, pill: CGRect, maxHeight: CGFloat, drag: BackgroundWorkDrag) -> some View {
    let (placed, scale) = drag.placed(panel: panel, pill: pill, reduceMotion: reducedMotion)
    let shape = RoundedRectangle(cornerRadius: GlassGeometry.radius(BackgroundWorkMotion.panelRadius, height: placed.height), style: .continuous)
    let isScrollable = (contentHeight ?? 0) > maxHeight + 0.5
    let gesture = DragGesture(minimumDistance: 6, coordinateSpace: .global)
      .updating($isGestureActive) { _, active, _ in
        active = true
      }
      .onChanged { value in
        dragController.update(
          translation: value.translation.height,
          velocity: value.velocity.height,
          scrollOffset: scrollOffset.value,
          isScrollable: isScrollable
        )
      }
      .onEnded { value in
        let (placedNow, _) = dragController.drag.placed(panel: panel, pill: pill, reduceMotion: reducedMotion)
        finishDrag(velocity: value.velocity.height, remainingDistance: max(40, pill.minY - placedNow.minY))
      }
    return GoalPanelContent(
      goal: goal, maxHeight: maxHeight, isLive: isDrawn, isScrollable: isScrollable,
      onScrollOffset: { scrollOffset.value = $0 },
      onContentHeight: measured,
      onCommand: { command in
        guard !dragController.drag.isDragging else { return }
        store.send(.goalCommandTapped(command))
      },
      isSending: store.isSendingGoalCommand
    )
    .frame(width: panel.width, height: panel.height, alignment: .bottom)
    .scaleEffect(scale, anchor: .topLeading)
    .frame(width: placed.width, height: placed.height, alignment: .topLeading)
    .clipShape(shape)
    .openCodeGlass(in: shape)
    .openCodeGlassID("goal", in: glassNamespace)
    .openCodeGlassTransition(reducedMotion || store.goal == nil || isCovered ? .materialize : .matchedGeometry)
    .contentShape(shape)
    .highPriorityGesture(gesture, including: isScrollable ? .subviews : .all)
    .simultaneousGesture(gesture, including: isScrollable ? .all : .subviews)
    .accessibilityElement(children: .contain)
    .accessibilityAddTraits(settled ? .isModal : [])
    .accessibilityAction(.escape) { isPresented = false }
    .accessibilityIdentifier(settled ? "goal-panel" : "")
    .accessibilityHidden(!settled || isCovered)
    .position(x: placed.midX, y: placed.midY)
  }

  private func finishDrag(velocity: CGFloat, remainingDistance: CGFloat? = nil) {
    dragController.end(velocity: velocity) { releaseVelocity in
      let remaining = remainingDistance ?? max(40, (contentHeight ?? 180) - dragController.drag.offset)
      close(releaseVelocity: releaseVelocity, remainingDistance: remaining)
      isPresented = false
    }
  }

  /// The panel's height. Open, a change (status, objective, reason) moves
  /// the panel's top on the glass's spring.
  private func measured(_ height: CGFloat) {
    guard height != contentHeight else { return }
    if stage == .panel {
      withAnimation(Motion.layout.animation(height > (contentHeight ?? 0) ? .enter : .exit, reduceMotion: reducedMotion)) { contentHeight = height }
    } else {
      contentHeight = height
    }
  }

  /// The capsule's glass becomes the panel's: the stage flips inside one
  /// animation and the container morphs the shape. Mid-close, it turns back.
  private func open() {
    glassSession = store.session?.id
    motion += 1
    let current = motion
    settled = false
    scrollOffset.value = 0
    dragController.reset()
    withAnimation(BackgroundWorkMotion.morph(opening: true, reduceMotion: reducedMotion), completionCriteria: .logicallyComplete) {
      stage = .panel
    } completion: {
      guard current == motion, isPresented, stage == .panel else { return }
      settled = true
    }
  }

  /// The drawer swaps sessions in place: nothing of the last session's
  /// glass, mid-morph or measured, carries over to the next.
  private func settleClosedImmediately() {
    let wasClosingUnderPanel = stage != .closed && isCovered
    motion += 1
    dragController.reset()
    scrollOffset.value = 0
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction) {
      isPresented = false
      stage = .closed
      settled = false
      capsuleShown = !wasClosingUnderPanel && store.goal != nil
      capsuleMounted = store.goal != nil
    }
  }

  private func reset() {
    contentHeight = nil
    settleClosedImmediately()
    retained = Retained()
    glassSession = nil
  }

  /// The goal cleared with the capsule at rest: its glass dematerializes in
  /// the container, which leaves once it has.
  private func dismissCapsule() {
    motion += 1
    let current = motion
    withAnimation(Motion.microOut.animation(reduceMotion: reducedMotion), completionCriteria: .removed) {
      capsuleShown = false
    } completion: {
      guard current == motion, store.goal == nil else { return }
      capsuleMounted = false
    }
  }

  /// The panel's glass morphs back into the capsule's on the spring it
  /// opened on. Without a capsule to land in, it leaves where it is.
  private func close(releaseVelocity: CGFloat = 0, remainingDistance: CGFloat = 180) {
    guard stage != .closed else { return }
    // Opening a screen swaps the session before the close begins.
    guard store.session?.id == glassSession else { return reset() }
    dragController.stopReturn()
    settled = false
    motion += 1
    let current = motion
    guard store.goal != nil else {
      withAnimation(Motion.microOut.animation(reduceMotion: reducedMotion), completionCriteria: .logicallyComplete) {
        stage = .capsule
        capsuleShown = false
      } completion: {
        guard current == motion, !isPresented, stage == .capsule else { return }
        stage = .closed
        dragController.reset()
        if store.goal == nil { capsuleMounted = false }
      }
      return
    }
    let animation = BackgroundWorkMotion.closeAnimation(
      releaseVelocity: releaseVelocity,
      remainingDistance: remainingDistance,
      reduceMotion: reducedMotion
    )
    withAnimation(animation, completionCriteria: .logicallyComplete) {
      stage = .capsule
      if isCovered { capsuleShown = false }
    } completion: {
      guard current == motion, !isPresented, stage == .capsule else { return }
      stage = .closed
      dragController.reset()
      if !isCovered, store.goal != nil { capsuleShown = true }
    }
  }
}

/// The panel's place: the composer column's leading edge and width, whatever
/// pill position the goal capsule has in the pill row.
enum GoalPanelLayout {
  static func columnLeading(containerWidth: CGFloat, sideMargin: CGFloat) -> CGFloat {
    let padded = max(0, containerWidth - 2 * sideMargin)
    let columnWidth = min(padded, TranscriptMetrics.readableColumnWidth)
    return (containerWidth - columnWidth) / 2
  }

  static func panelFrame(pill: CGRect, height: CGFloat, containerWidth: CGFloat, sideMargin: CGFloat) -> CGRect {
    let leading = columnLeading(containerWidth: containerWidth, sideMargin: sideMargin)
    return CGRect(
      x: leading, y: pill.maxY - height,
      width: max(pill.width, containerWidth - 2 * leading), height: height
    )
  }
}

/// The goal as a row like the other panels': its glyph, where it stands and
/// its controls, over the objective and why. `GoalPresentation` supplies its
/// surface and place.
struct GoalPanelContent: View {
  let goal: OpenCodeGoal
  let maxHeight: CGFloat
  var isLive = true
  var isScrollable = false
  var onScrollOffset: (CGFloat) -> Void = { _ in }
  let onContentHeight: (CGFloat) -> Void
  let onCommand: (GoalCommand) -> Void
  var isSending = false
  @State private var scrollOffset: CGFloat = 0

  /// Before the first measurement: header, objective, optional reason, padding.
  static func estimatedHeight(_ goal: OpenCodeGoal) -> CGFloat {
    let hasReason = goal.reason?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    return 48 + 24 + (hasReason ? 20 : 0) + 24
  }

  var body: some View {
    if !isLive && !isScrollable {
      content
        .openCodeOnGeometryChange(for: CGFloat.self) { $0.size.height } action: { onContentHeight($0) }
    } else {
      ScrollView {
        content
          .offset(y: scrollOffset)
          .openCodeOnGeometryChange(for: CGFloat.self) { $0.size.height } action: { onContentHeight($0) }
      }
      .scrollDisabled(!isScrollable)
      .scrollBounceBehavior(.basedOnSize)
      .openCodeOnScrollGeometryChange(for: CGFloat.self) {
        $0.contentOffset.y + $0.contentInsets.top
      } action: { _, offset in
        let topOffset = min(0, offset)
        if scrollOffset != topOffset { scrollOffset = topOffset }
        if isLive { onScrollOffset(offset) }
      }
    }
  }

  private var content: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 12) {
        GoalGlyph(status: goal.status, isPaused: !isLive)
          .frame(width: 20)
          .accessibilityHidden(true)
        Text(goal.status.capsuleLabel)
          .font(.subheadline.weight(.medium))
          .lineLimit(1)
          .frame(maxWidth: .infinity, alignment: .leading)
        controls
      }
      .padding(.leading, 20)
      .padding(.trailing, 8)
      .frame(minHeight: 48)

      VStack(alignment: .leading, spacing: 6) {
        Text(goal.objective)
          .font(.subheadline)
          .fixedSize(horizontal: false, vertical: true)
        if let reason = goal.reason?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty {
          Text(reason)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .padding(.leading, 52)
      .padding(.trailing, 20)
      .padding(.bottom, 12)
    }
  }

  private var controls: some View {
    HStack(spacing: 0) {
      if goal.status == .active {
        button("Pause", symbol: "pause.fill", identifier: "goal-pause") { onCommand(.pause) }
      } else if goal.status == .paused {
        button("Resume", symbol: "play.fill", identifier: "goal-resume") { onCommand(.resume) }
      }
      let clearLabel = goal.status == .complete ? "Dismiss" : "Clear"
      button(clearLabel, symbol: "xmark", identifier: "goal-clear") { onCommand(.clear) }
    }
  }

  private func button(_ label: String, symbol: String, identifier: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.body)
        .foregroundStyle(.secondary)
        .opacity(isSending ? 0.4 : 1)
        .openCodeTapTarget()
    }
    .buttonStyle(.plain)
    .disabled(isSending)
    .accessibilityLabel(label)
    .accessibilityIdentifier(identifier)
  }
}
