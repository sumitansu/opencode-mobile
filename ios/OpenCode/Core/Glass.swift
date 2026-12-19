import SwiftUI
import UIKit

nonisolated enum GlassGeometry {
  /// Interactive glass's pressed outline does not clamp oversized radii like
  /// a resting RoundedRectangle path does. Pass it a radius that already fits.
  static func radius(_ radius: CGFloat, height: CGFloat) -> CGFloat {
    min(max(0, radius), max(0, height) / 2)
  }
}

/// Compatibility surface for the iOS 26 Liquid Glass APIs. On iOS 26+ the
/// system glass is used; on iOS 18 the same call sites draw a material
/// fallback so the app builds and runs without Liquid Glass.
nonisolated enum OpenCodeGlassTransition {
  case materialize
  case matchedGeometry
}

nonisolated enum OpenCodeScrollEdgeStyle {
  case hard
  case soft
}

nonisolated func openCodeCloseButtonRole() -> ButtonRole? {
  if #available(iOS 26.0, *) { return .close }
  return nil
}

extension View {
  /// Liquid Glass, optionally tinted or interactive, with an iOS 18 material fallback.
  @ViewBuilder
  func openCodeGlass<S: Shape>(
    in shape: S,
    interactive: Bool = false,
    tint: Color? = nil,
    visible: Bool = true
  ) -> some View {
    if #available(iOS 26.0, *) {
      let glass: Glass = visible ? (tint.map { Glass.regular.tint($0) } ?? .regular) : .identity
      glassEffect(interactive ? glass.interactive() : glass, in: shape)
    } else if visible {
      background {
        if let tint {
          shape.fill(.ultraThinMaterial).overlay { shape.fill(tint) }
        } else {
          shape.fill(.ultraThinMaterial)
        }
      }
    }
  }

  /// Native prominent glass. Keeping this here prevents custom blue rectangles
  /// from drifting away from the platform's interaction and accessibility states.
  @ViewBuilder
  func openCodePrimaryButton() -> some View {
    if #available(iOS 26.0, *) {
      buttonStyle(.glassProminent)
        .controlSize(.large)
    } else {
      buttonStyle(.borderedProminent)
        .controlSize(.large)
    }
  }

  /// Neutral companion to the primary action.
  @ViewBuilder
  func openCodeSecondaryButton() -> some View {
    if #available(iOS 26.0, *) {
      buttonStyle(.glass)
        .controlSize(.large)
    } else {
      buttonStyle(.bordered)
        .controlSize(.large)
    }
  }

  func openCodeGlassButton(prominent: Bool = false) -> some View {
    modifier(OpenCodeGlassButtonModifier(prominent: prominent))
  }

  func openCodeGlassID<ID: Hashable & Sendable>(_ id: ID, in namespace: Namespace.ID) -> some View {
    modifier(OpenCodeGlassIDModifier(id: id, namespace: namespace))
  }

  func openCodeGlassUnion<ID: Hashable & Sendable>(id: ID, namespace: Namespace.ID) -> some View {
    modifier(OpenCodeGlassUnionModifier(id: id, namespace: namespace))
  }

  func openCodeGlassTransition(_ transition: OpenCodeGlassTransition) -> some View {
    modifier(OpenCodeGlassTransitionModifier(transition: transition))
  }

  func openCodeScrollEdgeEffectStyle(_ style: OpenCodeScrollEdgeStyle, for edges: Edge.Set) -> some View {
    modifier(OpenCodeScrollEdgeStyleModifier(style: style, edges: edges))
  }

  func openCodeScrollEdgeEffectHidden(_ hidden: Bool, for edges: Edge.Set) -> some View {
    modifier(OpenCodeScrollEdgeHiddenModifier(hidden: hidden, edges: edges))
  }

  func openCodeSafeAreaBar<Bar: View>(
    edge: VerticalEdge,
    spacing: CGFloat? = nil,
    @ViewBuilder content: () -> Bar
  ) -> some View {
    modifier(OpenCodeSafeAreaBarModifier(edge: edge, spacing: spacing, bar: content()))
  }

  @ViewBuilder
  func openCodeNavigationSubtitle(_ subtitle: LocalizedStringKey) -> some View {
    if #available(iOS 26.0, *) {
      navigationSubtitle(subtitle)
    } else {
      self
    }
  }
}

struct OpenCodeGlassButtonModifier: ViewModifier {
  let prominent: Bool

  @ViewBuilder
  func body(content: Content) -> some View {
    if #available(iOS 26.0, *) {
      if prominent {
        content.buttonStyle(.glassProminent)
      } else {
        content.buttonStyle(.glass)
      }
    } else if prominent {
      content.buttonStyle(.borderedProminent)
    } else {
      content.buttonStyle(.bordered)
    }
  }
}

struct OpenCodeGlassContainer<Content: View>: View {
  let spacing: CGFloat?
  let content: Content

  init(spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
    self.spacing = spacing
    self.content = content()
  }

  @ViewBuilder
  var body: some View {
    if #available(iOS 26.0, *) {
      GlassEffectContainer(spacing: spacing) { content }
    } else {
      content
    }
  }
}

struct OpenCodeGlassIDModifier<ID: Hashable & Sendable>: ViewModifier {
  let id: ID
  let namespace: Namespace.ID

  @ViewBuilder
  func body(content: Content) -> some View {
    if #available(iOS 26.0, *) {
      content.glassEffectID(id, in: namespace)
    } else {
      content
    }
  }
}

struct OpenCodeGlassUnionModifier<ID: Hashable & Sendable>: ViewModifier {
  let id: ID
  let namespace: Namespace.ID

  @ViewBuilder
  func body(content: Content) -> some View {
    if #available(iOS 26.0, *) {
      content.glassEffectUnion(id: id, namespace: namespace)
    } else {
      content
    }
  }
}

struct OpenCodeGlassTransitionModifier: ViewModifier {
  let transition: OpenCodeGlassTransition

  @ViewBuilder
  func body(content: Content) -> some View {
    if #available(iOS 26.0, *) {
      switch transition {
      case .materialize:
        content.glassEffectTransition(.materialize)
      case .matchedGeometry:
        content.glassEffectTransition(.matchedGeometry)
      }
    } else {
      content
    }
  }
}

struct OpenCodeScrollEdgeStyleModifier: ViewModifier {
  let style: OpenCodeScrollEdgeStyle
  let edges: Edge.Set

  @ViewBuilder
  func body(content: Content) -> some View {
    if #available(iOS 26.0, *) {
      switch style {
      case .hard:
        content.scrollEdgeEffectStyle(.hard, for: edges)
      case .soft:
        content.scrollEdgeEffectStyle(.soft, for: edges)
      }
    } else {
      content
    }
  }
}

struct OpenCodeScrollEdgeHiddenModifier: ViewModifier {
  let hidden: Bool
  let edges: Edge.Set

  @ViewBuilder
  func body(content: Content) -> some View {
    if #available(iOS 26.0, *) {
      content.scrollEdgeEffectHidden(hidden, for: edges)
    } else {
      content
    }
  }
}

struct OpenCodeSafeAreaBarModifier<Bar: View>: ViewModifier {
  let edge: VerticalEdge
  let spacing: CGFloat?
  let bar: Bar

  @ViewBuilder
  func body(content: Content) -> some View {
    if #available(iOS 26.0, *) {
      content.safeAreaBar(edge: edge, spacing: spacing) { bar }
    } else {
      content.safeAreaInset(edge: edge, spacing: spacing) { bar }
    }
  }
}


// MARK: - UIKit iOS 26 fallbacks

extension UIScrollView {
  var openCodeTopEdgeHidden: Bool {
    get {
      if #available(iOS 26.0, *) { return topEdgeEffect.isHidden }
      return true
    }
    set {
      if #available(iOS 26.0, *) { topEdgeEffect.isHidden = newValue }
    }
  }

  var openCodeBottomEdgeHidden: Bool {
    get {
      if #available(iOS 26.0, *) { return bottomEdgeEffect.isHidden }
      return true
    }
    set {
      if #available(iOS 26.0, *) { bottomEdgeEffect.isHidden = newValue }
    }
  }

  func openCodeSetTopEdge(hidden: Bool, hard: Bool) {
    if #available(iOS 26.0, *) {
      topEdgeEffect.style = hard ? .hard : .soft
      topEdgeEffect.isHidden = hidden
    }
  }

  func openCodeSetBottomEdge(hidden: Bool, hard: Bool) {
    if #available(iOS 26.0, *) {
      bottomEdgeEffect.style = hard ? .hard : .soft
      bottomEdgeEffect.isHidden = hidden
    }
  }

  var openCodeTopEdgeStyleName: String {
    if #available(iOS 26.0, *) { return topEdgeEffect.style == .hard ? "hard" : "soft" }
    return "none"
  }
}

final class OpenCodeScrollEdgeInteraction {
  enum Edge { case top, bottom }

  private var interaction: AnyObject?

  init() {
    if #available(iOS 26.0, *) {
      interaction = UIScrollEdgeElementContainerInteraction()
    }
  }

  func setEdge(_ edge: Edge) {
    if #available(iOS 26.0, *), let interaction = interaction as? UIScrollEdgeElementContainerInteraction {
      interaction.edge = edge == .top ? .top : .bottom
    }
  }

  var scrollView: UIScrollView? {
    get {
      if #available(iOS 26.0, *), let interaction = interaction as? UIScrollEdgeElementContainerInteraction {
        return interaction.scrollView
      }
      return nil
    }
    set {
      if #available(iOS 26.0, *), let interaction = interaction as? UIScrollEdgeElementContainerInteraction {
        interaction.scrollView = newValue
      }
    }
  }

  var uiInteraction: (any UIInteraction)? {
    if #available(iOS 26.0, *) {
      return interaction as? any UIInteraction
    }
    return nil
  }
}
