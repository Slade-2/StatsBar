import AppKit

@main struct VerifyScrollUI {
    @MainActor static func main() {
        _ = NSApplication.shared
        let context = CGContext(data: nil, width: 200, height: 200, bitsPerComponent: 8, bytesPerRow: 800,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let image = ScreenshotImage(cgImage: context.makeImage()!, pointSize: CGSize(width: 100, height: 100))
        let document = AnnotationDocument()
        let canvas = AnnotationCanvas(image: image, document: document)
        let toolbar = ScreenshotToolbar()
        toolbar.bind(to: canvas)
        let items = buttons(in: toolbar)
        let scroll = items.first { $0.accessibilityLabel() == "长截图" }!
        precondition(scroll.isEnabled && scroll.toolTip == "长截图")
        let scrollIndex = items.firstIndex(of: scroll)!
        let pinIndex = items.firstIndex { $0.accessibilityLabel() == "钉图" }!
        precondition(scrollIndex + 1 == pinIndex)
        print("PASS unannotated enabled, scroll immediately before pin")

        document.replace(with: [AnnotationObject(tool: .rectangle, start: .zero, end: CGPoint(x: 20, y: 20))])
        toolbar.refresh()
        precondition(!scroll.isEnabled && scroll.toolTip!.contains("清除全部标注"))
        print("PASS annotated disabled and reason tooltip")
        document.undo()
        toolbar.refresh()
        precondition(scroll.isEnabled)
        print("PASS undo last annotation enables scroll")
        toolbar.setBusy(true)
        precondition(!scroll.isEnabled)
        toolbar.setBusy(false)
        precondition(scroll.isEnabled)
        print("PASS busy gate")

        let panel = ScrollCapturePanel(rect: CGRect(x: 20, y: 20, width: 200, height: 200), screen: NSScreen.main!)
        panel.show()
        panel.update(preview: image.cgImage, height: 1234, paused: true)
        let windows = NSApp.windows.filter { $0.isVisible }
        precondition(windows.count == 2 && windows.allSatisfy {
            $0.styleMask.contains(.nonactivatingPanel) && $0.level == .screenSaver
        })
        precondition(windows.contains { $0.ignoresMouseEvents })
        print("PASS pass-through border, nonactivating panels, SCK-excluded levels")
        panel.close()
        precondition(!NSApp.windows.contains { $0.isVisible })
        print("PASS panel teardown")
    }

    @MainActor private static func buttons(in view: NSView) -> [NSButton] {
        view.subviews.flatMap { ($0 as? NSButton).map { [$0] } ?? buttons(in: $0) }
    }
}
