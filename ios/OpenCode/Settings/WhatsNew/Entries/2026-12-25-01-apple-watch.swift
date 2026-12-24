nonisolated extension WhatsNewShipped {
  static let appleWatch: WhatsNewEntry = .feature(
    id: "apple-watch", day: "2026-12-25", title: "OpenCode on Apple Watch",
    symbol: "applewatch", tint: .blue,
    summary: "Read replies, dictate a response, answer pending questions, see what the agent is doing, switch sessions and change models from your Apple Watch.",
    details: [
      "Chat shows the active session's transcript and keeps following it while the agent works.",
      "Reply with the Watch keyboard or Apple’s system dictation.",
      "Allow, always allow or deny permissions, and answer agent questions and forms.",
      "Info shows the agent state, subagents, running shells and jobs, context window usage, model and session cost.",
      "Switch recent sessions, start a new session, or change the model.",
      "The Watch talks to your OpenCode server directly over Wi-Fi or cellular after the iPhone app shares the connection.",
    ],
    example: "Open the OpenCode app on your paired iPhone once, then check the Info page on your Watch."
  )
}
