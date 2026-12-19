import SwiftUI
import WidgetKit

@main
struct OpenCodeWidgetsBundle: WidgetBundle {
  var body: some Widget {
    if #available(iOSApplicationExtension 18.0, *) {
      return iOS18Widgets
    } else {
      return iOS17Widgets
    }
  }

  @available(iOSApplicationExtension 18.0, *)
  @WidgetBundleBuilder
  private var iOS18Widgets: some Widget {
    VoiceCallLiveActivity()
    StartCallControl()
    OpenSessionControl()
    NewSessionControl()
    DictationLiveActivity()
    SessionRunLiveActivity()
  }

  @WidgetBundleBuilder
  private var iOS17Widgets: some Widget {
    VoiceCallLiveActivity()
    DictationLiveActivity()
    SessionRunLiveActivity()
  }
}
