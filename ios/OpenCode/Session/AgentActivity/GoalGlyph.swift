import Foundation
import SwiftUI

// The goal glyph's engine: the desktop's goal mark on the orb's 7-wide LED disc.
//
// Following, a ring and a centre dot stand while a pulse travels out from the centre. Paused, the
// centre gives way to pause bars. Reached, the ring brightens, the disc flashes and cools into a
// check; then nothing moves. Each dot follows its target through a phosphor, so one state fades
// into the next.

nonisolated final class GoalTargetGlyph {
  enum State { case following, paused, reached }

  var state: State
  var reduceMotion: Bool

  private var age = 0.0
  private var glow = 0.0
  private var light: [Double] = []
  private var weights = [Double](repeating: 0, count: ActivityAccent.allCases.count)
  private var snaps = true
  private var settled = false

  init(state: State, reduceMotion: Bool = false) {
    self.state = state
    self.reduceMotion = reduceMotion
    set(state, immediate: true)
  }

  /** Nothing moves until the state changes: stepping on draws the same field. */
  var isResting: Bool { settled && (reduceMotion || (state != .following && age >= Self.arrived)) }

  /** [immediate] shows the state as it stands, past its arrival. */
  func set(_ state: State, immediate: Bool = false) {
    self.state = state
    let now = immediate || reduceMotion
    age = now && state != .following ? Self.arrived : 0
    if now { snaps = true }
    settled = false
  }

  func step(_ dt: Double) {
    age += dt
  }

  /** The LED field for [cells], through each dot's phosphor. */
  func fill(cells: [GyroCell], dt: Double = 1.0 / 60) -> GyroField {
    let t = age
    var pulse = 0.0
    var radius = 0.0
    var settle = 0.0
    var flash = 0.0
    let glowTarget: Double
    switch state {
    case .following:
      if !reduceMotion {
        let p = t.truncatingRemainder(dividingBy: Self.period) / Self.period
        radius = p * 3.8
        pulse = pow(1 - p, 0.7)
      }
      glowTarget = 0.35 + 0.2 * pulse
    case .paused:
      settle = Gyro.sstep(0.0, 0.35, t)
      glowTarget = mix(0.4, 0.16, settle)
    case .reached:
      flash = Gyro.sstep(0.25, 0.45, t) * (1 - Gyro.sstep(0.5, 1.3, t))
      settle = Gyro.sstep(0.4, 1.0, t)
      glowTarget = mix(0.45, 0.3, settle) + 0.4 * flash
    }

    let snap = snaps || reduceMotion || light.count != cells.count
    snaps = false
    if light.count != cells.count { light = [Double](repeating: 0, count: cells.count) }
    var unsettled = 0.0

    let accent: ActivityAccent
    switch state {
    case .following: accent = .blue
    case .paused: accent = .orange
    case .reached: accent = .green
    }
    var shown = [ActivityAccent: Double]()
    for (index, a) in ActivityAccent.allCases.enumerated() {
      let target = (a == accent) ? 1.0 : 0.0
      weights[index] = follow(weights[index], target, dt, snap)
      unsettled = max(unsettled, abs(target - weights[index]))
      if weights[index] > 1e-3 { shown[a] = weights[index] }
    }
    glow = follow(glow, glowTarget, dt, snap)
    unsettled = max(unsettled, abs(glowTarget - glow))

    var dots = [GyroField.Dot]()
    for (i, cell) in cells.enumerated() {
      let x = cell.column - 3
      let y = cell.row - 3
      let d = sqrt(Double(x * x + y * y))
      let rim = (d >= Self.rim) ? 0.42 : 0.03
      let target: Double
      switch state {
      case .following:
        if x == 0 && y == 0 {
          target = 1.0
        } else {
          target = max(rim, 0.85 * pulse * Gyro.gauss(d - radius, 0.5))
        }
      case .paused:
        if isPauseBar(x, y) {
          target = mix(0.3, 0.92, settle)
        } else {
          target = rim * mix(1.0, 0.8, settle)
        }
      case .reached:
        let before = (d >= Self.rim) ? 0.9 : 0.2
        let after = isCheck(x, y) ? 1.0 : rim
        target = max(mix(before, after, settle), 0.55 * flash)
      }
      light[i] = follow(light[i], target, dt, snap)
      unsettled = max(unsettled, abs(target - light[i]))
      dots.append(GyroField.Dot(light: light[i], fresh: 1.0, accent: 1 - flash, size: cell.size))
    }
    settled = unsettled < 0.001
    return GyroField(dots: dots, glow: glow, weights: shown, heat: flash)
  }

  /** A phosphor: quick to light, slower to fade. */
  private func follow(_ value: Double, _ target: Double, _ dt: Double, _ snap: Bool) -> Double {
    if snap { return target }
    return value + (target - value) * (1 - exp(-dt / (target > value ? Self.attack : Self.decay)))
  }

  private func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

  private func isPauseBar(_ x: Int, _ y: Int) -> Bool { abs(x) == 1 && abs(y) <= 1 }

  private func isCheck(_ x: Int, _ y: Int) -> Bool {
    (x == -2 && y == 0) || (x == -1 && y == 1) || (x == 0 && y == 0) || (x == 1 && y == -1) || (x == 2 && y == -2)
  }

  /// One pulse, as the desktop's mark.
  static let period = 2.4
  /// Paused and Reached have arrived by now.
  static let arrived = 1.5

  private static let rim = 2.8
  private static let attack = 0.03
  private static let decay = 0.12
}

/// The goal glyph's motion outlives a mounted view, as the shell glyph's does.
@MainActor
final class GoalGlyphModel {
  nonisolated deinit {}

  struct Frame {
    var field: GyroField?
    /** Nothing moves until the state changes or an event arrives. */
    var resting = false
  }

  private var glyph: GoalTargetGlyph?
  private var reduceMotion = false
  private var last: TimeInterval?

  /** Still until the goal's state changes. */
  func rests(in state: GoalTargetGlyph.State) -> Bool { glyph?.state == state && glyph?.isResting == true }

  /** [settled] shows a new state as it stands, without its arrival. */
  func advance(to now: TimeInterval, state: GoalTargetGlyph.State, reduceMotion: Bool, settled: Bool = false) -> Frame {
    if glyph == nil || reduceMotion != self.reduceMotion {
      glyph = GoalTargetGlyph(state: state, reduceMotion: reduceMotion)
      self.reduceMotion = reduceMotion
      last = now
    }
    guard let glyph else { return Frame() }
    if glyph.state != state { glyph.set(state, immediate: settled) }
    // Resuming from a pause steps on from the held pose, at most 1/30 s.
    let dt = AnimationTimeScale.shared.scaledDelta(min(1.0 / 30, max(0.0, now - (last ?? now))))
    last = now
    glyph.step(dt)
    return Frame(field: glyph.fill(cells: GyroCell.seven, dt: dt), resting: glyph.isResting)
  }
}

/// The goal glyph: the desktop's goal mark on the subagent orb's LED disc (`GoalTargetGlyph`). A
/// pulse leaves the centre of a ring every 2.4 s while the goal runs, pause bars stand in it when
/// paused, and reaching the goal flashes once and leaves a check. Paused and reached stop drawing
/// once they have arrived; Reduce Motion shows each state's still pose. It's decorative: the
/// capsule's label names the state.
struct GoalGlyph: View {
  let status: OpenCodeGoal.Status
  var size: CGFloat = 18
  var isPaused = false

  @Environment(\.accessibilityReduceMotion) private var reducedMotion
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.transcriptTimelineGate) private var timelineGate
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.displayScale) private var displayScale

  @State private var model = GoalGlyphModel()
  @State private var rests = 0
  @State private var orbBuffer = AgentActivityOrb.UniformBuffer()

  var body: some View {
    let state = status.glyphState
    let _ = rests
    let resting = model.rests(in: state)
    // Hidden or in the background it stops; resuming steps on from the held
    // pose (each step is at most 1/30 s), so nothing jumps. Hosted
    // transcript cells read visibility from `timelineGate` rather than
    // `scenePhase`. Under Reduce Motion, and once Paused or Reached has
    // arrived, a slow tick still notices the next state.
    let hostPaused = timelineGate?.isPaused ?? (scenePhase != .active)
    let paused = isPaused || hostPaused || (resting && !reducedMotion)
    let interval: Double? = reducedMotion && resting ? 0.5 : AmbientRate.foreground.minimumInterval
    TimelineView(.animation(minimumInterval: interval, paused: paused)) { context in
      let frame = model.advance(
        to: context.date.timeIntervalSinceReferenceDate,
        state: state,
        reduceMotion: reducedMotion,
        settled: isPaused || hostPaused || reducedMotion
      )
      AgentActivityOrb.view(
        field: frame.field,
        cells: GyroCell.seven,
        size: size,
        dark: colorScheme == .dark,
        scale: displayScale,
        buffer: orbBuffer
      )
      .onChange(of: frame.resting, initial: true) { _, resting in
        if resting { rests += 1 }
      }
    }
    .frame(width: size, height: size)
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

// MARK: - Status → glyph state

private extension OpenCodeGoal.Status {
  var glyphState: GoalTargetGlyph.State {
    switch self {
    case .active: .following
    case .paused: .paused
    case .complete: .reached
    }
  }
}
