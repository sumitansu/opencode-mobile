import ComposableArchitecture
import SwiftUI

extension EnvironmentValues {
#if !APP_STORE
  var tuningOverlay: TuningOverlay {
    get { self[OpenCodeEnvKey_tuningOverlay.self] }
    set { self[OpenCodeEnvKey_tuningOverlay.self] = newValue }
  }
#endif
  var floatingCallCenter: FloatingCallCenter {
    get { self[OpenCodeEnvKey_floatingCallCenter.self] }
    set { self[OpenCodeEnvKey_floatingCallCenter.self] = newValue }
  }
  var tuningStore: TuningStore {
    get { self[OpenCodeEnvKey_tuningStore.self] }
    set { self[OpenCodeEnvKey_tuningStore.self] = newValue }
  }
  var raiseToEar: RaiseToEarClient {
    get { self[OpenCodeEnvKey_raiseToEar.self] }
    set { self[OpenCodeEnvKey_raiseToEar.self] = newValue }
  }
#if DEBUG
  var motionXRay: MotionXRay {
    get { self[OpenCodeEnvKey_motionXRay.self] }
    set { self[OpenCodeEnvKey_motionXRay.self] = newValue }
  }
#endif
}

#if !APP_STORE
private struct OpenCodeEnvKey_tuningOverlay: EnvironmentKey {
  static let defaultValue: TuningOverlay = MainActor.assumeIsolated { TuningOverlay.shared }
}
#endif
private struct OpenCodeEnvKey_floatingCallCenter: EnvironmentKey {
  static let defaultValue: FloatingCallCenter = MainActor.assumeIsolated { FloatingCallCenter.shared }
}
private struct OpenCodeEnvKey_tuningStore: EnvironmentKey {
  static let defaultValue: TuningStore = MainActor.assumeIsolated { TuningStore.shared }
}
private struct OpenCodeEnvKey_raiseToEar: EnvironmentKey {
  static let defaultValue: RaiseToEarClient = DependencyValues._current.raiseToEar
}
#if DEBUG
private struct OpenCodeEnvKey_motionXRay: EnvironmentKey {
  static let defaultValue: MotionXRay = MainActor.assumeIsolated { MotionXRay.shared }
}
#endif
