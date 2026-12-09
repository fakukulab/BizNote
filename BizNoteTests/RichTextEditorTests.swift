import SwiftUI
import Testing
import UIKit
@testable import BizNote

@MainActor
struct RichTextEditorTests {
    @Test func wrappedReadOnlyTextFitsWithoutEditorScrolling() throws {
        let controller = UIHostingController(rootView: RichTextEditor(
            text: .constant(String(repeating: "Long exhibit description that wraps across the screen. ", count: 40)),
            rtfData: .constant("")
        ).disabled(true))

        let size = controller.sizeThatFits(in: CGSize(width: 300, height: 10_000))
        try #require(size.height > 500)
        let window = mount(controller, size: size)
        defer { window.isHidden = true }

        let container = try #require(findEditor(in: controller.view))
        #expect(!container.textView.isEditable)
        #expect(!container.textView.isScrollEnabled)
        #expect(container.textView.frame.minY == 0)
        #expect(container.textView.sizeThatFits(CGSize(width: 300, height: 10_000)).height <= size.height)
    }

    @Test func editingShowsCompactFormattingControls() throws {
        let controller = UIHostingController(rootView: RichTextEditor(
            text: .constant("Event introduction"),
            rtfData: .constant("")
        ))
        let window = mount(controller, size: CGSize(width: 300, height: 200))
        defer { window.isHidden = true }

        let container = try #require(findEditor(in: controller.view))
        #expect(container.textView.isEditable)
        #expect(container.textView.frame.minY == 36)
    }

    private func mount(_ controller: UIViewController, size: CGSize) -> UIWindow {
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = controller
        window.isHidden = false
        window.layoutIfNeeded()
        controller.view.layoutIfNeeded()
        return window
    }

    private func findEditor(in view: UIView) -> RichTextEditor.EditorContainerView? {
        if let editor = view as? RichTextEditor.EditorContainerView { return editor }
        return view.subviews.lazy.compactMap { findEditor(in: $0) }.first
    }
}
