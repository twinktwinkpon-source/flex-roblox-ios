import XCTest

/// The evidence lane: opens the app in a simulator, photographs the living character and the shop
/// shelf, and writes down measured frames — so a claim ("the avatar breathes", "the shelf fills the
/// sheet") can be checked from a PNG and from numbers instead of from a green build.
///
/// Run with `-only-testing:SalBloxUITests/SalBloxShots/testShelfAndIdle` (see salblox-shots.yml).
/// The workflow passes `BLOX_ME` (the name `GET /me` answers with), so the simulator starts as that
/// account instead of stopping on the first-launch name screen.
final class SalBloxShots: XCTestCase {
    let app = XCUIApplication()
    private var notes: [String] = []
    private var problems: [String] = []

    /// The 3D stage's place on this lane's 402×874 simulator, measured in every run since build 65
    /// (`avatar3D x0 y112 w402 h211`). The idle frames are cut from it without asking the app: a
    /// query into a re-dress blocks for 30 s and then fails the test, and the frames are the point.
    static let stageFrame = CGRect(x: 0, y: 112, width: 402, height: 211)

    override func setUp() {
        continueAfterFailure = true          // a failed check must not cost the screenshots
        var args = ["-uitest", "-uitest-me", "-autodraw"]
        if let me = ProcessInfo.processInfo.environment["BLOX_ME"], !me.isEmpty {
            args += ["-uitest-user", me]
        } else {
            problems.append("BLOX_ME was empty: the workflow could not read /me, so the app had no account to draw")
        }
        // The animation a real copied skin left on the saved profile. The owner's copy is a skin with
        // a locomotion pack on it, so this is seeded with the Ninja idle (658832408). The rule the
        // lane now proves: whatever that slot holds — an idle, a walk, a dance — it is KEPT on the
        // profile and NOT played, so the editor stands in the build's own idle while the clip waits
        // on the Animations shelf for a tap. probe.log's `anim: carried "…" — … → kept on profile,
        // editor stands default idle` line is where the diagnosis is read back.
        if let carry = ProcessInfo.processInfo.environment["BLOX_CARRY"], !carry.isEmpty {
            args += ["-uitest-carried", carry]
        }
        // …and the copy the owner made: the same `copyAvatar` the Edit profile screen runs, started
        // by the app at launch because the lane has no fingers. Its skin carries a real idle, so the
        // frames below are of a copied skin standing on the stand.
        if let copy = ProcessInfo.processInfo.environment["BLOX_COPY"], !copy.isEmpty {
            args += ["-uitest-copy", copy]
        }
        // `-autodraw` on purpose. Under `-uitest` the app refuses to draw a try-on by itself
        // (`Store.drawsOnItsOwn`), and that made the one-part wear unreachable in this lane: run 36
        // printed `part: bundle 192 as Left Leg only — wear part=30` and sent NOTHING, so `06c one
        // leg only` was a picture of a tile, not of a leg. The lane is the owner's phone here — it
        // taps a leg and the figure has to be re-drawn wearing it, which is what this flag allows.
        // The service the lane talks to. It used to be one box on the open internet
        // (`BloxAPI` in Info.plist), and since that box went down every frame of every build was
        // lost to it — run 35's probe.log says only `copying Stickmasterluke failed: Couldn't reach
        // Roblox`. The workflow starts `UITests/Fixture/server.py` on localhost, which replays the
        // answers that box gave while it was alive; the app renders them exactly as it always did.
        app.launchEnvironment["BLOX_API"] = ProcessInfo.processInfo.environment["BLOX_API"] ?? "http://127.0.0.1:8099"
        app.launchArguments = args
    }

    func testShelfAndIdle() throws {
        app.launch()
        let screen = app.windows.firstMatch.frame
        note("screen \(r(screen))")
        note("service \(ProcessInfo.processInfo.environment["BLOX_API"] ?? "http://127.0.0.1:8099") — the captured answers the workflow serves on the runner")
        XCTAssertTrue(app.buttons["tab-Me"].waitForExistence(timeout: 60), "the tab bar came up")

        // The runner is a two-core Intel VM drawing Metal in software: the first wear fetches and
        // parses a 5 MB OBJ (measured on run 39: 8.3 s fetch + 14.9 s parse, 34 s to the stage) on
        // top of the shelf's first paint, and ANY query fired into that storm dies with
        // "Failed to get matching snapshots: main thread busy for 30.0 s" — run 39 lost the whole
        // frame set at the first `avatar3D` query, and run 43 lost both tests the same way when the
        // parse took over two minutes. A fixed sleep cannot cover a 3 s parse and a 120 s one at
        // once, so the app beacons every figure it has FINISHED building to the fixture
        // (`Probe.stage` → `POST /stage`, `-uitest` only) and this waits for the builds to stop. No
        // accessibility traffic at all while it works.
        let built = waitForStage()
        let seen = stageBeacons()
        note("stage: \(seen.built) figure(s) built, version \(seen.builtVersion) drawn as \(seen.drawnVersion) — the app is \(built ? "done building" : "STILL building after 240 s")")
        if !built {
            problems.append("the app never stopped building the figure: no POST /stage arrived for 10 s after the copy")
        }
        sleep(3)

        // 1. The living character. The model has no skeleton, so the idle is node motion: the whole
        //    figure turns 1.2°/s, rolls ±2° about the chest, scales ±1.5 % and drifts sideways.
        //    Two frames 1.2 s apart must move real pixels inside the SceneKit view itself; 0 means
        //    the renderer never ticked (probe.log carries the "idle: N ticks in …" line either way).
        // The frames are measured on the stage's OWN place, not on an element query: asking for
        // `avatar3D` right after a re-dress is what timed out in runs 39, 43 and 44 ("main thread
        // busy for 30.0 s" while the app is still installing the copy), and a screenshot taken in
        // that window times out with it. On this lane's 402×874 simulator the stage has been
        // x0 y112 w402 h211 in every run, so the band is a constant here and the pixel checks below
        // are what prove a figure is really drawn in it; the ELEMENT is queried once the app is idle
        // (the shelf step) and its frame has to match this band.
        do {
            // The lane launches with the owner's own copy (`-uitest-copy`): the first look installs,
            // then the copied skin's look arrives with its own stance and the stage re-dresses. The
            // beacons above already waited for that re-dress to finish, so the frames below are the
            // copied skin STANDING, which is the thing the owner asked to see.
            let stage = Self.stageFrame
            note("stage: measuring x\(Int(stage.minX)) y\(Int(stage.minY)) \(Int(stage.width))×\(Int(stage.height)) — the layout's own place, not a query into a busy app")
            let band = stage.insetBy(dx: 6, dy: 6)
            // The mounted frame is taken now that the stage is settled, not the instant `avatar3D`
            // appears: run 41 asked for that first screenshot while the app's main thread was still
            // inside the parse and the runner gave up after 54 s ("Failed to get screenshot:
            // Timed out"). A settled stage is also the frame that is worth keeping.
            shot("00 avatar mounted")

            let a = capture()
            shot("01 idle a")
            sleep(1); usleep(200_000)
            let b = capture()
            shot("02 idle b")
            sleep(1); usleep(400_000)
            let c = capture()
            shot("03 idle c")

            // «Стоит в R6, анимации нет» is settled by watching the figure, not by two frames a breath
            // apart. The lean runs at 0.55 rad/s — 11.4 s a cycle — so a 2.6 s pair reads 0.7–1.3 % of
            // the band, and run 40's "8 s" frame read 1.7 % because 10.6 s is one WHOLE cycle: the
            // pose had come back to where it started. Two more frames ~2.8 s apart (a quarter cycle)
            // give four samples half a cycle wide; the travel is the spread of the head's own centre
            // across them, which no single gap can alias to zero.
            sleep(2); usleep(800_000)
            let d = capture()
            shot("03b idle wide")
            sleep(2); usleep(800_000)
            let e = capture()
            shot("03c idle wide 2")

            let first = pixelDiff(a, b, region: band)
            let long = pixelDiff(a, c, region: band)
            note("idle 1.2s: \(first.changed) of \(first.total) pixels moved")
            note("idle 2.6s: \(long.changed) of \(long.total) pixels moved")
            if long.total > 0 {
                let share = Double(long.changed) / Double(long.total)
                note(String(format: "idle 2.6s: %.1f%% of the avatar band moved (one pose + breathing)", share * 100))
                // The editor STANDS: the stance this build ships, one pose and a breath. A skin's clip
                // is kept on the profile and never bound by itself (build 61 played the Ninja's
                // locomotion clip and the owner's report was «всё кроме idle, танцует или бежит»), so
                // the ceiling is a stance's, not an authored clip's: a measured stance moves ~20 % of
                // the band (the turntable and the breath), while a walk or a dance moves the whole
                // silhouette — 62–68 % of the figure's height, and the emote 180° of swing. The sharp
                // checks are the crown/soles rows and the outline columns below; this is the backstop.
                if share > 0.40 {
                    problems.append(String(format: "the figure moved %.0f%% of the avatar band in 2.6 s — that is a walk or a dance, not a stance", share * 100))
                }
            }

            if first.total == 0 || long.total == 0 {
                problems.append("the avatar view could not be read from the screenshots")
            } else {
                // A still picture gives exactly 0, and a couple of antialiased edges are not an idle
                // either. The owner's complaint («стоит в R6, анимации нет») was measured at 3.16 % of
                // the height — on a phone that reads as bolted down — and the fixed stance moves the
                // head 6.9-9.1 % (tools/stance.py) and ~12-20 % of the avatar band here. So the floor
                // is 6 % of the band: a build that ships a statue again FAILS this run instead of
                // publishing quiet frames, which is exactly what the 0.5 % floor let happen for four
                // builds.
                let floor = long.total * 6 / 100
                if max(first.changed, long.changed) < floor {
                    problems.append("the character did not move: \(long.changed)/\(long.total) pixels changed over 2.6 s, under the 6 % a stance has to move")
                }
            }

            // Build 64's own report is the reason this is measured at all: it shipped a stance the
            // probe called 6.94 % of the height and the owner called «стоит в R6» — the head moved,
            // but nothing inside the silhouette did. So the frames are checked as PAIRS: a stance
            // that only differs because the turntable came round is a still picture with a rotating
            // camera, and that is exactly what a single first-vs-last diff cannot tell apart.
            var pairs: [(String, Int, Int)] = []
            for (lhs, rhs, label) in [(a, b, "a→b"), (b, c, "b→c"), (c, d, "c→d"), (d, e, "d→e")] {
                let d = pixelDiff(lhs, rhs, region: band)
                pairs.append((label, d.changed, d.total))
                guard d.total > 0 else { continue }
                let share = Double(d.changed) / Double(d.total) * 100
                if share < 1.5 {
                    problems.append(String(format: "idle frames %@ changed %.1f %% of the band (%d/%d) — under the 1.5 %% an articulated stance moves between two frames; the figure is holding one pose", label, share, d.changed, d.total))
                }
            }
            note("idle pairs: " + pairs.map {
                $0.2 > 0 ? String(format: "%@ %.1f %%", $0.0, Double($0.1) / Double($0.2) * 100) : "\($0.0) unreadable"
            }.joined(separator: ", ") + " — every consecutive pair moves, so the pose changes between frames and not only between the ends")

            // The owner's rule: it may breathe, it may not swing from side to side. Breathing changes
            // pixels on both halves of the figure; a roll moves one half and leaves the other, and a
            // slide moves the whole silhouette the same way. So the change has to be balanced.
            if let sides = pixelDiffSides(a, c, region: band), sides.left + sides.right > 200 {
                let share = Double(min(sides.left, sides.right)) / Double(sides.left + sides.right)
                note("idle balance: left \(sides.left) / right \(sides.right) — the smaller side is \(Int(share * 100))% of the motion")
                if share < 0.30 {
                    problems.append("the idle is one-sided (\(sides.left) px left, \(sides.right) px right): that is the character swaying, not breathing")
                }
            }

            // "Стоит на подиуме, не улетает" + "одна поза": the figure is in ONE pose and breathes in
            // it. The crown and the soles must be where they were (a root that is not planted lifts
            // the whole body; a dance moves both), and the silhouette's own left and right edges must
            // stay put too — a walk swings the arms and legs out of the outline, a breath does not.
            if let top = inkRows(a, region: band), let later = inkRows(c, region: band) {
                let crown = abs(top.top - later.top), soles = abs(top.bottom - later.bottom)
                note("stand: crown row \(top.top) → \(later.top) (Δ\(crown)), soles row \(top.bottom) → \(later.bottom) (Δ\(soles))")
                if crown > max(3, top.bottom / 12) {
                    problems.append("the figure left its stand: the crown moved \(crown) rows in 2.6 s (a stance breathes in one pose)")
                }
                if soles > 3 {
                    problems.append("the feet moved \(soles) rows — a stance's feet are planted")
                }
                if let edge = inkCols(a, region: band), let laterEdge = inkCols(c, region: band) {
                    let left = abs(edge.left - laterEdge.left), right = abs(edge.right - laterEdge.right)
                    note("pose: left edge \(edge.left) → \(laterEdge.left) (Δ\(left)), right edge \(edge.right) → \(laterEdge.right) (Δ\(right))")
                    if max(left, right) > max(4, (edge.right - edge.left) / 8) {
                        problems.append("the silhouette's outline changed by \(max(left, right)) columns in 2.6 s — that is a limb swinging, not one pose")
                    }
                } else {
                    problems.append("no silhouette columns could be measured in the avatar band")
                }

                // «Стоит в R6, анимации нет» is a claim about the HEAD, and the crown band this used
                // to measure was the top 26 % of the whole stage: the app draws its own UI panels
                // over the 3D view (profile top-left, Robux pill top-right), those never move, and
                // they carried most of the ink's weight — run 40 read 0.7 % for a stance the probe
                // measures at 6.9 %, and a later 4 % floor would have failed a moving figure.
                // Measure the FIGURE's own box instead: the largest contiguous run of columns that
                // changed between the first and the last frame (the figure is one block; the panels
                // are separate runs at the edges), then its top 30 % — the head — at full resolution.
                if let box = figureBox(a, e, band: band) {
                    let boxH = CGFloat(box.y1 - box.y0 + 1) * 3
                    let headRect = CGRect(x: band.minX + CGFloat(box.x0) * 3,
                                          y: band.minY + CGFloat(box.y0) * 3,
                                          width: CGFloat(box.x1 - box.x0 + 1) * 3,
                                          height: boxH * 0.30)
                    // The lean is head OVER feet, not the head's absolute column: the turntable
                    // yaws 1.2°/s and the figure is asymmetric (antlers, wings), so its ink centre
                    // drifts a few pixels just by turning. Measured relative to the soles — which
                    // the crown/soles rows above say are planted — a sway stands out.
                    let footRect = CGRect(x: headRect.minX, y: band.minY + CGFloat(box.y0) * 3 + boxH * 0.85,
                                          width: headRect.width, height: boxH * 0.15)
                    note("figure box: columns \(box.x0)…\(box.x1) of \(Int(band.width / 3)), rows \(box.y0)…\(box.y1) at 1/3 scale — the run that moved")
                    let samples: [(String, XCUIScreenshot)] = [("a", a), ("b", b), ("c", c), ("d", d), ("e", e)]
                    // The head's shift is measured by matching the head window against frame a, not
                    // by an ink centroid: a centroid inside a window fitted to the figure is pinned by
                    // whatever is clipped at its edges — run 49 read 1.9 % of the height for a pose
                    // the probe measures at 6.75 %, while cross-correlation of the same frames reads
                    // ~9 %. bestShift answers in points.
                    var lines: [String] = [], leans: [Double] = [], feet: [Double] = []
                    for (name, frame) in samples {
                        guard let hs = bestShift(a, frame, region: headRect),
                              let fs = bestShift(a, frame, region: footRect) else { continue }
                        let lean = hs - fs
                        lines.append(String(format: "%@ %+.1f", name, lean))
                        leans.append(lean)
                        feet.append(fs)
                    }
                    if let lo = leans.min(), let hi = leans.max(), leans.count >= 3 {
                        let travel = (hi - lo) / Double(band.height) * 100
                        // The same 8 px in the owner's unit: a share of the FIGURE's height, which is
                        // the unit `stance: idle` prints, so the report and the probe can be read
                        // against each other instead of against two different denominators.
                        let ofFigure = boxH > 0 ? (hi - lo) / Double(boxH) * 100 : 0
                        let footTravel = (feet.max() ?? 0) - (feet.min() ?? 0)
                        let spanned = pixelDiff(a, e, region: band)
                        let share = spanned.total > 0 ? Double(spanned.changed) / Double(spanned.total) * 100 : 0
                        note(String(format: "head over feet across %d frames (pt: %@): travel %.1f pt = %.1f %% of the band = %.1f %% of the figure's own height, the feet themselves moved %.1f pt, %.1f %% of the band's pixels changed — the pose changes between frames, not only the breathing",
                                    leans.count, lines.joined(separator: ", "), hi - lo, travel, ofFigure, footTravel, share))
                        // A frozen figure leans by nothing at all: the head keeps its column over the
                        // soles frame after frame, however the turntable happens to be turned. The
                        // stance's own 4.0° lean moves the crown ~10 pt over half a cycle (measured on
                        // run 42's five frames), so 2.5 % of the band is a floor noise cannot reach.
                        if travel < 2.5 {
                            problems.append(String(format: "the head does not move over the feet across %.1f s (%.1f pt = %.1f %% of the band, leaning %@) — that is the frozen stance the owner called R6", 8.4, hi - lo, travel, lines.joined(separator: ", ")))
                        }
                        // …and in the unit the owner reads: under 3 % of the figure is the build-64
                        // statue (it measured 3.16 % of the band, ~7 % of the figure, with no
                        // articulation at all). This is the number that has to stay off the floor.
                        if ofFigure < 3 {
                            problems.append(String(format: "the head travels %.1f %% of the figure's height over 8.4 s — under the 3 %% floor, i.e. the build-64 statue in the owner's own unit", ofFigure))
                        }
                    } else {
                        problems.append("the head could not be found in the figure for enough frames — nothing to measure")
                    }
                } else {
                    problems.append("nothing in the avatar band changed between the first and the last idle frame — the figure is frozen")
                }
            } else {
                problems.append("no silhouette found in the avatar band: the ink rows could not be measured")
            }

            // The stage must show a character, not an empty gradient: an empty band is one flat colour.
            if let stats = bandStats(a, region: band) {
                note(String(format: "avatar band mean %.1f sd %.1f", stats.mean, stats.sd))
                if stats.sd < 2 {
                    problems.append(String(format: "the avatar band is flat (sd %.1f) — no model is drawn there", stats.sd))
                }
            }
            // A headless figure is still "not flat" as a whole, so the crown is measured on its own:
            // the top of the head is the only thing up there, and a model that came back without one
            // leaves the studio gradient behind (sd ~1-2, no structure at all).
            let crown = CGRect(x: band.minX + band.width * 0.2, y: band.minY + 2,
                               width: band.width * 0.6, height: band.height * 0.18)
            if let s = bandStats(a, region: crown) {
                note(String(format: "crown mean %.1f sd %.1f (a head has structure here)", s.mean, s.sd))
                if s.sd < 2.5 {
                    problems.append(String(format: "the crown of the avatar band is empty (sd %.1f) — the figure may have no head", s.sd))
                }
            }
        }

        // Now that the app is idle, prove the stage this band stands for is really on screen: the
        // query that could not be made while it was building is cheap here, and its frame has to be
        // the band the frames above were measured in.
        let stageView = any("avatar3D")
        if stageView.waitForExistence(timeout: 60) {
            let f = stageView.frame
            note("stage element: \(r(f)) — the idle frames measured x\(Int(Self.stageFrame.minX)) y\(Int(Self.stageFrame.minY)) \(Int(Self.stageFrame.width))×\(Int(Self.stageFrame.height))")
            if abs(f.minY - Self.stageFrame.minY) > 8 || abs(f.height - Self.stageFrame.height) > 8 {
                problems.append("the 3D stage is at \(r(f)), not where the idle frames were measured — those frames are of something else")
            }
        } else {
            problems.append("no avatar3D element once the app was idle: the idle frames may be of something else")
        }

        // 2. The shelf: does the grid actually fill the sheet, or only a strip of it?
        //    The simulator draws in software and answers an accessibility snapshot slowly while ~40
        //    tiles are still pulling their art through the service, so this waits generously: a
        //    query that runs out of time is a slow renderer, not a broken shelf.
        sleep(8)
        let tile = app.buttons["catalogItem"].firstMatch
        if tile.waitForExistence(timeout: 180) {
            sleep(2)
            shot("04 shelf")
            let handle = any("sheetHandle"), strip = app.buttons["cat-All"]
            let tiles = app.buttons.matching(identifier: "catalogItem")
            note("tiles \(tiles.count)")
            note("handle \(r(handle.frame))")
            note("cat-All \(r(strip.frame))")
            for i in 0..<min(tiles.count, 6) { note("tile[\(i)] \(r(tiles.element(boundBy: i).frame))") }
            if let firstTile = firstVisible(tiles) {
                if strip.exists, firstTile.minY < strip.frame.maxY {
                    problems.append("the first tile starts at y=\(Int(firstTile.minY)), above the tab strip's bottom \(Int(strip.frame.maxY)) — the grid paints under the strip")
                }
                if firstTile.height < 70 {
                    problems.append("the first tile is only \(Int(firstTile.height))pt tall — the grid is clipped to a strip")
                }
                note("first visible tile \(r(firstTile))")
            } else {
                problems.append("no hittable tile on the shelf")
            }
            // Where the resting edge is, measured before anything is dragged: the down pull below is
            // only "back to rest" if it is compared with this number and not with a guess.
            var restY: CGFloat = -1
            if handle.exists {
                // Pull it like a finger would: a tap is not a sheet gesture, and the old check tapped.
                // 320 pt is further than the travel to the 92 % edge, so the rubber band is exercised
                // as well — past the end the sheet must still follow the finger a little, then settle.
                restY = handle.frame.minY
                let start = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                start.press(forDuration: 0.2, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -320)),
                            withVelocity: .fast, thenHoldForDuration: 0.05)
                sleep(2)
                shot("05 shelf raised")
                if let f = firstVisible(tiles) { note("raised: first tile \(r(f))") }
                // 92 % of the screen: the sheet's top edge is the handle's own top, so the share of
                // the screen below it is the share the owner asked to see filled. The floor is 91.5 %
                // — anything short of 92 % by more than half a point is the cap he complained about.
                let sheetTop = handle.frame.minY - 8
                let share = (screen.maxY - sheetTop) / screen.height
                note(String(format: "raised sheet covers %.1f%% of the screen (top y=%.0f)", Double(share * 100), Double(sheetTop)))
                if share < 0.915 {
                    problems.append(String(format: "the raised sheet covers only %.1f%% of the screen", Double(share * 100)))
                }
                // The travel itself, which is what "не едет до конца" was about: a sheet whose
                // maxLift collapsed to its floor moved 8 pt and still covered 92 % only because the
                // finger rubber-banded past the end. 150 pt is a real move on a phone screen.
                let travel = restY - sheetTop
                note(String(format: "raised travel %.0f pt (rest y=%.0f, raised y=%.0f)", Double(travel), Double(restY), Double(sheetTop)))
                if travel < 150 {
                    problems.append(String(format: "the raised sheet travelled only %.0f pt — the edge it settles on is not a real raise", Double(travel)))
                }
            } else {
                problems.append("no sheet handle")
            }

            // 2b. Back down before touching the header again: the next checks tap the segmented
            //     control and the shelf tabs, and the raised edge is not where they live.
            // The check the owner asked for: a pull DOWN reaches rest, and the app is left in the
            // resting state (before this it was never measured — a sheet that stopped short, or one
            // that sat at rest with `raised` still true and the tab bar hidden, both passed silently).
            if handle.exists, restY > 0 {
                let down = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                down.press(forDuration: 0.2, thenDragTo: down.withOffset(CGVector(dx: 0, dy: 320)),
                           withVelocity: .fast, thenHoldForDuration: 0.05)
                sleep(2)
                let gap = handle.frame.minY - restY
                note(String(format: "pull down: the edge came back to y=%.0f (rest %.0f, off by %.0f pt)",
                            Double(handle.frame.minY), Double(restY), Double(gap)))
                if abs(gap) > 8 {
                    problems.append(String(format: "the pull down left the sheet %.0f pt away from its resting edge — it does not reach rest", Double(gap)))
                }
                let bar = app.buttons["tab-Me"]
                if bar.exists {
                    let barY = bar.frame.midY
                    note(String(format: "pull down: the tab bar is back at y=%.0f", Double(barY)))
                }
            }

            // 2c. The pull the owner could not find ("до конца шторку не могу отпустить"): drag the
            //     ITEMS, not the handle, up from the top of the list — the sheet has to follow. Before
            //     this, every upward drag on the grid was handed to the scroll and the sheet never
            //     moved, so a finger on the items could not raise it at all.
            if handle.exists, let first = firstVisible(tiles) {
                let window = app.windows.firstMatch
                let grab = window.coordinate(withNormalizedOffset: .zero)
                    .withOffset(CGVector(dx: first.midX, dy: first.midY))
                let restLow = handle.frame.minY
                grab.press(forDuration: 0.15, thenDragTo: grab.withOffset(CGVector(dx: 0, dy: -240)),
                           withVelocity: .fast, thenHoldForDuration: 0.05)
                sleep(2)
                let lifted = restLow - handle.frame.minY
                note(String(format: "list pull: the sheet rose %.0f pt from a drag on the items", Double(lifted)))
                if lifted < 150 {
                    problems.append(String(format: "dragging the items up lifted the sheet only %.0f pt — the grid still owns every upward drag", Double(lifted)))
                }
                shot("05b list pull")
                let back = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                back.press(forDuration: 0.2, thenDragTo: back.withOffset(CGVector(dx: 0, dy: 320)),
                           withVelocity: .fast, thenHoldForDuration: 0.05)
                sleep(2)
            }

            // 3. The art inside the tiles: a loaded product image has structure, an empty tile is a
            //    flat rectangle. Every visible tile's picture area is read from the shot itself and
            //    most of them must have structure — a shelf of placeholders means the picture never
            //    arrived (the phone cannot reach rbxcdn, so it should come through the service).
            let screenFrame = app.windows.firstMatch.frame
            var sds: [String] = [], drawn = 0
            for t in tiles.allElementsBoundByIndex.prefix(6) {
                let f = t.frame
                // Only tiles actually on screen: an off-screen frame has no activation point and
                // asking whether it is hittable raises "Activation point invalid and no suggested
                // hit points". The grid has rows below the fold.
                guard f.width > 20, f.height > 20,
                      f.minY > screenFrame.minY + 40, f.maxY < screenFrame.maxY - 40 else { continue }
                let art = CGRect(x: f.minX + 6, y: f.minY + 6,
                                 width: f.width - 12, height: f.width - 12)
                guard let stats = bandStats(capture(), region: art) else { continue }
                sds.append(String(format: "%.1f", stats.sd))
                if stats.sd >= 6 { drawn += 1 }
            }
            note("tile art sd [\(sds.joined(separator: ", "))] — \(drawn)/\(sds.count) loaded")
            if sds.isEmpty {
                problems.append("no tile picture could be measured")
            } else if drawn * 2 < sds.count {
                problems.append("only \(drawn) of \(sds.count) tiles have art — the pictures did not load")
            }
        } else {
            problems.append("the shop never served a tile (/search did not answer)")
        }

        // 4. Body parts. "Korblox — only the legs" came from a slot table that could not tell a leg
        //    from a torso: the Body shelf now has one slot per R15 part, and both legs have to be on it.
        sleep(2)
        let customize = app.buttons["tab-Customize"]
        if customize.waitForExistence(timeout: 30) {
            customize.tap(); sleep(3)
            if !app.buttons["shelf-Body"].waitForExistence(timeout: 12) {
                note("customize: the first tap did not switch the shelf — tapping again")
                customize.tap(); sleep(3)
            }
            let body = app.buttons["shelf-Body"]
            if body.waitForExistence(timeout: 25) {
                body.tap(); sleep(3)
                shot("06 body parts")
                let wanted = ["Full Body", "Torso", "Left Arm", "Right Arm", "Left Leg", "Right Leg"]
                let have = wanted.map { ($0, app.buttons["slot-\($0)"].exists) }
                note("body slots: " + have.map { "\($0.0)\($0.1 ? " ok" : " MISSING")" }.joined(separator: ", "))
                let missing = have.filter { !$0.1 }.map { $0.0 }
                if !missing.isEmpty {
                    problems.append("the Body shelf has no slot for \(missing.joined(separator: ", "))")
                }

                // 4b. The part's own shelf. A leg slot has to offer the leg assets AND the body
                //     packages that carry one — Korblox is a package, and the old screen filed it
                //     where the umbrella type happened to land. An empty "No Left Legs" is the bug.
                let leftLeg = app.buttons["slot-Left Leg"]
                if leftLeg.exists {
                    // The slot strip scrolls too: Left Leg sits past the right edge of the screen.
                    // `isHittable` must NOT be asked on an off-screen element — it raises
                    // "Activation point invalid and no suggested hit points" and kills the run — so the
                    // scroll is decided by the frame.
                    let strip = app.scrollViews["slotRow"]
                    var walks = 0
                    while leftLeg.frame.maxX > app.windows.firstMatch.frame.maxX - 8, walks < 4, strip.exists {
                        strip.swipeLeft()
                        sleep(1)
                        walks += 1
                    }
                    leftLeg.tap(); sleep(2)
                    let offered = app.buttons.matching(identifier: "catalogItem").firstMatch
                    let empty = any("slotEmpty")
                    if offered.waitForExistence(timeout: 45) {
                        let n = app.buttons.matching(identifier: "catalogItem").count
                        note("left leg: \(n) items offered")
                        shot("06b left leg")

                        // 4c. The package as ONE part. Korblox is a body PACKAGE: tapped from the Left Leg
                        //     slot it has to ask for that leg only, and the torso, the arms and the other
                        //     leg stay as they were. `probe.log` then carries the app's own line
                        //     (`part: bundle 244 as Left Leg only — wear part=30, …`) and the service's
                        //     answer (`wear: bundle 244 part=30 -> asset 77518696 (type 30)`), which is
                        //     how the owner sees the leg without opening the phone's container.
                        //
                        //     Run 34 got as far as "6 items offered" and tapped nothing: the sheet rests
                        //     with its first row half under the tab bar (the tile began at y=763 in an 874
                        //     screen, 190 pt tall), and `isHittable` must never be asked off screen. So the
                        //     sheet is raised with the handle the owner drags, and the tap takes the first
                        //     tile that is fully inside the window — the mechanism is what is on trial
                        //     here, and the note names which package was used.
                        let packages = app.buttons.matching(identifier: "catalogItem")
                        let window = app.windows.firstMatch.frame
                        func pickable() -> XCUIElement? {
                            packages.allElementsBoundByIndex.first { tile in
                                let f = tile.frame
                                return f.height > 1 && f.minY > window.minY + 40 && f.maxY < window.maxY - 40
                            }
                        }
                        var row = pickable()
                        if row == nil, any("sheetHandle").exists {
                            let grab = any("sheetHandle").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                            grab.press(forDuration: 0.2, thenDragTo: grab.withOffset(CGVector(dx: 0, dy: -300)),
                                       withVelocity: .fast, thenHoldForDuration: 0.05)
                            sleep(2)
                            row = pickable()
                            note("left leg: the row sat under the tab bar — raised the sheet, row now \(r(row?.frame ?? .zero))")
                        }
                        if let row {
                            let names = packages.allElementsBoundByIndex.prefix(4).map(\.label).joined(separator: " | ")
                            note("left leg: tapping \"\(row.label)\" (row: \(names)) — the probe log names the part it sent")
                            // The figure has to RE-DRAW wearing that one leg: the tap is only a trial
                            // until the app asks the service for the outfit (`POST /look` with
                            // `part: 30`) and installs what comes back. Run 36 printed the part line
                            // and never sent the request, and `06c` was a picture of a tile — so the
                            // frame before and the frame after are measured now.
                            let wornBefore = capture()
                            row.tap()
                            sleep(16)
                            shot("06c one leg only")
                            let wornAfter = capture()
                            let figure = Self.stageFrame.insetBy(dx: 6, dy: 6)
                            let worn = pixelDiff(wornBefore, wornAfter, region: figure)
                            if worn.total > 0 {
                                let share = Double(worn.changed) / Double(worn.total)
                                note(String(format: "left leg: the figure re-dressed on the tap — %.1f %% of the avatar band changed (one leg, the rest of the body kept)", share * 100))
                                if share < 0.02 {
                                    problems.append(String(format: "the one-part wear was asked for but the figure never re-dressed (%.1f %% of the band changed)", share * 100))
                                }
                            }
                        } else {
                            problems.append("the Left Leg slot has a shelf but no tile could be tapped — the one-part wear is unproven")
                        }
                    } else if empty.exists {
                        problems.append("the Left Leg slot offers nothing: neither a leg asset nor a body package is pickable there")
                    } else {
                        problems.append("the Left Leg slot never loaded its shelf")
                    }
                } else {
                    problems.append("the Body shelf has no Left Leg slot")
                }
            } else {
                problems.append("the Body shelf never appeared (no shelf-Body button)")
            }
        } else {
            problems.append("no Customize tab: the body part slots could not be checked")
        }

        finish()
    }

    /// The Animations shelf, in its own launch.
    ///
    /// It used to be the last section of the test above, and on this runner it died there with
    /// "Failed to get matching snapshots: Timed out while evaluating UI query" — the accessibility
    /// query fired while the app's main thread was still laying the panel out on top of a copied
    /// skin's re-dress. A fresh launch with nothing else driven leaves a much smaller tree, and the
    /// profile on disk is now the copied one, so the shelf opens on the stance that copy carried.
    func testZAnimationsShelf() {
        // The fixture's build counter is cumulative, so the number seen BEFORE this launch is the
        // baseline: wait for one more build and 8 s of silence, i.e. this launch's own re-dress is
        // finished. A query into that storm is what killed the old position of this section.
        let before = stageBeacons().built
        app.launch()
        XCTAssertTrue(app.buttons["tab-Me"].waitForExistence(timeout: 60), "the tab bar came up")
        let builtHere = waitForStage(minCount: max(before, 0) + 1, quiet: 8, timeout: 180)
        note("stage: the second launch built \(stageBeacons().built - before) figure(s) — \(builtHere ? "done" : "STILL building after 180 s")")
        if !builtHere {
            problems.append("the second launch never stopped building the figure")
        }
        let customize = app.buttons["tab-Customize"]
        if customize.waitForExistence(timeout: 40) {
            customize.tap(); sleep(4)
        } else {
            problems.append("no Customize tab on the second launch")
        }
        let animations = app.buttons["shelf-Animations"]
        if animations.waitForExistence(timeout: 30) {
            let strip = app.scrollViews["shelfTabs"]
            var tries = 0
            while animations.frame.maxX > app.windows.firstMatch.frame.maxX - 8, tries < 4, strip.exists {
                strip.swipeLeft()
                sleep(1)
                tries += 1
            }
            animations.tap()
            sleep(10)
            let firstChoice = app.buttons.matching(identifier: "animationChoice").firstMatch
            _ = firstChoice.waitForExistence(timeout: 60)
            sleep(2)
            shot("07 animations")
            let now = any("animationNow")
            let choices = app.buttons.matching(identifier: "animationChoice")
            note("animations: playing line=\(now.exists) packages=\(choices.count)")
            if !now.exists { problems.append("the Animations shelf shows no playing line") }
            if choices.count == 0 { problems.append("the Animations shelf listed no animation packages") }
            if now.exists {
                let line = now.label.replacingOccurrences(of: "\n", with: " ")
                note("animations: playing \"\(line)\"")
                // The owner's rule, made checkable: the editor STANDS in the idle this build ships
                // while the copied skin's clip waits in the list. Build 61 put that clip on the rig
                // as authored and the report was «всё кроме idle, танцует или бежит»; a carried clip
                // is now kept on the profile and never bound by itself.
                if !line.contains("Rthro idle") {
                    problems.append("the editor is not standing in the build's Rthro idle (\"\(line)\") — a skin's clip is on the rig")
                }
                if line.contains("bones ·") {
                    problems.append("a clip is bound in the editor (\"\(line)\") — a skin's animation has to wait for a tap")
                }
            }
            // …and the clip is still one tap away: that is the other half of the rule.
            let skinChips = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "lookAnimation-"))
            note("animations: skin clips listed \(skinChips.count)")
            if skinChips.count == 0 {
                problems.append("the copied skin's clips are not listed on the Animations shelf — the owner cannot pick one")
            }
            if skinChips.count > 0 {
                let chip = skinChips.element(boundBy: 0)
                // Never ask an off-screen element whether it is hittable — it raises "Activation point
                // invalid and no suggested hit points" and kills the run.
                if chip.frame.minY > 0, chip.frame.maxY < app.windows.firstMatch.frame.maxY - 40 {
                    let before = now.label
                    note("animations: tapping the skin's own clip — \(chip.label)")
                    chip.tap()
                    var played = false
                    for _ in 0..<25 {
                        sleep(1)
                        if any("animationNow").label != before { played = true; break }
                    }
                    let applied = any("animationNow").label.replacingOccurrences(of: "\n", with: " ")
                    // "the line changed" is not the same claim as "a clip is on the rig": run 36
                    // reported `plays when picked` while the line said `Rthro idle, The stance this
                    // build ships with` — the carried clip had been refused, the shelf rewrote its own
                    // subtitle, and the tap had put nothing on the figure. A picked clip's line names
                    // its bones and its length (`… · 16 bones · 1 s · loops`), so that is the test.
                    let bound = applied.contains("bones ·")
                    let verdict = (played && bound) ? "plays when picked" : "DID NOT play when picked"
                    note("animations: the skin's clip " + verdict + " — \"" + applied + "\"")
                    shot("07b skin clip picked")
                    if !(played && bound) {
                        problems.append("picking the skin's own clip on the shelf did not put it on the rig (\"\(applied)\")")
                    }
                }
            }

            if choices.count > 0 {
                let before = now.label
                var pick: XCUIElement?
                for i in 0..<min(choices.count, 6) {
                    let c = choices.element(boundBy: i)
                    if !c.label.hasSuffix(", playing") { pick = c; break }
                }
                if let pick {
                    note("animations: picking \(pick.label)")
                    pick.tap()
                    var changed = false
                    for _ in 0..<25 {
                        sleep(1)
                        if any("animationNow").label != before { changed = true; break }
                    }
                    let after = any("animationNow").label.replacingOccurrences(of: "\n", with: " ")
                    note("animations: playing line \(changed ? "changed" : "UNCHANGED") — \"\(after)\"")
                    shot("08 animation applied")
                    if !changed { problems.append("picking an animation package did not change what the character plays") }
                } else {
                    note("animations: every listed package is already playing")
                }

                // The pick above is a person's tap and is allowed to dance — that path is not
                // touched. But the run must not end with the character dancing: the owner's rule is
                // that the figure in the editor STANDS, so put the build's own stance back.
                let reset = app.buttons["animationReset"]
                if reset.exists, reset.frame.maxY < app.windows.firstMatch.frame.maxY - 40 {
                    reset.tap()
                    sleep(3)
                    let back = any("animationNow").label.replacingOccurrences(of: "\n", with: " ")
                    note("animations: back to the stance — \"\(back)\"")
                    shot("08b back to the stance")
                    if !back.contains("Rthro idle") {
                        problems.append("the Rthro idle row did not put the stance back (\"\(back)\")")
                    }
                } else {
                    problems.append("the Rthro idle row is not reachable on the Animations shelf")
                }
            }
        } else {
            problems.append("no Animations shelf tab")
        }

        finish("report-animations")
    }

    /// The report, its attachment and the one assertion every test ends with.
    private func finish(_ reportName: String = "report") {
        let report = (["=== SalBlox shots run ==="] + notes + problems.map { "PROBLEM: " + $0 }).joined(separator: "\n")
        print(report)
        attach(report, name: reportName)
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

    /// What the app has built, asked of the fixture — plain HTTP from the runner, no accessibility
    /// traffic. `built` is the number of figures, `builtVersion`/`drawnVersion` the versions of the
    /// last build and of the last frame DRAWN after one. (-1, -1, -1) when it cannot be reached.
    private func stageBeacons() -> (built: Int, builtVersion: Int, drawnVersion: Int) {
        let base = ProcessInfo.processInfo.environment["BLOX_API"] ?? "http://127.0.0.1:8099"
        guard let url = URL(string: base + "/stage") else { return (-1, -1, -1) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 4
        var count = -1, built = -1, drawn = -1
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { data, _, _ in
            if let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let n = json["count"] as? Int, let b = json["built"] as? Int, let d = json["drawn"] as? Int {
                count = n; built = b; drawn = d
            }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 6)
        return (count, built, drawn)
    }

    /// Wait until the app has built at least two figures (the first look, then the copied skin's
    /// re-dress) and has not built one for 10 s. `-uitest-copy` makes exactly those, and the extra
    /// swaps that follow come within the same second, so silence is the app being finished — which
    /// is the only moment a UI query is safe on a runner whose main thread is inside the parse.
    @discardableResult
    private func waitForStage(minCount: Int = 2, quiet: TimeInterval = 10, timeout: TimeInterval = 240) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        var last = stageBeacons()
        var still = Date()
        while Date() < deadline {
            sleep(2)
            let now = stageBeacons()
            if now != last { last = now; still = Date(); continue }
            // A build with no frame drawn after it means the main run loop is still inside the dress
            // (the display link lives on it), and a query into that window times out — run 44's
            // beacons stopped at 18:31:29 while the app did not draw again until 18:32:23.
            if now.built >= minCount, now.drawnVersion >= now.builtVersion, now.builtVersion >= 0,
               Date().timeIntervalSince(still) >= quiet { return true }
        }
        return false
    }

    /// A frame straight off the simulator's display, not the app's own accessibility snapshot.
    ///
    /// `app.screenshot()` asks the APP for a snapshot, and run 41 died on the first one it asked for:
    /// "Failed to get screenshot: Timed out while requesting screenshot", 54 s into the call, because
    /// the app's main thread was still inside the 5 MB OBJ parse. `XCUIScreen` captures from the
    /// runner's side, so a busy app cannot time the frame out — the frames are the point of this lane.
    private func capture() -> XCUIScreenshot {
        XCUIScreen.main.screenshot()
    }

    private func shot(_ name: String) {
        let shot = capture()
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
    private func pixelDiff(_ a: XCUIScreenshot, _ b: XCUIScreenshot, region: CGRect) -> (changed: Int, total: Int) {
        let scale: CGFloat = 1.0 / 3
        guard let ga = gray(a, region: region, scale: scale), let gb = gray(b, region: region, scale: scale) else {
            return (0, 0)
        }
        var changed = 0
        for i in 0..<min(ga.count, gb.count) where abs(Int(ga[i]) - Int(gb[i])) > 8 { changed += 1 }
        return (changed, ga.count)
    }

    /// Changed pixels on the left and on the right half of a region: a figure that breathes changes
    /// both halves, one that sways changes mostly one.
    private func pixelDiffSides(_ a: XCUIScreenshot, _ b: XCUIScreenshot, region: CGRect) -> (left: Int, right: Int)? {
        let scale: CGFloat = 1.0 / 3
        guard let ga = gray(a, region: region, scale: scale), let gb = gray(b, region: region, scale: scale) else { return nil }
        let w = max(Int(region.width * scale), 2), h = max(Int(region.height * scale), 2)
        guard w * h <= min(ga.count, gb.count) else { return nil }
        var left = 0, right = 0
        for y in 0..<h {
            for x in 0..<w {
                let i = y * w + x
                guard abs(Int(ga[i]) - Int(gb[i])) > 8 else { continue }
                if x < w / 2 { left += 1 } else { right += 1 }
            }
        }
        return (left, right)
    }

    /// The rows of a region that hold the figure: a row whose brightness varies across it is the
    /// character's silhouette (or its shadow), while the studio backdrop behind it is a smooth
    /// vertical gradient. Returns the first and the last such row, in the region's own pixels at the
    /// 1/3 scale `pixelDiff` uses — the crown and the soles, which is what "it stands on the stand"
    /// is a claim about.
    private func inkRows(_ image: XCUIScreenshot, region: CGRect) -> (top: Int, bottom: Int)? {
        let scale: CGFloat = 1.0 / 3
        guard let g = gray(image, region: region, scale: scale), !g.isEmpty else { return nil }
        let w = max(Int(region.width * scale), 2), h = max(Int(region.height * scale), 2)
        guard w * h <= g.count else { return nil }
        var top = -1, bottom = -1
        for y in 0..<h {
            var lo = 255, hi = 0
            for x in 0..<w {
                let v = Int(g[y * w + x])
                if v < lo { lo = v }
                if v > hi { hi = v }
            }
            if hi - lo > 24 {                 // structure, not a gradient
                if top < 0 { top = y }
                bottom = y
            }
        }
        return top >= 0 && bottom > top ? (top, bottom) : nil
    }

    /// The horizontal shift, in POINTS, that lines `later` up with `earlier` over `region`: a
    /// brute-force search of ±20 pt evaluated on every third pixel at the screenshot's own resolution.
    ///
    /// The idle's lean is a rigid sideways move of the whole figure about the soles, so matching the
    /// head window against the first frame reads the lean itself — a pixel that belongs to the head
    /// ends up one shift away. An ink centroid does not: inside a window fitted to the figure its
    /// edges clip whatever swings out, which is why run 49 reported 1.9 % of the height for a pose
    /// `stance: idle` measures at 6.75 % and this reads ~9 %.
    private func bestShift(_ earlier: XCUIScreenshot, _ later: XCUIScreenshot, region: CGRect, maxPt: CGFloat = 20) -> Double? {
        let scale: CGFloat = 3
        guard let ga = gray(earlier, region: region, scale: scale),
              let gb = gray(later, region: region, scale: scale), !ga.isEmpty else { return nil }
        let w = max(Int(region.width * scale), 2), h = max(Int(region.height * scale), 2)
        guard w * h <= min(ga.count, gb.count) else { return nil }
        let maxS = Int(maxPt * scale)
        guard w > 2 * maxS + 8, h > 2 else { return nil }
        var bestValue = Double.greatestFiniteMagnitude, bestS = 0
        for s in -maxS...maxS {
            var total = 0.0, n = 0
            var y = 0
            while y < h {
                var x = maxS
                while x < w - maxS {
                    total += Double(abs(Int(ga[y * w + x]) - Int(gb[y * w + x + s])))
                    n += 1
                    x += 3
                }
                y += 3
            }
            if n > 0 {
                let v = total / Double(n)
                if v < bestValue { bestValue = v; bestS = s }
            }
        }
        return Double(bestS) / Double(scale)
    }

    /// The figure's own box inside the band, in the 1/3-scale pixels the pixel helpers use: the
    /// largest contiguous run of columns that changed between two frames, and the rows that run
    /// covers. The app paints its own UI over the 3D view (profile panel top-left, Robux pill
    /// top-right, undo bottom-left); those panels never change, so they are separate runs at the
    /// edges, while the figure — breath, lean, turntable — is one block in the middle.
    private func figureBox(_ a: XCUIScreenshot, _ e: XCUIScreenshot, band: CGRect) -> (x0: Int, x1: Int, y0: Int, y1: Int)? {
        let scale: CGFloat = 1.0 / 3
        guard let ga = gray(a, region: band, scale: scale), let ge = gray(e, region: band, scale: scale) else { return nil }
        let w = max(Int(band.width * scale), 2), h = max(Int(band.height * scale), 2)
        guard w * h <= min(ga.count, ge.count) else { return nil }
        var rows = [[Int]](repeating: [], count: w)
        for y in 0..<h {
            for x in 0..<w {
                let i = y * w + x
                if abs(Int(ga[i]) - Int(ge[i])) > 8 { rows[x].append(y) }
            }
        }
        var bestX0 = -1, bestX1 = -1, x = 0
        while x < w {
            if rows[x].isEmpty { x += 1; continue }
            let start = x
            while x < w && !rows[x].isEmpty { x += 1 }
            if bestX0 < 0 || (x - start) > (bestX1 - bestX0 + 1) { bestX0 = start; bestX1 = x - 1 }
        }
        // Fewer than 8 columns of change is a tile repainting, not a figure.
        guard bestX0 >= 0, bestX1 - bestX0 >= 7 else { return nil }
        var y0 = h, y1 = -1
        for c in bestX0...bestX1 {
            for y in rows[c] { if y < y0 { y0 = y }; if y > y1 { y1 = y } }
        }
        return y1 > y0 ? (bestX0, bestX1, y0, y1) : nil
    }

    /// The columns of a region that hold the figure, the same way `inkRows` finds the rows: a column
    /// whose brightness varies down it is the character (or its shadow), a backdrop column is one
    /// flat value. Returns the first and the last such column, so "one pose" can be a measurement —
    /// a walk or a dance swings a limb out of the outline, a breath stays inside it.
    private func inkCols(_ image: XCUIScreenshot, region: CGRect) -> (left: Int, right: Int)? {
        let scale: CGFloat = 1.0 / 3
        guard let g = gray(image, region: region, scale: scale), !g.isEmpty else { return nil }
        let w = max(Int(region.width * scale), 2), h = max(Int(region.height * scale), 2)
        guard w * h <= g.count else { return nil }
        var left = -1, right = -1
        for x in 0..<w {
            var lo = 255, hi = 0
            for y in 0..<h {
                let v = Int(g[y * w + x])
                if v < lo { lo = v }
                if v > hi { hi = v }
            }
            if hi - lo > 24 {
                if left < 0 { left = x }
                right = x
            }
        }
        return left >= 0 && right > left ? (left, right) : nil
    }

    /// Mean brightness and standard deviation of a region: a drawn character has structure, an empty
    /// gradient is nearly uniform.
    private func bandStats(_ image: XCUIScreenshot, region: CGRect) -> (mean: Double, sd: Double)? {
        guard let g = gray(image, region: region, scale: 1.0 / 3), !g.isEmpty else { return nil }
        let mean = g.reduce(0.0) { $0 + Double($1) } / Double(g.count)
        let variance = g.reduce(0.0) { $0 + pow(Double($1) - mean, 2) } / Double(g.count)
        return (mean, variance.squareRoot())
    }
}
