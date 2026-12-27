import SwiftUI
import UIKit

/// Something for a finger to land on between the items of a scroll view. SwiftUI's own
/// empty space may not count as part of the content, and then a drag that starts there
/// doesn't reach the scroll view. A plain UIKit view inside the content always does.
private struct EmptySpace: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}

extension View {
    /// For the content of a scroll view, not for the scroll view itself.
    func scrollsFromEmptySpace() -> some View {
        background { EmptySpace().accessibilityHidden(true) }
    }
}
