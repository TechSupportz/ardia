import ArdiaDesign
import ExpoModulesCore
import ExpoUI
import SwiftUI

final class PageZoomStepperProps: UIBaseViewProps {
  @Field var percent: String = ""
  @Field var context: String = ""
  @Field var canIncrement: Bool = false
  @Field var canDecrement: Bool = false
  var onStep = EventDispatcher()
}

struct PageZoomStepperView: ExpoSwiftUI.View {
  @ObservedObject var props: PageZoomStepperProps

  var body: some View {
    let dispatch = props.onStep
    let send = { (direction: Int, context: String) in dispatch(["direction": direction, "context": context]) }
    Stepper("Page Zoom",
      onIncrement: PageZoomStep.action(1, enabled: props.canIncrement, context: props.context, send: send),
      onDecrement: PageZoomStep.action(-1, enabled: props.canDecrement, context: props.context, send: send))
      .labelsHidden()
      .accessibilityValue(Text(verbatim: props.percent))
      .disabled(!props.canIncrement && !props.canDecrement)
  }
}

struct NavigationBarHiddenModifier: ViewModifier, Record {
  @Field var hidden: Bool = false

  func body(content: Content) -> some View {
    content.toolbar(hidden ? .hidden : .automatic, for: .navigationBar)
  }
}
