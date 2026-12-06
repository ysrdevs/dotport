import AppKit

/// Ways to look at the app and check it without touching it by hand: pictures of a made-up Mac written to
/// files, and checks that run inside the app and print what they found.
///
///     DOTPORT_HOME=<scratch> DOTPORT_SCALE=2 DOTPORT_STILL=1 DOTPORT_DEMO=busy DOTPORT_CAPTURE=out.png Dotport
///     DOTPORT_HOME=<scratch> Dotport --self-test core
///     DOTPORT_HOME=<scratch> Dotport --self-test real --real-network
///
/// Pictures and checks refuse to run without DOTPORT_HOME, so they can never change the real settings or the
/// real history, and in a scratch home the app shows a made-up Mac and never reads this one's network.
@MainActor
enum DebugTools {
    /// True when this run is a picture or a check, not the app proper.
    static func runIfAsked() -> Bool {
        let arguments = CommandLine.arguments
        if UpdateDebug.runIfAsked() { return true }
        let wantsTest = arguments.firstIndex(of: "--self-test").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        let capture = App.environment["DOTPORT_CAPTURE"]
        let panel = App.environment["DOTPORT_CAPTURE_PANEL"]
        let icon = App.environment["DOTPORT_CAPTURE_ICON"]
        guard wantsTest != nil || capture != nil || icon != nil || panel != nil else { return false }
        guard App.scratchHome != nil else {
            print("Set DOTPORT_HOME to a scratch folder first.")
            exit(2)
        }
        if let wantsTest {
            Task { @MainActor in
                let failed = await SelfTest.run(wantsTest)
                exit(failed == 0 ? 0 : 1)
            }
        } else if let icon {
            let ok = Capture.writeMenuBarIcon(to: icon)
            print(ok ? "CAPTURE \(icon)" : "CAPTURE FAILED")
            exit(ok ? 0 : 1)
        } else if let panel {
            DispatchQueue.main.async { capturePanel(to: panel) }
        } else if let capture {
            DispatchQueue.main.async { captureDemo(to: capture) }
        }
        return true
    }

    private static let wait = Double(App.environment["DOTPORT_CAPTURE_DELAY"] ?? "") ?? 0.6

    private static func captureDemo(to path: String) {
        Watch.shared.start()
        if let range = App.environment["DOTPORT_RANGE"].flatMap(History.Range.init(rawValue:)) { Watch.shared.range = range }
        let main = MainWindow.shared
        main.show()
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            main.root.sidebar.refresh()
            main.root.page.refresh()
            main.root.layoutSubtreeIfNeeded()
            // Debug: DOTPORT_SCROLL=1 shows the bottom of the page, 0.5 the middle.
            if let part = App.environment["DOTPORT_SCROLL"].flatMap(Double.init) { main.root.page.scroll(to: CGFloat(part)) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                let plain = App.environment["DOTPORT_BACKDROP"] == "none"
                let ok = Capture.write(main.root, to: path, backdrop: !plain)
                print(ok ? "CAPTURE \(path)" : "CAPTURE FAILED")
                exit(ok ? 0 : 1)
            }
        }
    }

    /// The panel under the menu bar item, with a made-up menu bar above it.
    private static func capturePanel(to path: String) {
        Watch.shared.start()
        let controller = PanelController.shared
        controller.open(under: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            controller.view.refresh(force: true)
            controller.view.layoutSubtreeIfNeeded()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                let plain = App.environment["DOTPORT_BACKDROP"] == "none"
                let ok = plain ? Capture.write(controller.view, to: path, backdrop: false) : Capture.writePanel(controller.view, to: path)
                print(ok ? "CAPTURE \(path)" : "CAPTURE FAILED")
                exit(ok ? 0 : 1)
            }
        }
    }
}

/// Pictures of views, taken from the views themselves. Nothing here looks at the screen.
@MainActor
enum Capture {
    /// The colours behind a picture of the window.
    static let backdrop: [UInt32] = [0x16210F, 0x27401A, 0x4A6B22]

    /// The view as a bitmap at the capture scale.
    static func image(of view: NSView) -> CGImage? {
        let scale = Look.fixedScale ?? 2
        let size = view.bounds.size
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = size
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.cgImage
    }

    private static func fill(_ context: CGContext, _ size: CGSize) {
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: backdrop.map { RGB($0).cg() } as CFArray, locations: nil)!
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    /// Writes the view as a PNG: on its own, or as a window with its three buttons and its shadow on a backdrop.
    static func write(_ view: NSView, to path: String, backdrop: Bool, margin: CGFloat = 56) -> Bool {
        guard let image = image(of: view) else { return false }
        let scale = Look.fixedScale ?? 2
        var result = image
        if backdrop {
            let radius: CGFloat = 12
            let size = CGSize(width: view.bounds.width + margin * 2, height: view.bounds.height + margin * 2)
            guard let composed = Dots.bitmap(size: size, scale: scale, { context in
                fill(context, size)
                let rect = CGRect(x: margin, y: margin - 6, width: view.bounds.width, height: view.bounds.height)
                let shape = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
                context.saveGState()
                context.setShadow(offset: CGSize(width: 0, height: -16 * scale), blur: 34 * scale, color: NSColor.black.withAlphaComponent(0.55).cgColor)
                context.setFillColor(Look.card.cg())
                context.addPath(shape)
                context.fillPath()
                context.restoreGState()
                context.saveGState()
                context.addPath(shape)
                context.clip()
                context.translateBy(x: rect.minX, y: rect.maxY)
                context.scaleBy(x: 1, y: -1)
                context.draw(image, in: CGRect(origin: .zero, size: rect.size))
                context.restoreGState()
                // The window's three buttons, which belong to the window and not to the view.
                for (index, color) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() {
                    context.setFillColor(RGB(UInt32(color)).cg())
                    context.fillEllipse(in: CGRect(x: rect.minX + 20 + CGFloat(index) * 20, y: rect.minY + 20, width: 12, height: 12))
                }
                context.setStrokeColor(RGB.white.cg(0.14))
                context.setLineWidth(1)
                context.addPath(CGPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerWidth: radius, cornerHeight: radius, transform: nil))
                context.strokePath()
            }) else { return false }
            result = composed
        }
        return png(result, scale: scale, to: path)
    }

    /// The panel under a made-up menu bar: plain shapes where other things would be, and the item itself.
    static func writePanel(_ view: NSView, to path: String) -> Bool {
        guard let image = image(of: view) else { return false }
        let scale = Look.fixedScale ?? 2
        let side: CGFloat = 48, bar: CGFloat = 26
        let size = CGSize(width: view.bounds.width + side * 2, height: bar + 8 + view.bounds.height + 44)
        let rate = Watch.shared.mac
        let item = StatusItemController.picture(StatusItemController.words(rate, rates: true))
        guard let composed = Dots.bitmap(size: size, scale: scale, { context in
            fill(context, size)
            context.setFillColor(RGB.black.cg(0.28))
            context.fill(CGRect(x: 0, y: 0, width: size.width, height: bar))
            // What a menu bar holds besides: other apps' menus on the left, other items on the right.
            context.setFillColor(RGB.white.cg(0.6))
            for (x, wide) in [(18.0, 16.0), (48, 46), (106, 30), (148, 36)] {
                context.addPath(CGPath(roundedRect: CGRect(x: x, y: 10, width: wide, height: 6), cornerWidth: 3, cornerHeight: 3, transform: nil))
            }
            context.fillPath()
            for index in 0..<3 { context.fillEllipse(in: CGRect(x: size.width - 26 - CGFloat(index) * 24, y: 7, width: 12, height: 12)) }
            let middle = size.width / 2
            let itemRect = CGRect(x: middle - item.size.width / 2, y: 4, width: item.size.width, height: 18)
            context.setFillColor(RGB.white.cg(0.16))
            context.addPath(CGPath(roundedRect: itemRect.insetBy(dx: -7, dy: -2), cornerWidth: 5, cornerHeight: 5, transform: nil))
            context.fillPath()
            if let mask = item.bitmap(scale: scale) {
                context.saveGState()
                context.translateBy(x: itemRect.minX, y: itemRect.maxY)
                context.scaleBy(x: 1, y: -1)
                context.clip(to: CGRect(origin: .zero, size: itemRect.size), mask: mask)
                context.setFillColor(RGB.white.cg(0.92))
                context.fill(CGRect(origin: .zero, size: itemRect.size))
                context.restoreGState()
            }
            let rect = CGRect(x: side, y: bar + 8, width: view.bounds.width, height: view.bounds.height)
            let shape = CGPath(roundedRect: rect, cornerWidth: 16, cornerHeight: 16, transform: nil)
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 24 * scale, color: NSColor.black.withAlphaComponent(0.5).cgColor)
            context.setFillColor(Look.card.cg())
            context.addPath(shape)
            context.fillPath()
            context.restoreGState()
            context.saveGState()
            context.addPath(shape)
            context.clip()
            context.translateBy(x: rect.minX, y: rect.maxY)
            context.scaleBy(x: 1, y: -1)
            context.draw(image, in: CGRect(origin: .zero, size: rect.size))
            context.restoreGState()
        }) else { return false }
        return png(composed, scale: scale, to: path)
    }

    /// The menu bar item's picture in one colour.
    static func menuBarIcon(scale: CGFloat, ink: CGColor) -> CGImage? {
        let icon = StatusItemController.icon()
        guard let mask = icon.bitmap(scale: scale) else { return nil }
        return Dots.bitmap(size: icon.size, scale: scale) { context in
            let rect = CGRect(origin: .zero, size: icon.size)
            context.clip(to: rect, mask: mask)
            context.setFillColor(ink)
            context.fill(rect)
        }
    }

    /// The menu bar item much enlarged, dark on light and light on dark, to judge its shape.
    static func writeMenuBarIcon(to path: String) -> Bool {
        let size = CGSize(width: 260, height: 130)
        guard let image = Dots.bitmap(size: size, scale: 2, { context in
            for (index, pair) in [(RGB(0xE8E8EA), RGB.black), (RGB(0x26262A), RGB.white)].enumerated() {
                let x = CGFloat(index) * 130
                context.setFillColor(pair.0.cg())
                context.fill(CGRect(x: x, y: 0, width: 130, height: 130))
                if let large = menuBarIcon(scale: 10, ink: pair.1.cg(0.9)) {
                    context.saveGState()
                    context.translateBy(x: x + 20, y: 20 + 90)
                    context.scaleBy(x: 1, y: -1)
                    context.interpolationQuality = .none
                    context.draw(large, in: CGRect(x: 0, y: 0, width: 90, height: 90))
                    context.restoreGState()
                }
                if let small = menuBarIcon(scale: 2, ink: pair.1.cg(0.9)) {
                    context.saveGState()
                    context.translateBy(x: x + 108, y: 4 + 18)
                    context.scaleBy(x: 1, y: -1)
                    context.draw(small, in: CGRect(x: 0, y: 0, width: 18, height: 18))
                    context.restoreGState()
                }
            }
        }) else { return false }
        return png(image, scale: 2, to: path)
    }

    static func png(_ image: CGImage, scale: CGFloat, to path: String) -> Bool {
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        guard let data = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: URL(fileURLWithPath: path))) != nil
    }
}
