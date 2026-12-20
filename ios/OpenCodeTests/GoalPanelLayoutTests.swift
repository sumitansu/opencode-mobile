import Foundation
import Testing
@testable import OpenCode

@MainActor
struct GoalPanelLayoutTests {
  @Test
  func columnLeadingOnPhoneUsesSideMargin() {
    #expect(GoalPanelLayout.columnLeading(containerWidth: 414, sideMargin: 20) == 20)
  }

  @Test
  func columnLeadingOnPadCentresReadableColumn() {
    #expect(GoalPanelLayout.columnLeading(containerWidth: 1024, sideMargin: 20) == 152)
  }

  @Test
  func panelSpansColumnWhenGoalCapsuleIsSecondPill() {
    // Goal capsule right of the background-work pill: its x must not squeeze the panel.
    let pill = CGRect(x: 120, y: 70, width: 150, height: 34)
    let frame = GoalPanelLayout.panelFrame(
      pill: pill, height: 200, containerWidth: 414, sideMargin: 20
    )
    #expect(frame.minX == 20)
    #expect(frame.width == 374)
    #expect(frame.maxY == pill.maxY)
  }

  @Test
  func panelKeepsCapsuleWidthWhenCapsuleIsWiderThanColumn() {
    let pill = CGRect(x: 0, y: 70, width: 500, height: 34)
    let frame = GoalPanelLayout.panelFrame(
      pill: pill, height: 200, containerWidth: 414, sideMargin: 20
    )
    #expect(frame.width == 500)
  }
}
