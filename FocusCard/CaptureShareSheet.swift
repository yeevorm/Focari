import SwiftUI
import UIKit

struct CaptureSharePayload: Identifiable {
    let id = UUID()
    let items: [Any]

    static func text(_ text: String) -> Self {
        Self(items: [text])
    }

}

/// Pass concrete strings and file URLs directly to share extensions.
struct CaptureShareSheet: UIViewControllerRepresentable {
    let payload: CaptureSharePayload

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: payload.items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) { }
}
