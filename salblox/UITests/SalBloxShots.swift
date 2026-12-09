import XCTest

/// The evidence lane: opens the app in a simulator, photographs the shop shelf and the idle
/// character, and writes down measured frames — so a layout claim ("the shelf fills the sheet",
/// "the avatar breathes") can be checked from a PNG instead of from a green build.
///
/// Run with `-only-testing:SalBloxUITests/SalBloxShots/testShelfAndIdle` (see salblox-shots.yml).
final class SalBloxShots: XCTestCase {
    let app = XCUIApplication()
    private var notes: [String] = []
    private var problems: [String] = []

    override func setUp() {
        continueAfterFailure = true          // a failed check must not cost the screenshots
        app.launchArguments = ["-uitest"]
    }

    func testShelfAndIdle() throws {
        app.launch()
        XCTAssertTrue(app.buttons["tab-Me"].waitForExistence(timeout: 40), "the tab bar came up")
        app.buttons["tab-Me"].tap()

        let screen = app.windows.firstMatch.frame
        note("screen \(r(screen))")

        // 1. The shelf: does the grid actually fill the sheet, or only a strip of it?
        let tile = app.buttons["catalogItem"].firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 90), "the shop served items (/search)")
        sleep(4)                              // art arrives
        shot("01 shelf")

        let handle = any("sheetHandle"), strip = app.buttons["cat-All"]
        let tiles = app.buttons.matching(identifier: "catalogItem")
        let count = tiles.count
        note("tiles \(count)")
        note("handle \(r(handle.frame))")
        note("cat-All \(r(strip.frame))")
        for i in 0..<min(count, 6) { note("tile[\(i)] \(r(tiles.element(boundBy: i).frame))") }

        // the strip must sit above the grid, and the grid must run down the sheet — a "curtain"
        // leaves the first tile squeezed into the top edge and nothing below it.
        if let first = firstVisible(tiles) {
            if strip.exists, first.minY < strip.frame.maxY {
                problems.append("the first tile starts at y=\(Int(first.minY)), above the tab strip's bottom \(Int(strip.frame.maxY)) — the grid paints under the strip")
            }
            if first.height < 70 {
                problems.append("the first tile is only \(Int(first.height))pt tall — the grid is clipped to a strip")
            }
            if first.height > 0, first.maxY < screen.height * 0.55 {
                problems.append("the grid ends at y=\(Int(first.maxY)) of \(Int(screen.height)) — the sheet below it is empty")
            }
            note("first visible tile \(r(first))")
        } else {
            problems.append("no hittable tile on the shelf")
        }

        // 2. Raised: the sheet should take nearly the whole screen and still show the grid.
        if handle.exists {
            handle.tap(); sleep(2)
            shot("02 shelf raised")
            if let f = firstVisible(tiles) { note("raised: first tile \(r(f))") }
            handle.tap(); sleep(2)
        } else {
            problems.append("no sheet handle")
        }

        // 3. The living character: two frames 1.2 s apart, measured over the avatar band. A still
        //    picture gives ~0; the breathing idle and the turntable drift move real pixels.
        XCTAssertTrue(any("avatar3D").waitForExistence(timeout: 90), "the 3D avatar mounted")
        sleep(2)
        let a = app.screenshot(), band = avatarBand(screen)
        shot("03 idle a")
        sleep(1)                              // sleep() takes whole seconds; 1.2 s is not one of them
        usleep(200_000)
        let b = app.screenshot()
        shot("04 idle b")
        let moved = pixelDiff(a, b, band: band)
        note("avatar band \(r(band)): \(moved.changed) of \(moved.total) pixels moved (|d| > 8)")
        if moved.total == 0 {
            problems.append("the avatar band could not be read from the screenshots")
        } else if moved.changed < moved.total / 500 {
            problems.append("the character did not move between frames: \(moved.changed)/\(moved.total) pixels changed")
        }

        // 4. The camera: the bust should sit centred and around chest height, not cropped at the
        //    head or floating in the bottom half.
        let stage = any("avatar3D").frame
        note("avatar3D \(r(stage))")

        let report = (["=== SalBlox shots run ==="] + notes + problems.map { "PROBLEM: " + $0 }).joined(separator: "\n")
        print(report)
        attach(report, name: "report")
        XCTAssertTrue(problems.isEmpty, problems.joined(separator: " | "))
    }

    // MARK: - helpers

    private func note(_ s: String) { notes.append(s); print("note: " + s) }

    private func r(_ f: CGRect) -> String {
        guard !f.isNull else { return "none" }
        return String(format: "x%.0f y%.0f w%.0f h%.0f", f.minX, f.minY, f.width, f.height)
    }

    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    private func firstVisible(_ q: XCUIElementQuery) -> CGRect? {
        for i in 0..<min(q.count, 8) {
            let f = q.element(boundBy: i).frame
            if f.height > 1, f.width > 1 { return f }
        }
        return nil
    }

    /// The top of the screen, above the resting sheet's edge, without the status bar.
    private func avatarBand(_ screen: CGRect) -> CGRect {
        CGRect(x: screen.minX, y: screen.minY + 50, width: screen.width, height: screen.height * 0.30)
    }

    private func shot(_ name: String) {
        let shot = app.screenshot()
        let a = XCTAttachment(screenshot: shot)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        // Also on disk: xcresult attachment export has changed shape between Xcode versions, so the
        // workflow picks these up as a fallback.
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
        let file = dir.appendingPathComponent("salbloxshot-\(name.replacingOccurrences(of: " ", with: "-")).png")
        try? shot.pngRepresentation.write(to: file)
        note("shot \(name) -> \(file.path)")
    }

    private func attach(_ text: String, name: String) {
        let a = XCTAttachment(string: text)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        let file = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("salbloxshot-\(name).txt")
        try? text.write(to: file, atomically: true, encoding: .utf8)
    }

    private func gray(_ image: XCUIScreenshot, region: CGRect, scale: CGFloat) -> [UInt8]? {
        guard let full = image.image.cgImage else { return nil }
        let s = CGFloat(full.width) / max(image.image.size.width, 1)         // the shot is 2x/3x
        guard let band = full.cropping(to: CGRect(x: region.minX * s, y: region.minY * s,
                                                  width: region.width * s, height: region.height * s))
        else { return nil }
        let w = max(Int(region.width * scale), 8), h = max(Int(region.height * scale), 8)
        var buf = [UInt8](repeating: 0, count: w * h)
        guard let space = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2) else { return nil }
        let ok = buf.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w, space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            ctx.draw(band, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? buf : nil
    }

    /// Count pixels in `band` that differ by more than 8/255 between two full frames. Drawn at 1/3
    /// scale: enough to see a sway, cheap enough to run inside a UI test.
    private func pixelDiff(_ a: XCUIScreenshot, _ b: XCUIScreenshot, band: CGRect) -> (changed: Int, total: Int) {
        let scale: CGFloat = 1.0 / 3
        guard let ga = gray(a, region: band, scale: scale), let gb = gray(b, region: band, scale: scale) else {
            return (0, 0)
        }
        var changed = 0
        for i in 0..<min(ga.count, gb.count) where abs(Int(ga[i]) - Int(gb[i])) > 8 { changed += 1 }
        return (changed, ga.count)
    }
}
