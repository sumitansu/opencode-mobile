import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// A run a send from this phone started, while the app is away: the
/// session, what the agent is on and for how long, live counts, then Done
/// with the reply's opening line or Needs your input with the question's
/// choices. Tapping it opens the session, where a pending request docks.
/// No message text while it works.
struct SessionRunLiveActivity: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: SessionActivityAttributes.self) { context in
      SessionRunRow(run: SessionRunDisplay(context.state, isStale: context.isStale), glyphSize: 20)
        .padding(.vertical, 14)
        .padding(.horizontal, 20)
        .frame(minHeight: 76)
        .widgetURL(context.attributes.url)
    } dynamicIsland: { context in
      let run = SessionRunDisplay(context.state, isStale: context.isStale)
      return DynamicIsland {
        DynamicIslandExpandedRegion(.bottom) {
          SessionRunRow(run: run, glyphSize: 18)
            .padding(.horizontal, 4)
        }
      } compactLeading: {
        SessionRunGlyph(run: run, size: 13)
          .padding(.leading, 3)
      } compactTrailing: {
        Group {
          if run.isCounting {
            Text(timerInterval: run.startedAt...Date.distantFuture, countsDown: false)
              .monospacedDigit()
              .multilineTextAlignment(.trailing)
              .frame(maxWidth: 52, alignment: .trailing)
          } else {
            Text(run.shortStatus)
              .foregroundStyle(run.tint)
          }
        }
        .font(.system(size: 15, weight: .semibold))
        .lineLimit(1)
        .padding(.trailing, 3)
      } minimal: {
        SessionRunGlyph(run: run, size: 13)
      }
      .widgetURL(context.attributes.url)
      .keylineTint(run.tint)
    }
  }
}

/// What the row shows. An activity the app stopped refreshing while it
/// worked reads as its last known state, without a timer that would claim
/// it's still going.
struct SessionRunDisplay {
  typealias Phase = SessionActivityAttributes.ContentState.Phase
  typealias GoalStatus = SessionActivityAttributes.ContentState.GoalStatus

  var title: String
  var phase: Phase
  var step: String?
  var preview: String?
  var startedAt: Date
  var isStale: Bool
  var concurrentRuns: Int?
  var catchUpCount: Int?
  var errorCount: Int?
  var questionCount: Int?
  var toolCount: Int?
  var subagentCount: Int?
  var contextPercent: Int?
  var goalStatus: GoalStatus?
  var question: SessionActivityAttributes.Question?

  init(_ content: SessionActivityAttributes.ContentState, isStale: Bool) {
    title = content.title
    phase = content.phase
    step = content.step
    preview = content.preview
    startedAt = content.startedAt
    self.isStale = isStale
    concurrentRuns = content.concurrentRuns
    catchUpCount = content.catchUpCount
    errorCount = content.errorCount
    questionCount = content.questionCount
    toolCount = content.toolCount
    subagentCount = content.subagentCount
    contextPercent = content.contextPercent
    goalStatus = content.goalStatus
    question = content.question
  }

  var isCounting: Bool { phase == .working && !isStale }

  var status: String {
    switch phase {
    case .working:
      let working = isStale ? "Last seen working" : "Working"
      return step.map { "\(working) · \($0)" } ?? working
    case .needsInput: return "Needs your input"
    case .done: return "Done"
    case .failed: return "Failed"
    }
  }

  var shortStatus: String {
    switch phase {
    case .working: "Working"
    case .needsInput: "Input"
    case .done: "Done"
    case .failed: "Failed"
    }
  }

  var symbol: String {
    switch phase {
    case .working: "ellipsis.circle.fill"
    case .needsInput: "exclamationmark.bubble.fill"
    case .done: "checkmark.circle.fill"
    case .failed: "xmark.circle.fill"
    }
  }

  var tint: Color {
    switch phase {
    case .working: isStale ? .secondary : .blue
    case .needsInput: .orange
    case .done: .green
    case .failed: .red
    }
  }

  /// The live counts, in the order they read: how many runs are going, what
  /// waits for attention (blue catch-up, red error, yellow question), then
  /// this run's tools, subagents, context and goal.
  var metrics: [SessionMetric] {
    var metrics: [SessionMetric] = []
    if let concurrentRuns, concurrentRuns > 0 {
      metrics.append(.init(
        id: "runs", symbol: "bolt.fill", text: "\(concurrentRuns)", tone: .secondary,
        label: concurrentRuns == 1 ? "1 session running" : "\(concurrentRuns) sessions running"
      ))
    }
    if let catchUpCount, catchUpCount > 0 {
      metrics.append(.init(
        id: "catchUp", symbol: "tray.and.arrow.down.fill", text: "\(catchUpCount)", tone: .blue,
        label: "\(catchUpCount) with finished work to catch up on"
      ))
    }
    if let errorCount, errorCount > 0 {
      metrics.append(.init(
        id: "errors", symbol: "exclamationmark.triangle.fill", text: "\(errorCount)", tone: .red,
        label: errorCount == 1 ? "1 failed run" : "\(errorCount) failed runs"
      ))
    }
    if let questionCount, questionCount > 0 {
      metrics.append(.init(
        id: "questions", symbol: "questionmark.bubble.fill", text: "\(questionCount)", tone: .yellow,
        label: questionCount == 1 ? "1 question waiting" : "\(questionCount) questions waiting"
      ))
    }
    if let toolCount, toolCount > 0 {
      metrics.append(.init(
        id: "tools", symbol: "wrench.and.screwdriver.fill", text: "\(toolCount)", tone: .secondary,
        label: toolCount == 1 ? "1 tool used" : "\(toolCount) tools used"
      ))
    }
    if let subagentCount, subagentCount > 0 {
      metrics.append(.init(
        id: "subagents", symbol: "person.2.fill", text: "\(subagentCount)", tone: .secondary,
        label: subagentCount == 1 ? "1 subagent running" : "\(subagentCount) subagents running"
      ))
    }
    if let contextPercent {
      metrics.append(.init(
        id: "context", symbol: "memorychip", text: "\(contextPercent)%", tone: .secondary,
        label: "\(contextPercent) percent of context used"
      ))
    }
    if let goalStatus {
      let symbol: String
      let text: String
      let tone: SessionMetric.Tone
      let label: String
      switch goalStatus {
      case .active:
        symbol = "target"
        text = "Goal"
        tone = .secondary
        label = "Goal active"
      case .paused:
        symbol = "pause.circle.fill"
        text = "Paused"
        tone = .yellow
        label = "Goal paused"
      case .complete:
        symbol = "checkmark.seal.fill"
        text = "Done"
        tone = .green
        label = "Goal complete"
      }
      metrics.append(.init(id: "goal", symbol: symbol, text: text, tone: tone, label: label))
    }
    return metrics
  }
}

struct SessionMetric: Identifiable {
  enum Tone {
    case primary, secondary, blue, red, yellow, green

    var color: Color {
      switch self {
      case .primary: .primary
      case .secondary: .secondary
      case .blue: .blue
      case .red: .red
      case .yellow: .yellow
      case .green: .green
      }
    }
  }

  var id: String
  var symbol: String
  var text: String
  var tone: Tone
  var label: String

  var color: Color { tone.color }
}

private struct SessionRunRow: View {
  var run: SessionRunDisplay
  var glyphSize: CGFloat

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 12) {
        SessionRunGlyph(run: run, size: glyphSize)
          .frame(width: 44, height: 44)
          .background(.fill.tertiary, in: .circle)
        VStack(alignment: .leading, spacing: 2) {
          Text(run.title)
            .font(.system(size: 17, weight: .semibold))
            .lineLimit(1)
          Text(run.status)
            .font(.system(size: 15))
            .foregroundStyle(run.phase == .needsInput ? AnyShapeStyle(run.tint) : AnyShapeStyle(.secondary))
            .lineLimit(1)
          if run.phase == .done, let preview = run.preview {
            // Like a notification preview: redacted while locked and when
            // the Lock Screen hides content; the title and Done stay.
            Text(preview)
              .font(.system(size: 15))
              .lineLimit(2)
              .privacySensitive()
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if run.isCounting {
          Text(timerInterval: run.startedAt...Date.distantFuture, countsDown: false)
            .font(.system(size: 15, weight: .semibold))
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
            .frame(maxWidth: 64, alignment: .trailing)
            .foregroundStyle(.secondary)
        }
      }
      if !run.metrics.isEmpty {
        SessionRunMetrics(metrics: run.metrics)
          .padding(.leading, 56)
      }
      if run.phase == .needsInput, let question = run.question {
        SessionRunQuestion(question: question)
          .padding(.leading, 56)
      }
    }
  }
}

private struct SessionRunMetrics: View {
  var metrics: [SessionMetric]

  var body: some View {
    HStack(spacing: 10) {
      ForEach(metrics) { metric in
        HStack(spacing: 3) {
          Image(systemName: metric.symbol)
            .font(.system(size: 11, weight: .semibold))
          Text(metric.text)
            .font(.system(size: 12, weight: .semibold))
            .monospacedDigit()
            .lineLimit(1)
        }
        .foregroundStyle(metric.color)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(metric.label)
      }
    }
    .lineLimit(1)
    .minimumScaleFactor(0.7)
  }
}

private struct SessionRunQuestion: View {
  var question: SessionActivityAttributes.Question

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(question.prompt)
        .font(.system(size: 14))
        .lineLimit(2)
        .privacySensitive()
      if question.options.isEmpty {
        Text("Open the app to answer")
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(.secondary)
      } else {
        let rows = stride(from: 0, to: question.options.count, by: 2).map {
          Array(question.options[$0..<min($0 + 2, question.options.count)])
        }
        VStack(alignment: .leading, spacing: 6) {
          ForEach(rows.indices, id: \.self) { index in
            HStack(spacing: 6) {
              ForEach(rows[index]) { option in
                Button(intent: AnswerSessionQuestionIntent(requestID: question.requestID, value: option.value)) {
                  Text(option.label)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 44, alignment: .trailing)
                    .background(.fill.tertiary, in: .capsule)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
              }
            }
          }
        }
        .privacySensitive()
      }
    }
  }
}

private struct SessionRunGlyph: View {
  var run: SessionRunDisplay
  var size: CGFloat

  var body: some View {
    Image(systemName: run.symbol)
      .font(.system(size: size, weight: .semibold))
      .foregroundStyle(run.tint)
      .accessibilityHidden(true)
  }
}

private let previewAttributes = SessionActivityAttributes(serverKey: "preview", sessionID: "ses_preview")

#Preview("Lock Screen", as: .content, using: previewAttributes) {
  SessionRunLiveActivity()
} contentStates: {
  SessionActivityAttributes.ContentState(
    title: "Fix flaky upload test", phase: .working, step: "Read", startedAt: .now.addingTimeInterval(-42),
    concurrentRuns: 2, catchUpCount: 3, errorCount: 1, questionCount: 0, toolCount: 7, subagentCount: 2,
    contextPercent: 34, goalStatus: .active
  )
  SessionActivityAttributes.ContentState(
    title: "Fix flaky upload test", phase: .needsInput, startedAt: .now.addingTimeInterval(-90),
    concurrentRuns: 1, catchUpCount: 1, errorCount: 0, questionCount: 1, toolCount: 4, subagentCount: 0,
    contextPercent: 41, goalStatus: .active,
    question: .init(requestID: "req_1", prompt: "Which retry policy should the upload use?", options: [
      .init(value: "fixed", label: "Fixed delay"),
      .init(value: "exponential", label: "Exponential backoff"),
      .init(value: "none", label: "No retries"),
    ])
  )
  SessionActivityAttributes.ContentState(
    title: "Fix flaky upload test", phase: .done, preview: "The upload test was racing the retry timer; it now waits for the first attempt.",
    startedAt: .now.addingTimeInterval(-180), concurrentRuns: 0, catchUpCount: 2, errorCount: 0, questionCount: 0,
    toolCount: 9, subagentCount: 0, contextPercent: 47, goalStatus: .complete
  )
}

#Preview("Expanded", as: .dynamicIsland(.expanded), using: previewAttributes) {
  SessionRunLiveActivity()
} contentStates: {
  SessionActivityAttributes.ContentState(
    title: "Fix flaky upload test", phase: .working, step: "Thinking", startedAt: .now.addingTimeInterval(-42),
    concurrentRuns: 1, catchUpCount: 0, errorCount: 0, questionCount: 0, toolCount: 5, subagentCount: 1,
    contextPercent: 28, goalStatus: .paused
  )
}

#Preview("Compact", as: .dynamicIsland(.compact), using: previewAttributes) {
  SessionRunLiveActivity()
} contentStates: {
  SessionActivityAttributes.ContentState(title: "Fix flaky upload test", phase: .working, startedAt: .now.addingTimeInterval(-42))
  SessionActivityAttributes.ContentState(title: "Fix flaky upload test", phase: .done, startedAt: .now.addingTimeInterval(-180))
}
