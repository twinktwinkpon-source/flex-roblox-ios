import SwiftUI
import Foundation
import SalBloxKit

struct AppearanceView: View {
    @EnvironmentObject var store: Store
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    var active = true
    var openMenu: () -> Void = {}
    var hideBar: (Bool) -> Void = { _ in }
    var open: (Page) -> Void = { _ in }

    @State private var customize = false
    @State private var searching = false
    @State private var query = ""
    @State private var category = "All"
    @State private var sub: String?
    @State private var sort = Sort.relevance
    @State private var refine: String?
    @State private var topics: [String] = []
    @State private var composing = false                     // the full-screen page where a search is typed
    @State private var draft = ""
    @State private var hints: [String] = []
    @AppStorage("recentSearches") private var recentRaw = ""
    @State private var results: [Item] = []
    @State private var styles: [Item] = []
    @State private var next: String?
    @State private var loading = false
    @State private var failure: String?
    @State private var asked = 0
    @State private var pricing: Item?
    @State private var priceText = ""
    @State private var priceProblem = ""
    @State private var raised = false
    // The sheet edge is a NUMBER OF POINTS, not a switch: `lift` is how far the sheet's top has been
    // pulled above its resting edge, measured on the finger. A drag writes it straight through (with a
    // rubber band past both ends, never a hard cap), a release springs it to 0 or to `maxLift`, which
    // is the 92 %-of-the-screen edge the owner asked for. `grabLift` remembers where the finger took
    // hold so a second drag does not jump, and `scrollY` is the list's own offset: while the list is
    // scrolled the finger belongs to the list, not to the sheet.
    @State private var lift: CGFloat = 0
    @State private var grabLift: CGFloat?
    /// Whether the finger took hold while the list was at its top. Decided once per gesture: the
    /// list scrolls under a pull, so asking `scrollY` on every change answers "no" too early.
    @State private var pullAtTop = true
    @State private var maxLiftNow: CGFloat = 300           // the distance to the sheet's top edge, in points
    @State private var scrollY: CGFloat = 0
    @State private var shown = 9                          // how many shop rows are built so far
    @State private var animationChoices: [Item] = []
    @State private var shelf = Shelf.avatars    // Customize's tab
    @State private var slotPicked: [Shelf: String] = [:]
    @State private var suggested: [String: [Item]] = [:]
    @State private var plusOnes: [Item] = []
    @State private var buying: Item?                         // the try-on bar's price button
    @State private var naming = false
    @State private var outfitName = ""
    @State private var details: Outfit?
    @State private var renaming: Outfit?
    @FocusState private var typing: Bool
    private var hunting: Bool { searching && !customize }
    private var restTop: CGFloat { hunting ? 278 : 316 }

    enum Sort: String, CaseIterable { case relevance = "Relevance", low = "Price: low to high", high = "Price: high to low" }

    private static let categories: [String: String] = [
        "Avatars": "kfHzJwaNYM8s2CWRqYUhRa", "Backgrounds": "ijFKKMZq6jV4gkJQC4v7L1",
        "Body": "mwkR3QvDBVzYk4o9RAVVa2", "Clothing": "5G3bZScC9Hxp2D2EUtGSNm", "Accessories": "wNYJso48d1XnhMyFWT3oX3",
        "Animations": "9fPpW3SJ6UkieQU5jJ4dgP", "Makeup": "dBM565GC3YYTdi9UKvr87Z",
    ]
    private static let subcategories: [String: [(name: String, id: String)]] = [
        "Body": [("Full Bodies", "kfHzJwaNYM8s2CWRqYUhRa"), ("Hair", "d6a7M7r9MMrpf7z7VxW9ZS"), ("Heads", "s5NLP7BS9PRLKvUVca4XKg")],
        "Clothing": [("Shirts", "pJ71PxerdfEuarTNRtSZYs"), ("T-Shirts", "fLRqNzGqjX7MzcqeMro9hc"), ("Sweaters", "31M6WgEMmyq9TTfk3pUUpZ"),
                     ("Jackets", "kPZpEVNdProGcqMbj1jDKJ"), ("Pants", "1MvRtnnsy2FJWmkErSBxBa"), ("Dresses & Skirts", "oSSCBSqkQPZu6HataAUAxB"),
                     ("Bodysuits", "u5jaNLyf2ZhvR95GS37ui5"), ("Shorts", "etAPg889P243JyjdbZCXhw"), ("Shoes", "uLRgNoJ1awZkhpVw9WyvKo"),
                     ("Classic Shirts", "2a2rf9qyeTd8W5iegK2Prc"), ("Classic T-Shirts", "43H35nJKHzCQM63q3wPaJG"),
                     ("Classic Pants", "49cFNAJWuwiJJVUSADG6DR")],
        "Accessories": [("Head", "thukPQUFe5EHxRrtsgq43u"), ("Face", "b5rkQhGSfwhfTK177y6ERa"), ("Neck", "tvckLAbtDAGwF9Y2sph2Ce"),
                        ("Shoulder", "8i1sggNTrxoN799hpRrR1S"), ("Front", "kj535RzJxHTCnXPBLo5KaE"), ("Back", "7yGywzp5JeDsNjhXWJqSw3"),
                        ("Waist", "6jYQPDtkVwQZcKtvVpyYAN"), ("Gear", "gUtxkR951g3VPgRkb5ay8u")],
        "Animations": [("Bundles", "whf6kUVBwk2xdwKUmRYN6G"), ("Emotes", "ioNxAT977DFP2hMnAJbsbF")],
        "Makeup": [("Looks", "dBM565GC3YYTdi9UKvr87Z"), ("Eyes", "1e7vNivWk2To6BdYJt5RGF"), ("Lips", "c3PEmGVddwsc6bKqtuR7rC"),
                   ("Face", "tm9VSS61JdHJGtKvbjKa4D"), ("Eyelashes", "4zqsNnG4Tp7xZThAEpv2dN"), ("Eyebrows", "1cMbsG373EMD4ncRqGhtyZ")],
    ]
    private let order = ["All", "Avatars", "Backgrounds", "Body", "Clothing", "Accessories", "Animations", "Makeup"]
    private var taxonomy: String? { sub ?? Self.categories[category] }
    private let grid = [GridItem(.flexible(), spacing: 12, alignment: .top), GridItem(.flexible(), spacing: 12, alignment: .top),
                        GridItem(.flexible(), alignment: .top)]

    var body: some View {
        GeometryReader { geo in
            // The resting edge is a share of the container, not a constant. Measured in the
            // simulator's own AX dump (402x874, keyboard up): the container shrinks to 434 pt,
            // so a fixed 316 pt top left a 118 pt sheet — handle, tab strip and a 43.7 pt
            // sliver of grid, which is the "curtain". 0.39 is exactly today's 316 pt on a
            // 812 pt container, and still hands most of a small screen or a shrunken one to
            // the shelf; `room` keeps at least 260 pt of sheet whatever happens.
            let ratio: CGFloat = hunting ? 0.34 : 0.39
            let room = max(geo.size.height - 260, 120)
            let rest = min(max(min(geo.size.height * ratio, min(restTop, room)), 150), max(geo.size.height * 0.92, 60))
            // The raised edge is measured on the SCREEN, not on the container: the owner's number is
            // "92 % of the screen", and this container is the screen minus the tab bar and the status
            // area — a 0.08 share of it left the sheet at ~87 % of what he actually sees. There is no
            // share-of-container cap here any more (a `h * 0.32` clamp was what kept the raised sheet
            // from ever reaching 92 % on a tall phone): the only limit is the resting edge itself.
            let screenH = UIScreen.main.bounds.height
            // `geo.frame(in: .global).minY` is not always the container's edge on the screen: while
            // the view is still laying out (a transition, a keyboard, the first frame after a tab
            // switch) it arrives NEGATIVE — run 20 measured y=-93 on a 134 pt container — and
            // `screenH * 0.08 - (-93)` is 163 pt, more than the sheet's own resting edge, so
            // `rest - rise` went negative and the travel collapsed to its floor. A container that
            // starts above the screen contributes nothing to the rise: clamped at 0, the raised edge
            // is then measured from its top, which is the best any layout can do.
            let containerY = geo.frame(in: .global).minY
            // The owner's "до конца": the sheet's top now goes to the container's own top edge, with
            // no 8 % inset eating the last stretch — the raised edge is the highest line this layout
            // has to give (the status bar above it is not part of the container).
            let rise: CGFloat = 0
            let maxLift = max(rest - rise, rest - 60)
            let top = rest - lift
            // 0 at rest, 1 with the sheet at its top edge — this is what the camera answers to.
            let grown = CGFloat(min(max(lift / maxLift, 0), 1))
            // How much of the stage the resting shelf covers. The stage is `restTop + 16` tall and
            // the shelf's edge lands at `rest` in container coordinates, so everything below
            // `restTop + 16 - rest` is behind sheet: the 3D view used to run under it and the
            // character's shoes were drawn behind the handle strip, which reads as "floating".
            // Reserve it (capped so the view never shrinks below 150 pt) and the whole body stays
            // in the open, the way the original's does.
            let covered = min(max(restTop + 16 - top, 0), 110)
            ZStack(alignment: .top) {
                stage(covered: covered, grown: grown).frame(width: geo.size.width)
                sheet(maxLift: maxLift).frame(width: geo.size.width, height: max(geo.size.height - top, 0)).offset(y: top)
                if hunting && composing { searchPage.frame(width: geo.size.width).zIndex(5) }
            }
            // The stack must own the WHOLE screen, not just its tallest child. The sheet is offset
            // down by `top`, so the ZStack's own height is only `geo.height - top`; clipping to that
            // cut the sheet off at its own top edge and left a strip of handle+tabs over the avatar
            // (the "curtain" over the shelf). Pinning the height to geo.size keeps the clip at the
            // screen edge, which is all it was ever for (a wide sheet must not paint past the bezel).
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            .clipped()
            // The numbers the raised edge is made of, once: the owner's "92 % of the screen" is a
            // claim about these four values, and a report can only check it if they are written down.
            .onAppear {
                Probe.say("sheet: container y=\(Int(containerY)) h=\(Int(geo.size.height))" +
                          " rest=\(Int(rest)) rise=\(Int(rise)) maxLift=\(Int(maxLift)) screen=\(Int(screenH))" +
                          " top=\(Int(top))")
            }
            // The onAppear numbers are the FIRST layout pass, and that pass is not the one the sheet
            // is used in: run 20 measured y=-93 h=134 there and settled at a 275 pt travel a moment
            // later. This line runs again every time the container's height changes, so probe.log
            // carries the geometry the sheet actually operates in — the travel in points and the
            // raised edge as a share of the SCREEN, which is the owner's own claim.
            .task(id: geo.size.height) {
                try? await Task.sleep(nanoseconds: 400_000_000)
                let edge = containerY + rest - maxLift
                let share = screenH > 0 ? (screenH - edge) / screenH * 100 : 0
                Probe.say("sheet: settled h=\(Int(geo.size.height)) y=\(Int(containerY)) travel=\(Int(maxLift)) pt" +
                          " — raised top \(Int(edge)) on a \(Int(screenH)) screen" +
                          " (\(String(format: "%.1f", share)) %), rest=\(Int(rest)) rise=\(Int(rise))")
            }
        }
        // A keyboard must not eat the shop: without this the safe area shrinks with the keys and
        // the sheet loses the room its top edge is measured against (the same 43.7 pt strip).
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .background(Color.bg)
        .task(id: active) { if active, results.isEmpty { await load() } }
        .onChange(of: phase) { _, now in
            guard now == .active else { return }
            if active, results.isEmpty || failure != nil, !loading { Task { await load() } }       // a request cut off in the background
        }
        .alert("Price", isPresented: Binding(get: { pricing != nil }, set: { if !$0 { pricing = nil } })) {
            TextField("0 is Free, empty is Off Sale", text: $priceText).keyboardType(.numberPad)
            Button("Save") { savePrice() }
            Button("Cancel", role: .cancel) {}
        } message: { Text(pricing?.name ?? "") }
        .alert("Price not changed", isPresented: Binding(get: { !priceProblem.isEmpty }, set: { if !$0 { priceProblem = "" } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(priceProblem) }
        .buying($buying, open: open) { it in if store.trial?.key == it.key { store.keepTrial() } }
        .onChange(of: active) { _, on in if !on { store.tryOn(nil) } }
        // The bar steps aside for the raised sheet (a 92 % sheet with a 49 pt bar under it is 87 %),
        // and comes back the moment the sheet drops or the search page opens.
        .onChange(of: hunting) { _, _ in hideBar(hunting || raised) }
        .onChange(of: raised) { _, _ in hideBar(hunting || raised) }
    }

    private func stage(covered: CGFloat, grown: CGFloat) -> some View {
        ZStack(alignment: .top) {
            studio.ignoresSafeArea(edges: .top)
            BackdropPicture().ignoresSafeArea(edges: .top)
            // `covered` is the band the resting shelf sits over: the character is framed inside
            // what is actually visible instead of having its feet drawn behind the handle strip.
            // The camera pulls back as the sheet rises (`grown` 0…1), so the character the owner
            // is looking at stays whole while the list takes the screen. It is the same gesture
            // that moves the edge — no second control, no timing curve of its own.
            AvatarStage(zoom: 1 + 0.30 * grown, animated: true).padding(.top, 50).padding(.bottom, 22 + covered)
                .scaleEffect(1 + 0.10 * grown, anchor: .bottom)
            topControls
            if store.drawing || !store.drawNote.isEmpty { drawingStatus }
            HStack(spacing: 22) {
                Button { store.undo() } label: { Icon("arrow-curl-to-left", size: 20) }
                    .disabled(store.undone.isEmpty).foregroundStyle(store.undone.isEmpty ? Color(white: 0.38) : Color.ink)
                    .accessibilityIdentifier("undoWear").accessibilityLabel("Undo")
                Button { store.redo() } label: { Icon("arrow-curl-to-right", size: 20) }
                    .disabled(store.redone.isEmpty).foregroundStyle(store.redone.isEmpty ? Color(white: 0.38) : Color.ink)
                    .accessibilityIdentifier("redoWear").accessibilityLabel("Redo")
            }
            .padding(.horizontal, 12).frame(height: 44).background(Color.pill, in: Capsule())
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .padding(.leading, 20).padding(.bottom, 33 + covered)
        }
        .foregroundStyle(Color.ink)
        .frame(maxWidth: .infinity)
        .frame(height: restTop + 16)
        .clipped()
    }

    /// The soft studio the original paints behind the character: one flat wash with a single broad
    /// light in it, and nothing else — no cube, no podium, no black sheet of glass. Dark theme is a
    /// dark grey (#3E4045 → #232428), never black: a black field around a standing figure reads as
    /// a hole punched in the page, which is what the owner called "чёрный план". The light branch is
    /// written out too, so the stage follows the scheme if it is ever switched. A worn backdrop still
    /// covers all of it (`BackdropPicture` sits on top).
    ///
    /// This is the 2c7cda5 stage, restored verbatim: the warm cream radial that fa7661e took from the
    /// web page was rejected ("верни тёмно-серый"), and so was the page-coloured fade it painted over
    /// the menu. The oval under the feet is untouched — it is `AvatarShadow` in Avatar3D.swift and no
    /// background ever replaced it.
    private var studio: some View {
        let dark = scheme != .light
        let top: Color = dark ? Color(red: 0.243, green: 0.251, blue: 0.271) : Color(red: 0.976, green: 0.973, blue: 0.961)
        let bottom: Color = dark ? Color(red: 0.137, green: 0.141, blue: 0.153) : Color(red: 0.898, green: 0.890, blue: 0.871)
        let glow: Color = dark ? Color.white.opacity(0.10) : Color.black.opacity(0.05)
        return ZStack {
            LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [glow, Color.clear], center: UnitPoint(x: 0.5, y: 0.44),
                           startRadius: 12, endRadius: 300)
        }
    }

    private var drawingStatus: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if store.drawing {
                ProgressView().tint(Color.ink).frame(width: 36, height: 36).background(Color.pill, in: Circle())
                    .accessibilityIdentifier("drawingNow").accessibilityLabel("Updating your avatar")
            }
            if !store.drawNote.isEmpty {
                Text(store.drawNote).font(.builder(12)).multilineTextAlignment(.trailing).frame(maxWidth: 200, alignment: .trailing)
                    .padding(.horizontal, 10).padding(.vertical, 6).background(Color.pill.opacity(0.85), in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityIdentifier("drawNote")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .padding(.trailing, 20).padding(.bottom, 33)
    }

    private var topControls: some View {
        VStack(spacing: hunting ? 30 : 13) {
            if hunting { searchRow } else {
            HStack(spacing: 0) {
                Button(action: openMenu) {
                    Icon("three-bars-horizontal", size: 25)
                        .overlay(alignment: .topTrailing) { Circle().fill(Color.bloxBlue).frame(width: 8, height: 8).offset(x: 1, y: 1) }
                }
                .accessibilityIdentifier("appearanceMenu").accessibilityLabel("Menu")
                Spacer()
                Button(action: toggleSearch) { Icon("magnifying-glass", size: 25).frame(width: 26) }
                    .accessibilityIdentifier("searchToggle").accessibilityLabel("Search the Marketplace")
            }
            .frame(height: 28)
            .overlay(tabs)
            .padding(.trailing, 3)
            }
            HStack(alignment: .top) {
                VStack(spacing: 13) {
                    Button { open(.profile) } label: { Headshot(image: store.avatar, crop: store.profile.crop, size: 36) }
                        .accessibilityIdentifier("pillHeadshot").accessibilityLabel("Your profile")
                    Button { customize = true } label: { Icon("person-standing-gear", size: 24).frame(height: 24) }
                        .accessibilityIdentifier("avatarSettings").accessibilityLabel("Customize avatar")
                }
                .padding(4).padding(.bottom, 6).background(Color.pill, in: Capsule())
                Spacer()
                Button { open(.robux) } label: {
                    HStack(spacing: 6) {
                        Icon("robux", size: 17)
                        Text(short(store.profile.robux)).font(.builder(14.5))
                    }
                    .padding(.horizontal, 16).frame(height: 44).background(Color.pill, in: Capsule())
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("robuxPill")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20).padding(.top, hunting ? -20 : 6)
    }

    private var searchRow: some View {
        HStack(spacing: 12) {
            Button { compose(query) } label: {
                HStack(spacing: 12) {
                    Icon("magnifying-glass", size: 22).foregroundStyle(Color.faint)
                    Text(query).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("searchAgain").accessibilityLabel("Search: \(query)")
            Button { compose("") } label: { Image(systemName: "xmark.circle").font(.system(size: 17)).foregroundStyle(Color.faint) }
                .accessibilityLabel("Clear search")
            Button("Cancel", action: toggleSearch).foregroundStyle(Color.ink)
                .accessibilityIdentifier("searchToggle")
                .padding(.leading, 18)
        }
        .font(.builder(16)).frame(height: 28)
        .background(alignment: .leading) {
            // the glassy field behind the search text, Cancel sits outside it
            GeometryReader { g in
                RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.12))
                    .frame(width: max(g.size.width - 62, 0), height: 34).offset(x: -8, y: -3)
            }
        }
    }

    private var recents: [String] { recentRaw.split(separator: "\n").map(String.init) }

    // the page the real app opens to type a search: the field, then what you searched before
    private var searchPage: some View {
        let typed = draft.trimmingCharacters(in: .whitespaces)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                HStack(spacing: 10) {
                    Icon("magnifying-glass", size: 16).foregroundStyle(Color.faint)
                    TextField("", text: $draft, prompt: Text("Search items, outfits").foregroundStyle(Color.faint))
                        .submitLabel(.search).focused($typing).autocorrectionDisabled().textInputAutocapitalization(.never)
                        .tint(Color.bloxBlue)
                        .onSubmit { run(draft) }
                        .accessibilityIdentifier("catalogSearch")
                }
                .font(.builder(15)).padding(.horizontal, 12).frame(height: 36)
                .background(Color.rgb(28, 29, 34), in: RoundedRectangle(cornerRadius: 9))
                Button("Cancel") {
                    composing = false
                    typing = false
                    if query.isEmpty { toggleSearch() }
                }
                .font(.builder(16)).foregroundStyle(Color.ink)
                .accessibilityIdentifier("searchCancel")
            }
            .padding(.top, 4)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if typed.isEmpty {
                        if !recents.isEmpty {
                            Text("Recent Searches").font(.builder(20, .bold)).padding(.top, 24).padding(.bottom, 10)
                        }
                        ForEach(recents, id: \.self) { q in
                            searchLine("clock-spin-reverse", q) { forget(q) }
                        }
                    } else {
                        ForEach(hints, id: \.self) { q in searchLine("magnifying-glass", q, remove: nil).padding(.top, q == hints.first ? 10 : 0) }
                    }
                }
            }
            .scrollDismissesKeyboard(.never)
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(Color.ink)
        .background(Color.bg.ignoresSafeArea())
        .task(id: draft) {
            guard typed.count >= 2 else { hints = []; return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let found = await Roblox.suggest(typed)
            if !Task.isCancelled { hints = found }
        }
    }

    private func searchLine(_ icon: String, _ text: String, remove: (() -> Void)?) -> some View {
        HStack(spacing: 10) {
            Button { run(text) } label: {
                HStack(spacing: 10) {
                    Icon(icon, size: 20)
                    Text(text).font(.builder(15.5)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("searchLine")
            if let remove {
                Button(action: remove) { Icon("x", size: 14).frame(width: 28, height: 28) }
                    .accessibilityLabel("Remove \(text)")
            }
        }
        .padding(.leading, 5)
        .frame(height: 51)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.tile).frame(height: 1) }
    }

    private func compose(_ text: String) {
        draft = text
        composing = true
        typing = true
    }

    private func run(_ text: String) {
        let q = text.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        recentRaw = ([q] + recents.filter { $0.caseInsensitiveCompare(q) != .orderedSame }).prefix(12).joined(separator: "\n")
        query = q
        refine = nil
        topics = []
        composing = false
        typing = false
        settle(true)                                                        // results fill the screen, like the real one
        Task { await load() }
    }

    private func forget(_ text: String) {
        recentRaw = recents.filter { $0 != text }.joined(separator: "\n")
    }

    private var tabs: some View {
        HStack(spacing: 1) {
            tab("Marketplace", on: !customize) { customize = false }
            tab("Customize", on: customize) { customize = true }
        }
        .padding(4).background(Color.tile.opacity(0.9), in: Capsule())
    }

    private func tab(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.builder(12, .medium)).padding(.horizontal, 8).frame(height: 31)
                .background(on ? Color(red: 0.26, green: 0.27, blue: 0.31) : .clear, in: Capsule())
                .foregroundStyle(Color.ink)
        }
        .accessibilityIdentifier("tab-\(title)")
    }

    private func sheet(maxLift: CGFloat) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                // The grab bar. No chevron, no Button: the original's sheet is moved by the finger
                // and by nothing else, so this is a handle you pull (`sheetDrag` below) and not a
                // control you press. It stays one big target: the whole strip is the bar.
                HStack(spacing: 0) {
                    Capsule().fill(Color(red: 0.28, green: 0.29, blue: 0.33)).frame(width: 40, height: 4)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 22)
                .contentShape(Rectangle())
                .accessibilityElement()
                .accessibilityIdentifier("sheetHandle")
                .accessibilityLabel("The list. Drag it up or down.")
                .accessibilityAddTraits(.allowsDirectInteraction)
                .padding(.top, 8).padding(.bottom, customize ? 8 : 16)
                if customize { shelfTabs } else { categoryTabs; subTabs }
                if hunting && !query.isEmpty && !topics.isEmpty { refineChips }
            }
            // The tab strip is a bar, not part of the shelf: opaque and above the scroll, so the
            // grid can never slide under the segment/category row while the sheet is dragged.
            .background(Color.bg)
            .zIndex(1)
            .simultaneousGesture(sheetDrag(maxLift))
            ScrollView {
                VStack(spacing: 0) {
                    // Where the list has scrolled to, so the sheet knows when the finger belongs to
                    // it: at the top a downward drag pulls the sheet, anywhere else the list scrolls.
                    GeometryReader { g in
                        Color.clear.preference(key: SheetScrollTop.self, value: g.frame(in: .named("sheetspace")).minY)
                    }
                    .frame(height: 0)
                    if customize { inventory } else { marketplace }
                }
            }
            .coordinateSpace(name: "sheetspace")
            .onPreferenceChange(SheetScrollTop.self) { scrollY = $0 }
            .simultaneousGesture(sheetDrag(maxLift, fromList: true), including: (lift > 1 || scrollY > -1) ? .all : .none)
            .frame(maxHeight: .infinity, alignment: .top)
            .refreshable { if !customize { await load() } }
            if let t = store.trial, !customize { trialBar(t) }
        }
        .background(Color.bg, in: UnevenRoundedRectangle(topLeadingRadius: 16, topTrailingRadius: 16))
        // The travel to the 92 % edge is measured in the parent's GeometryReader; the two places that
        // settle the sheet without a finger on it (a search, a try-on) get it from here.
        //
        // It is NOT a constant, and treating it as one is why the raised sheet stopped at 89.7 %: the
        // tab bar steps aside for a raised sheet (`hideBar`), the container grows by the bar's height,
        // the resting edge `rest` moves down with it, and `lift` — already settled — no longer reaches
        // the new edge. So when the travel changes while the sheet is up, the sheet follows it, and
        // the raised edge stays on the same line of the screen it started on.
        .onAppear {
            maxLiftNow = maxLift
            Probe.say("sheet: travel to the top edge \(Int(maxLift)) pt")
        }
        .onChange(of: maxLift) { _, now in
            maxLiftNow = now
            if raised {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) { lift = now }
                Probe.say("sheet: the edge moved under a raised sheet — lift \(Int(now))")
            }
        }
    }

    /// The whole edge is one gesture: the finger moves the sheet (it follows, damped past either
    /// end), and the finger's own momentum decides where it settles.
    ///
    /// There is no tap target and no chevron on the handle. A button that jumps to 92 % is not what
    /// the original does — in the original the list is pulled, and the avatar's camera answers to the
    /// same pull. The value is a distance in points, written straight from the finger: no normalized
    /// edge, no cap on how far the sheet can travel, and the overshoot is the rubber band a real sheet
    /// has (a quarter of the finger past each end) instead of a wall.
    private func sheetDrag(_ maxLift: CGFloat, fromList: Bool = false) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { g in
                let dy = g.translation.height
                guard abs(dy) > abs(g.translation.width) else { return }
                // A scrolled list keeps its own scroll, and an upward drag on a list is a scroll too:
                // only the pull that the sheet owns reaches it. The handle owns every vertical drag.
                // From the list the sheet owns two pulls, and this is the one the owner could not
                // find: dragging the items themselves up from the top of the list raises the sheet
                // (before, every upward drag was handed to the scroll, so "до конца отпустить"
                // never happened for a finger on the grid), and dragging down with the sheet up and
                // the list already at its top puts it back.
                if grabLift == nil {
                    grabLift = lift
                    pullAtTop = scrollY > -30
                    // The pull's own start, in the numbers it was decided on: a drag down that does
                    // not reach rest is either a gesture the list took (`pullAtTop` false) or one
                    // the sheet never saw. Without this line probe.log cannot tell those apart.
                    let startText = String(Int(lift))
                    let listText = pullAtTop ? "at the top" : "scrolled"
                    let fromText = fromList ? "grid" : "handle"
                    Probe.say("sheet: pull starts at lift " + startText + " (" + fromText + ", list "
                              + listText + ", scrollY " + String(Int(scrollY)) + ")")
                }
                if fromList {
                    // "At the top" is decided when the finger lands, not on every change: the list
                    // starts scrolling under a pull and `scrollY` goes negative within two points,
                    // which used to freeze the sheet a few points in (measured: 24 pt of a 240 pt
                    // pull). -30 is the bounce, anything past it is a list the finger is scrolling.
                    guard pullAtTop else { return }
                    if dy < 0, lift >= maxLift - 0.5 { return }  // at the top edge: the list scrolls
                    if dy > 0, lift <= 0.5 { return }            // at rest, nothing to lower
                }
                var next = (grabLift ?? lift) - dy
                if next < 0 { next *= 0.24 }
                else if next > maxLift { next = maxLift + (next - maxLift) * 0.24 }
                var quiet = Transaction()
                quiet.animation = nil
                withTransaction(quiet) { lift = next }
            }
            .onEnded { g in
                grabLift = nil
                guard abs(g.translation.height) > abs(g.translation.width) else { return }
                // A drag that ended at the resting edge is DOWN, full stop. This used to fall through
                // the `lift > 0.5` guard and return without settling: the sheet sat at rest with
                // `raised` still true, so the tab bar stayed hidden (and the camera kept the raised
                // zoom) until some other gesture happened to move it. That is the "шторка не
                // опускается" the owner hit with a finger, and it is decided here, before the guard.
                let landed = lift <= 0.5
                if landed {
                    let dyText = String(Int(g.translation.height))
                    Probe.say("sheet: pull ends down at rest (dy " + dyText + ") → settle to 0")
                    settle(false, to: maxLift)
                    return
                }
                guard lift > 0.5 || scrollY < -0.5 else { return }
                // A flick decides on its own; a slow drag has to be past half way. Same rule as a
                // system sheet, and the same rule the original's list uses.
                let ahead = g.predictedEndTranslation.height - g.translation.height
                let target: Bool
                if ahead < -90 { target = true }
                else if ahead > 90 { target = false }
                else { target = lift > maxLift / 2 }
                let dyText = String(Int(g.translation.height))
                let liftText = String(Int(lift))
                Probe.say("sheet: pull ends dy " + dyText + " at lift " + liftText + " → "
                          + (target ? "up" : "down"))
                settle(target, to: maxLift)
            }
    }

    /// Move the edge to its resting or its 92 % end, and tell the tab bar which one it is.
    ///
    /// `to` is the travel the gesture itself was built with: the gesture is rebuilt on every layout
    /// pass, so the number it hands back is the current one, while `maxLiftNow` is only as fresh as
    /// the last `onChange`. A raised sheet that stops ~12 pt short of the line the owner asked for is
    /// exactly what using the stale one looked like.
    private func settle(_ up: Bool, to target: CGFloat? = nil) {
        grabLift = nil
        let aim = up ? (target ?? maxLiftNow) : 0
        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) { lift = aim }
        if raised != up { raised = up }
        Probe.say("sheet: settle \(up ? "up" : "down") to lift \(Int(aim))" +
                  (target.map { " (the gesture's \(Int($0)), held \(Int(maxLiftNow)))" } ?? " (held)"))
    }

    private func underlined(_ title: String, on: Bool) -> some View {
        VStack(spacing: 7.5) {
            Text(title).font(.builder(16, .bold)).frame(height: 20).padding(.horizontal, 11)
                .foregroundStyle(on ? Color.ink : Color.dim)
            Rectangle().fill(on ? Color.ink : .clear).frame(height: 2.5)
        }
        .fixedSize()
    }

    @ViewBuilder
    private var subTabs: some View {
        if let subs = Self.subcategories[category] {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 23) {
                    ForEach(subs, id: \.id) { s in
                        Button {
                            sub = sub == s.id ? nil : s.id
                            Task { await load() }
                        } label: {
                            Text(s.name).font(.builder(14.5, .medium)).foregroundStyle(sub == s.id ? Color.ink : Color.dim)
                        }
                        .accessibilityIdentifier("sub-\(s.name)")
                    }
                }
                .frame(height: 36)
            }
            .contentMargins(.horizontal, 18)
            .padding(.top, 4)
        }
    }

    private var shelfTabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(Shelf.allCases, id: \.self) { s in
                    Button { shelf = s } label: { underlined(s.rawValue, on: shelf == s) }
                        .accessibilityIdentifier("shelf-\(s.rawValue)")
                }
            }
        }
        .accessibilityIdentifier("shelfTabs")
    }

    private var categoryTabs: some View {
        HStack(alignment: .top, spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(order, id: \.self) { c in
                        Button { choose(c) } label: { underlined(c, on: category == c) }
                            .accessibilityIdentifier("cat-\(c)")
                    }
                }
            }
            Menu {
                Picker("Sort", selection: $sort) { ForEach(Sort.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
            } label: {
                Icon("three-sliders-horizontal", size: 22).frame(height: 20).padding(.leading, 8).padding(.trailing, 22)
            }
            .accessibilityIdentifier("sortMenu").accessibilityLabel("Sort")
        }
    }

    private var refineChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(topics, id: \.self) { word in
                    Button {
                        refine = refine == word ? nil : word
                        Task { await load() }
                    } label: {
                        Text(word).font(.builder(13.5)).padding(.horizontal, 11).frame(height: 26)
                            .foregroundStyle(refine == word ? Color.bg : Color.faint)
                            .background(refine == word ? Color.ink : Color.tile, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .accessibilityIdentifier("refine-\(word)")
                }
            }
        }
        .contentMargins(.horizontal, 15)
        .padding(.top, 10).padding(.bottom, 4)
    }

    private var searchText: String {
        let typed = query.trimmingCharacters(in: .whitespaces)
        guard hunting, !typed.isEmpty, let refine else { return typed }
        return typed + " " + refine
    }

    private var sorted: [Item] {
        switch sort {
        case .relevance: results
        case .low: results.sorted { ($0.price ?? .max) < ($1.price ?? .max) }
        case .high: results.sorted { ($0.price ?? -1) > ($1.price ?? -1) }
        }
    }

    private var marketplace: some View {
        let front = category == "All" && query.isEmpty && sort == .relevance
        let assets = sorted.filter { !$0.bundle }
        return VStack(alignment: .leading, spacing: 0) {
            if category == "Backgrounds" && query.isEmpty { plusBanner.padding(.top, 10) }
            if hunting && !query.isEmpty {
                if topics.isEmpty {
                    (Text("Showing results for ") + Text(query).font(.builder(15.5, .bold))).font(.builder(15.5)).lineLimit(1)
                        .padding(.top, 14).padding(.bottom, 14)
                        .accessibilityIdentifier("showingResults")
                } else {
                    Color.clear.frame(height: 12)
                }
            } else {
                Text(front ? "Recommended For You" : query.isEmpty ? category : "Results").font(.builder(20, .bold))
                    .frame(height: 24).padding(.top, 10.5).padding(.bottom, 12)
            }
            if loading && results.isEmpty { ProgressView().tint(Color.faint).frame(maxWidth: .infinity).padding(.bottom, 12) }
            if let failure { Text(failure).font(.builder(14.5)).foregroundStyle(Color.faint).padding(.bottom, 12).accessibilityIdentifier("catalogFailure") }
            LazyVGrid(columns: grid, spacing: 20) {
                ForEach(front ? Array(assets.prefix(3)) : Array(sorted.prefix(shown))) { catalogTile($0) }
            }
            if front && !styles.isEmpty { exploreStyles }
            if front {
                LazyVGrid(columns: grid, spacing: 20) { ForEach(Array(assets.dropFirst(3).prefix(shown))) { catalogTile($0) } }
                    .padding(.top, 26)
            }
            // Six at a time, not thirty: a shop where every row is built and every picture is asked
            // for at once is what made the list heavy to drag. The next six arrive when the sentinel
            // below the last row comes into view.
            if sorted.count > shown {
                ProgressView().tint(Color.faint).frame(maxWidth: .infinity).padding(.top, 24)
                    .onAppear { if shown < 90 { shown += 6 } }
                    .accessibilityIdentifier("moreTiles")
            }
            if next != nil {
                ProgressView().tint(Color.faint).frame(maxWidth: .infinity).padding(.top, 24)
                    .onAppear { Task { await loadMore() } }
            }
        }
        .padding(.leading, 15).padding(.trailing, 14).padding(.bottom, 30)
        .buttonStyle(PressStyle())
    }

    private var plusBanner: some View {
        HStack(spacing: 8) {
            Icon("premium", size: 16)
            Text("Unlock free exclusive backgrounds with Plus.").font(.builder(12)).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            Button { open(.robux) } label: { Text("Subscribe").font(.builder(12, .medium)).underline() }
                .accessibilityIdentifier("plusSubscribe")
        }
        .padding(.horizontal, 12).frame(height: 38)
        .background(Color.tile, in: RoundedRectangle(cornerRadius: 8))
    }

    private var exploreStyles: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Explore Styles").font(.builder(20, .bold)).frame(height: 24)
                Spacer()
                Button { choose("Avatars") } label: {
                    Text("See All").font(.builder(12, .medium)).frame(width: 55, height: 25)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.ink, lineWidth: 1))
                }
                .accessibilityIdentifier("seeAllStyles")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) { ForEach(styles) { catalogTile($0).frame(width: 115) } }
            }
            .padding(.leading, -15).padding(.trailing, -14).contentMargins(.leading, 15).contentMargins(.trailing, 14)
        }
        .padding(.top, 26)
    }

    private func catalogTile(_ item: Item) -> some View {
        let trying = store.trial?.key == item.key
        return Button {
            // A row in a PART slot is always a wear, even when the package is already owned: "on as
            // the left leg" is not "on", and opening the item page instead is exactly how the second
            // leg (or the same package in another slot) became untappable.
            if item.part == nil, trying || store.owns(item) != nil { open(.item(item)) } else {
                if let part = item.part { Probe.say(partLine(item, part)) }
                store.tryOn(item)
                typing = false
                settle(false)                                                   // down, so the avatar wearing it shows
            }
        } label: {
            tile(item, showCreator: true)
                .overlay(alignment: .top) {
                    if trying {
                        GeometryReader { g in
                            RoundedRectangle(cornerRadius: 8).stroke(Color.white, lineWidth: 2)
                                .overlay(alignment: .bottom) {
                                    Text("Details").font(.builder(12, .medium)).foregroundStyle(Color.bg)
                                        .frame(maxWidth: .infinity).frame(height: 26)
                                        .background(Color.white.opacity(0.92), in: UnevenRoundedRectangle(bottomLeadingRadius: 6, bottomTrailingRadius: 6))
                                        .padding(2)
                                }
                                .frame(width: g.size.width, height: g.size.width)
                        }
                    }
                }
        }
        .accessibilityIdentifier("catalogItem")
        .accessibilityLabel(trying ? "\(item.name), trying on. Details" : item.name)
    }

    private func trialBar(_ t: Item) -> some View {
        HStack(spacing: 14) {
            Button { buying = t } label: {
                HStack(spacing: 6) {
                    if let price = t.price, price > 0 {
                        Icon("robux", size: 20)
                        Text(grouped(price)).font(.builder(16, .bold))
                    } else {
                        Text(t.price == nil ? "Off Sale" : "Free").font(.builder(16, .bold))
                    }
                }
                .foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 40)
                .background(t.price == nil ? Color.tile : Color.bloxBlue, in: RoundedRectangle(cornerRadius: 8))
            }
            .disabled(t.price == nil)
            .accessibilityIdentifier("trialBuy")
            Menu {
                Button("Details") { open(.item(t)) }
                Button("Take Off") { store.tryOn(nil) }
            } label: {
                Icon("three-dots-horizontal", size: 20).frame(width: 40, height: 40).background(Color.tile, in: Circle())
            }
            .accessibilityIdentifier("trialMore").accessibilityLabel("More")
        }
        .foregroundStyle(Color.ink)
        .padding(.horizontal, 20).padding(.vertical, 10)
        .background(Color.bg)
    }

    private var inventory: some View {
        // A body package is filed under Avatars by `Shelf.of` (it is a whole body, not a shirt), but
        // the part slots are exactly where the owner goes looking for it: Korblox has to be pickable
        // from Torso, both arms and both legs, not only where its umbrella type happened to land.
        let mine = store.profile.items.filter { item in
            Shelf.of(item) == shelf || shelf.slots.contains { $0.holds(item) }
        }
        return VStack(alignment: .leading, spacing: 0) {
            if shelf == .avatars {
                outfits.padding(.top, 11)
                if !mine.isEmpty {
                    Text("Purchased").font(.builder(20, .bold)).frame(height: 24).padding(.top, 30).padding(.bottom, 12)
                    owned(mine)
                }
                if !styles.isEmpty {
                    Text("You May Also Like").font(.builder(20, .bold)).frame(height: 24).padding(.top, 30).padding(.bottom, 12)
                    LazyVGrid(columns: grid, spacing: 20) { ForEach(Array(styles.prefix(shown))) { catalogTile($0) } }
                    if styles.count > shown { moreRows }
                }
            } else if shelf == .animations {
                // Animations are not worn like a hat: the shelf is a list of packages you can put on,
                // and the panel says which one the character is playing right now.
                animationPanel.padding(.top, 11)
                suggestions(Self.categories["Animations"] ?? "")
            } else if let slot = currentSlot, slot.name == "Build" {
                slotRow.padding(.top, 11)
                buildPanel.padding(.top, 20)
            } else if let slot = currentSlot, slot.name == "Skin" {
                slotRow.padding(.top, 11)
                skinPanel.padding(.top, 20)
            } else if let slot = currentSlot {
                slotRow.padding(.top, 11)
                let here = mine.filter(slot.holds)
                if here.isEmpty {
                    Text("No \(plural(slot.name))").font(.builder(16, .medium)).frame(maxWidth: .infinity).padding(.top, 30)
                        .accessibilityIdentifier("slotEmpty")
                } else {
                    owned(here, part: slotPart(slot)).padding(.top, 20)
                }
                slotSuggestions(slot)
            } else {                                // Backgrounds: no slots
                if mine.isEmpty {
                    Text("No Backgrounds").font(.builder(16, .medium)).frame(maxWidth: .infinity).padding(.top, 30)
                } else {
                    owned(mine).padding(.top, 11)
                }
                plusSection.padding(.top, 30)
                suggestions("ijFKKMZq6jV4gkJQC4v7L1")
            }
        }
        .padding(.leading, 15).padding(.trailing, 14).padding(.bottom, 30)
        .buttonStyle(PressStyle())
        .task { await store.fillKinds() }
        .task { if styles.isEmpty, let page = try? await Roblox.search("", category: Self.categories["Avatars"]) { styles = page.items } }
        .alert("Save this avatar", isPresented: $naming) {
            TextField("Name", text: $outfitName)
            Button("Save") { store.saveOutfit(named: outfitName) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Saves what you're wearing now under Avatars.") }
        .confirmationDialog(details?.name ?? "", isPresented: Binding(get: { details != nil }, set: { if !$0 { details = nil } }), titleVisibility: .visible) {
            if let o = details {
                Button("Rename") { outfitName = o.name; renaming = o }
                Button("Delete", role: .destructive) { store.deleteOutfit(o) }
            }
        }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $outfitName)
            Button("Save") {
                let n = outfitName.trimmingCharacters(in: .whitespacesAndNewlines)
                if let o = renaming, !n.isEmpty, let i = store.profile.outfits.firstIndex(where: { $0.id == o.id }) { store.profile.outfits[i].name = n }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var currentSlot: Slot? {
        let slots = shelf.slots
        return slots.first { $0.name == slotPicked[shelf] } ?? slots.first
    }

    private func plural(_ name: String) -> String {
        name.hasSuffix("s") || ["Hair", "Outerwear", "Gear", "Other", "Full Body", "Head", "Face", "Neck", "Back", "Waist", "Shoulder", "Front"].contains(name)
            ? name : name + "s"
    }

    private var slotRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 9) {
                ForEach(shelf.slots, id: \.self) { s in
                    let on = s == currentSlot
                    let worn = store.profile.items.first { $0.wearing && s.holds($0) }
                    Button { slotPicked[shelf] = s.name } label: {
                        VStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 10).fill(Color.tile).frame(width: 64, height: 64)
                                .overlay {
                                    if s.name == "Skin" { Circle().fill(skinColor).padding(16) }
                                    else if s.name == "Build" { Icon("person-standing", size: 30).foregroundStyle(Color.faint) }
                                    else if let worn { RemoteImage(url: worn.thumb, fill: false).padding(5) }
                                    else { Image(systemName: "plus").font(.system(size: 14, weight: .medium)).foregroundStyle(Color.faint) }
                                }
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? Color.white : .clear, lineWidth: 2))
                            Text(s.name).font(.builder(10.5)).lineLimit(1).frame(width: 70)
                        }
                    }
                    .accessibilityIdentifier("slot-\(s.name)")
                }
            }
        }
        .accessibilityIdentifier("slotRow")
        .padding(.leading, -15).padding(.trailing, -14).contentMargins(.leading, 15).contentMargins(.trailing, 14)
    }

    private var skinColor: Color { Self.color(Build.skin(in: store.profile.definition) ?? "#A3A2A5") }

    private static func color(_ hex: String) -> Color {
        let v = Int(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0
        return Color(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }

    private var plusSection: some View {
        let member = store.profile.badge == .plus
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Icon("premium", size: 20)
                Text("Exclusive with Plus").font(.builder(20, .bold))
            }
            if !member { plusBanner }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(91), spacing: 13.7, alignment: .top), count: 4), alignment: .leading, spacing: 13.7) {
                Button { choose("Backgrounds") } label: {
                    RoundedRectangle(cornerRadius: 8).fill(Color.tile).frame(width: 91, height: 91)
                        .overlay(Image(systemName: "plus").font(.system(size: 20, weight: .light)).foregroundStyle(Color.faint))
                }
                .accessibilityLabel("More backgrounds")
                ForEach(plusOnes) { bg in
                    let worn = store.isWorn(bg)
                    Button { if member { store.wear(bg, !worn) } else { open(.robux) } } label: {
                        RoundedRectangle(cornerRadius: 8).fill(Color.tile).frame(width: 91, height: 91)
                            .overlay { RemoteImage(url: bg.thumb, fill: true) }
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(worn ? Color.white : .clear, lineWidth: 2))
                    }
                    .accessibilityIdentifier("plusBackground").accessibilityLabel(bg.name)
                }
            }
        }
        .task { if plusOnes.isEmpty { plusOnes = await Roblox.plusBackgrounds() } }
    }

    private var buildPanel: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(Build.ranges, id: \.key) { r in
                BuildSlider(name: r.name, range: r.min...r.max, value: Build.scale(r.key, in: store.profile.definition)) { v in
                    store.setBody(Build.setting(r.key, to: v, in: store.profile.definition))
                }
                .accessibilityIdentifier("build-\(r.key)")
            }
        }
        .padding(.trailing, 1)
    }

    private var skinPanel: some View {
        let now = Build.skin(in: store.profile.definition)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 6), spacing: 14) {
            ForEach(Build.skins, id: \.self) { hex in
                Button { store.setBody(Build.painting(hex, in: store.profile.definition)) } label: {
                    Circle().fill(Self.color(hex)).frame(width: 46, height: 46)
                        .overlay(Circle().stroke(Color.white, lineWidth: now == hex ? 3 : 0).padding(-4))
                }
                .accessibilityIdentifier("skin-\(hex)").accessibilityLabel(now == hex ? "Skin \(hex), chosen" : "Skin \(hex)")
            }
        }
        .padding(.top, 4)
    }

    /// The shelf under a part slot: the part's own catalog, plus every body package that carries it.
    ///
    /// "Korblox — only the legs" was the slot filter, not the catalog. A package is what Korblox is,
    /// and a package names the parts it replaces (27 Torso, 28/29 arms, 30/31 legs), so this asks for
    /// the part's own taxonomy AND for the body packages, keeps everything the slot can actually
    /// hold, and shows it here: Left Leg offers Korblox's leg, and so does Torso.
    @ViewBuilder
    private func slotSuggestions(_ slot: Slot) -> some View {
        let key = "slot:\(slot.shelf.rawValue)/\(slot.name)"
        if slot.taxonomy.isEmpty {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 0) {
                if let items = suggested[key], !items.isEmpty {
                    Text("You May Also Like").font(.builder(20, .bold)).frame(height: 24).padding(.top, 34).padding(.bottom, 12)
                    LazyVGrid(columns: grid, spacing: 20) {
                        ForEach(items.prefix(12)) { catalogTile(parted($0, slot)) }
                    }
                }
            }
            .task(id: key) {
                guard suggested[key] == nil else { return }
                let began = Date()
                var found: [Item] = []
                if let page = try? await Roblox.search("", category: slot.taxonomy) {
                    found += page.items.filter { slot.holds($0) }
                }
                if slot.shelf == .body, slot.name != "Full Body" {
                    if let page = try? await Roblox.search("", category: Slot.bodyPackages) {
                        found += page.items.filter { $0.bundle && slot.holds($0) }
                    }
                }
                var seen = Set<String>()
                let kept = found.filter { seen.insert($0.key).inserted }
                suggested[key] = kept
                let packages = kept.filter(\.bundle).count
                Probe.say("slot: \(slot.name) — \(kept.count) pickable, \(packages) of them body packages" +
                          " (\(found.count) rows came back in \(Probe.ms(began)))")
            }
        }
    }

    /// The R15 part a slot is about, when it is about exactly one: 27 Torso, 28 Right Arm, 29 Left Arm,
    /// 30 Left Leg, 31 Right Leg — the asset types Roblox's own bundle details list. nil for Full Body,
    /// Head, Build and Skin, where a package is worn whole.
    private func slotPart(_ slot: Slot) -> Int? {
        slot.shelf == .body ? slot.exactKind : nil
    }

    /// The row as it must be worn from this slot: a body package picked from "Left Leg" is asked for
    /// as that leg, ALWAYS. The old gate (`item.partTypes.contains(part)`) silently wore the whole
    /// package whenever the row did not carry Roblox's `bundledItems` — a package the wardrobe knows
    /// only as assets, or a shelf whose answer came back without them — which is exactly the owner's
    /// «нельзя выставить только ногу Korblox отдельно». The service reads the package's own asset
    /// types from `catalog/v1/bundles/<id>/details` and answers with the one asset that IS this part
    /// (`wear: bundle 192 part=LeftLeg -> asset 139607673 (type 30)`), and with nothing from that
    /// package when it has no such part, so the client does not have to know the types at all.
    private func parted(_ item: Item, _ slot: Slot) -> Item {
        guard let part = slotPart(slot), item.bundle else { return item }
        var copy = item
        copy.part = part
        return copy
    }

    private static func partName(_ kind: Int) -> String {
        [27: "Torso", 28: "Right Arm", 29: "Left Arm", 30: "Left Leg", 31: "Right Leg"][kind] ?? "part \(kind)"
    }

    /// The line the owner reads for the Korblox report: which bundle, which part, and that it is only
    /// that part. The request carries the slot by name, so the service's own answer reads
    /// `wear: bundle 192 part=LeftLeg -> asset 139607673 (type 30)` — the same words, no look-up.
    private func partLine(_ item: Item, _ part: Int) -> String {
        "part: bundle \(item.id) as \(Self.partName(part)) only — wear part=\(partSlotName(part)), the rest of the body stays"
    }

    @ViewBuilder
    private func suggestions(_ taxonomy: String) -> some View {
        if !taxonomy.isEmpty { suggestionList(taxonomy) }
    }

    private func suggestionList(_ taxonomy: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let items = suggested[taxonomy], !items.isEmpty {
                Text("You May Also Like").font(.builder(20, .bold)).frame(height: 24).padding(.top, 34).padding(.bottom, 12)
                LazyVGrid(columns: grid, spacing: 20) { ForEach(items.prefix(12)) { catalogTile($0) } }
            }
        }
        .task(id: taxonomy) {
            if suggested[taxonomy] == nil, let page = try? await Roblox.search("", category: taxonomy) { suggested[taxonomy] = page.items }
        }
    }

    private var outfits: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(91), spacing: 13.7, alignment: .top), count: 4), alignment: .leading, spacing: 16) {
            Button { outfitName = ""; naming = true } label: {
                VStack(alignment: .leading, spacing: 9) {
                    RoundedRectangle(cornerRadius: 8).fill(Color.tile).frame(width: 91, height: 91)
                        .overlay(Image(systemName: "plus").font(.system(size: 20, weight: .light)).foregroundStyle(Color.faint))
                    Text("Add/Edit").font(.builder(12)).lineLimit(1)
                }
            }
            .accessibilityIdentifier("addOutfit")
            ForEach(store.profile.outfits) { o in
                let on = store.profile.isWorn(o)
                Button { if on { details = o } else { store.wear(outfit: o) } } label: {
                    VStack(alignment: .leading, spacing: 9) {
                        RoundedRectangle(cornerRadius: 8).fill(Color.tile).frame(width: 91, height: 91)
                            .overlay {
                                if let picture = OutfitPictures.image(o.id) {
                                    Image(uiImage: picture).resizable().scaledToFit().padding(6)
                                }
                            }
                            .overlay(alignment: .bottom) {
                                if on {
                                    Text("Details").font(.builder(12, .medium)).foregroundStyle(Color.bg)
                                        .frame(maxWidth: .infinity).frame(height: 30)
                                        .background(Color.white.opacity(0.92), in: UnevenRoundedRectangle(bottomLeadingRadius: 6, bottomTrailingRadius: 6))
                                        .padding(2)
                                }
                            }
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(on ? Color.white : .clear, lineWidth: 2))
                        Text(o.name).font(.builder(12)).lineLimit(1)
                    }
                }
                .accessibilityIdentifier("outfit")
                .accessibilityLabel(on ? "\(o.name), worn. Details" : o.name)
            }
        }
    }

    private func owned(_ list: [Item], part: Int? = nil) -> some View {
        VStack(spacing: 0) {
            LazyVGrid(columns: grid, spacing: 20) {
                ForEach(Array(list.prefix(shown))) { item in
                    // In a part slot, tapping a package is "put on" even when the same package is
                    // already worn whole — and tapping it again takes it off. `part` is what tells the
                    // service to fold the package down to this one asset.
                    let on = part.map { !(item.wearing && item.part == $0) } ?? !item.wearing
                    Button {
                        if let part, on { Probe.say(partLine(item, part)) }
                        store.wear(item, on, part: part)
                    } label: { tile(item, showCreator: false) }
                        .accessibilityIdentifier("inventoryItem")
                        .contextMenu {
                            Button("Change price") { priceText = item.price.map(String.init) ?? ""; pricing = item }
                            Button("Open its page") { open(.item(item)) }
                            Button("Remove", role: .destructive) { store.profile.items.removeAll { $0.same(item) } }
                        }
                }
            }
            if list.count > shown { moreRows }
        }
    }

    /// The sentinel under a list: the next six rows are built when it comes into view. Nothing is
    /// thrown away — the grid only ever holds what has been scrolled to.
    private var moreRows: some View {
        ProgressView().tint(Color.faint).frame(maxWidth: .infinity).padding(.top, 24)
            .onAppear { if shown < 96 { shown += 6 } }
            .accessibilityIdentifier("moreRows")
    }

    /// One row of the skin's own clips. A struct rather than a tuple because `ForEach` needs a key
    /// path and Swift has no key paths to tuple elements.
    private struct SkinClip: Identifiable {
        let name: String
        let id: Int64
    }

    /// The clips the last skin brought — plus the one kept on the profile, which is what survives a
    /// relaunch (`lookAnimations` is per-look and rebuilt on the next install). Listing them is the
    /// whole of "the skin's animation stays available": none of them is played until a finger taps
    /// one, and the character in the editor stands in the idle this build ships.
    private var skinClips: [SkinClip] {
        var out = store.lookAnimations.sorted { $0.key < $1.key }.map { SkinClip(name: $0.key, id: $0.value) }
        if let kept = store.profile.animation, let name = store.profile.animationName,
           !out.contains(where: { $0.id == kept }) {
            out.insert(SkinClip(name: name, id: kept), at: 0)
        }
        return out
    }

    /// What the "Playing" box says under the name. A kept clip is named there on purpose: it is the
    /// line that tells the owner the Ninja's animation is still his, one tap away, while the figure
    /// on the stand is the build's own idle.
    private var playingSubtitle: String {
        if store.profile.animationPicked, let id = store.profile.animation {
            return "Animation asset \(id)"
        }
        if let kept = store.profile.animation, let name = store.profile.animationName {
            return "Kept from the skin you copied: \(name) (asset \(kept)) — tap it below to play"
        }
        return "The stance this build ships with"
    }

    /// The Animations shelf: what the character is playing, and every animation package the catalog
    /// offers to put on instead — the skin's own included, once a copied avatar brought one.
    private var animationPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Playing").font(.builder(20, .bold)).frame(height: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(store.profile.animationPicked ? (store.profile.animationName ?? "Animation") : "Rthro idle")
                    .font(.builder(15.5, .medium)).lineLimit(1)
                Text(playingSubtitle)
                    .font(.builder(12.5)).foregroundStyle(Color.faint).lineLimit(2)
                // What is actually bound to the skeleton — the clip the service read, not the name the
                // shelf printed: a picked clip is a real KeyframeSequence with its own bones and
                // length, and this is the line that says it arrived and loops. A skin's clip that was
                // only KEPT is not here, because nothing of it is on the rig.
                if let clip = AvatarScene.clip {
                    // The name comes first, the way the original names the clip it is playing: it is
                    // what tells "Locomotion_Ninja_Idle_v2" from a random emote at a glance — and what
                    // the shots lane reads back from this line.
                    Text("\(clip.name ?? "clip") · \(clip.bones.count) bones · \(Int(clip.duration.rounded())) s · \(clip.loop ? "loops" : "one shot")")
                        .font(.builder(11.5)).foregroundStyle(Color.faint).lineLimit(1)
                }
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.tile, in: RoundedRectangle(cornerRadius: 10))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("animationNow")

            // What the copied skin brought with it: an outfit definition carries its animations
            // (`Idle`, `Run`, …) and the service reads them out of it. The skin's clip is NOT put on
            // the stand by itself — the editor is the stance, as in the original — so this list is
            // where it lives until the owner picks one.
            if !skinClips.isEmpty {
                Text("From this look").font(.builder(20, .bold)).frame(height: 24).padding(.top, 22)
                Text("The skin you copied brought these with it. The character stands in its own idle until you pick one.")
                    .font(.builder(12.5)).foregroundStyle(Color.faint).padding(.top, 2)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(skinClips) { clip in
                            let on = store.profile.animationPicked && store.profile.animation == clip.id
                            let kept = !store.profile.animationPicked && store.profile.animation == clip.id
                            Button {
                                Task { await store.play(animation: clip.id, named: clip.name, picked: true) }
                            } label: {
                                HStack(spacing: 5) {
                                    Text(clip.name).font(.builder(13.5)).lineLimit(1)
                                    if kept {
                                        Text("kept").font(.builder(10.5))
                                            .foregroundStyle(on ? Color.bg : Color.faint)
                                    }
                                }
                                .padding(.horizontal, 11).frame(height: 28)
                                .foregroundStyle(on ? Color.bg : Color.faint)
                                .background(on ? Color.ink : Color.tile, in: RoundedRectangle(cornerRadius: 8))
                            }
                            .accessibilityIdentifier("lookAnimation-\(clip.name)")
                            .accessibilityLabel(on ? "\(clip.name), playing" : (kept ? "\(clip.name), kept — tap to play" : clip.name))
                        }
                    }
                }
                .padding(.top, 8)
            }

            Text("Animation packages").font(.builder(20, .bold)).frame(height: 24).padding(.top, 22)
            // The way out of a pick: any package can be put on, so the stance the build ships with
            // has to be one of the choices as well, not a state you can only get back by relaunching.
            Button { store.restoreIdle() } label: {
                HStack(spacing: 7) {
                    Image(systemName: store.profile.animationPicked ? "arrow.uturn.backward" : "checkmark")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Rthro idle").font(.builder(13.5))
                    Text("the stance this build ships with").font(.builder(11.5)).foregroundStyle(Color.faint)
                }
                .foregroundStyle(store.profile.animationPicked ? Color.faint : Color.ink)
                .padding(.horizontal, 11).frame(height: 30)
                .background(Color.tile, in: RoundedRectangle(cornerRadius: 8))
            }
            .accessibilityIdentifier("animationReset")
            .accessibilityLabel(store.profile.animationPicked ? "Rthro idle" : "Rthro idle, playing")
            if animationChoices.isEmpty {
                ProgressView().tint(Color.faint).frame(maxWidth: .infinity).padding(.top, 18)
            } else {
                LazyVGrid(columns: grid, spacing: 20) {
                    ForEach(Array(animationChoices.prefix(shown))) { item in
                        Button { chooseAnimation(item) } label: {
                            ItemCard(item: item, showCreator: true)
                                .overlay(alignment: .topTrailing) {
                                    if playing(item) {
                                        Image(systemName: "checkmark.circle.fill").font(.builder(24))
                                            .foregroundStyle(.white, Color.bloxBlue).padding(6)
                                    }
                                }
                        }
                        .accessibilityIdentifier("animationChoice")
                        .accessibilityLabel(playing(item) ? "\(item.name), playing" : item.name)
                    }
                }
                if animationChoices.count > shown { moreRows }
            }
        }
        .task {
            if animationChoices.isEmpty {
                animationChoices = (try? await Roblox.search("", category: Self.categories["Animations"]))?.items ?? []
            }
        }
    }

    /// A package row is "playing" only if a person's tap put it there and it is still the one being
    /// shown: a clip only KEPT from a skin must not wear a checkmark, because the figure is standing
    /// in the build's idle.
    private func playing(_ item: Item) -> Bool {
        guard store.profile.animationPicked else { return false }
        return item.bundle ? store.profile.animationName == item.name : store.profile.animation == item.id
    }

    private func chooseAnimation(_ item: Item) {
        Task {
            if item.bundle { await store.play(animationBundle: item.id, named: item.name) }
            else { await store.play(animation: item.id, named: item.name, picked: true) }
        }
    }

    private func tile(_ item: Item, showCreator: Bool) -> some View {
        let worn = store.isWorn(item)
        return ItemCard(item: item, showCreator: showCreator)
            .overlay(alignment: .topTrailing) {
                if worn {
                    Image(systemName: "checkmark.circle.fill").font(.builder(24))
                        .foregroundStyle(.white, Color.bloxBlue).padding(6)
                        .accessibilityLabel("Wearing")
                }
            }
    }

    private func choose(_ c: String) {
        customize = false
        category = c
        sub = nil
        query = ""
        Task { await load() }
    }

    private func toggleSearch() {
        customize = false
        withAnimation { searching.toggle() }
        if searching {
            compose("")
        } else {
            composing = false
            typing = false
            refine = nil
            topics = []
            if !query.isEmpty {
                query = ""
                Task { await load() }
            }
        }
    }

    private func load() async {
        asked += 1
        let mine = asked
        let q = searchText, taxonomy = self.taxonomy
        loading = true
        failure = nil
        shown = 9                                   // a new shelf starts with three rows, not thirty
        scrollY = 0
        for (attempt, pause) in [0, 2, 5].enumerated() {
            if attempt > 0 { try? await Task.sleep(for: .seconds(pause)) }
            guard mine == asked else { return }
            do {
                let page = try await Roblox.search(q, category: taxonomy)
                guard mine == asked else { return }
                results = page.items
                next = page.next
                failure = page.items.isEmpty ? "Nothing found." : nil
                if hunting, !query.isEmpty, refine == nil {
                    let asked = query, found = await Roblox.topics(asked, among: page.items)
                    if asked == query, mine == self.asked { topics = found }
                }
                break
            } catch {
                guard mine == asked else { return }
                failure = error.localizedDescription
            }
        }
        loading = false
        if styles.isEmpty, let page = try? await Roblox.search("", category: Self.categories["Avatars"]) {
            styles = page.items
        }
    }

    private func loadMore() async {
        guard let cursor = next, !loading else { return }
        let mine = asked
        loading = true
        defer { loading = false }
        guard let page = try? await Roblox.search(searchText, category: taxonomy, cursor: cursor),
              mine == asked else { return }
        results += page.items.filter { new in !results.contains { $0.same(new) } }
        next = page.next
    }

    private func savePrice() {
        defer { pricing = nil }
        guard let item = pricing else { return }
        guard let i = store.profile.items.firstIndex(where: { $0.same(item) }) else {
            priceProblem = "\(item.name) is no longer in your inventory."
            return
        }
        let t = priceText.trimmingCharacters(in: .whitespaces)
        guard t.isEmpty || t == digits(in: t) else {
            priceProblem = "A price is digits only, like 1500. Leave it empty for Off Sale."
            return
        }
        store.profile.items[i].price = t.isEmpty ? nil : number(from: t)
    }
}

/// The list's own scroll offset in the sheet's coordinate space: 0 at the top, negative once it has
/// scrolled. The sheet asks this before taking a downward drag off the list — without it a pull on a
/// scrolled list would drag the sheet instead of the list.
private struct SheetScrollTop: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct BuildSlider: View {
    let name: String
    let range: ClosedRange<Double>
    let value: Double
    let commit: (Double) -> Void
    @State private var shown: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(name).font(.builder(14.5, .medium))
                Spacer()
                Text("\(Int(((shown ?? value) * 100).rounded()))%").font(.builder(14.5)).foregroundStyle(Color.faint)
            }
            Slider(value: Binding(get: { shown ?? value }, set: { shown = $0 }), in: range, step: 0.01) { editing in
                if !editing, let v = shown {
                    commit(v)
                    shown = nil
                }
            }
            .tint(Color.bloxBlue)
        }
    }
}
