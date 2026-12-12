import SwiftUI
import SalBloxKit

@MainActor
final class Store: ObservableObject {
    @Published var profile: Profile { didSet { if profile != oldValue { reindex(); scheduleSave() } } }
    /// Item key → the copy in the wardrobe, and the keys that are on. Rebuilt once per profile change
    /// instead of scanned per tile: a shelf of forty tiles used to walk the whole wardrobe once for
    /// each of them on every scroll frame, which is part of why dragging it felt heavy.
    @Published private(set) var ownedByKey: [String: Item] = [:]
    @Published private(set) var wornKeys: Set<String> = []
    @Published private(set) var avatar: UIImage?
    @Published private(set) var modelVersion = 0
    @Published private(set) var drawing = false
    @Published var drawNote = ""                     // what came of the last drawing ("2 more this hour", or why not)
    @Published var toast: String?
    @Published private(set) var saveProblem = ""
    @Published private(set) var undone: [[String]] = []
    @Published private(set) var redone: [[String]] = []
    /// The animations the last look itself carried (`animations` in the definition: Idle, Walk, Run…).
    /// They are what the Animations shelf lists first, so a copied skin's own stance is one tap away.
    @Published private(set) var lookAnimations: [String: Int64] = [:]
    /// No profile.json yet (or a bare "Player1" with nothing in it): the first screen has to ask for a name.
    @Published private(set) var needsName = false
    /// The account the avatar service is logged into, offered as the default on that first screen.
    @Published private(set) var serverName: String?

    static let dir: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    static let profileFile = dir.appendingPathComponent("profile.json")
    static let avatarFile = dir.appendingPathComponent("avatar.png")
    private var pendingSave: DispatchWorkItem?

    private func reindex() {
        var byKey: [String: Item] = [:]
        var worn: Set<String> = []
        for item in profile.items {
            byKey[item.key] = item
            if item.wearing { worn.insert(item.key) }
        }
        ownedByKey = byKey
        wornKeys = worn
    }

    /// The wardrobe copy of a catalog row, by key: the shelf asks this for every tile it paints, and
    /// walking fifty items per tile per scroll frame is what made the skins picker feel heavy.
    func owns(_ item: Item) -> Item? { ownedByKey[item.key] }
    func isWorn(_ item: Item) -> Bool { wornKeys.contains(item.key) }

    init() {
        var loaded = Profile()
        var problem = ""
        let stored = try? Data(contentsOf: Self.profileFile)
        if let data = stored {
            if let p = Profile.load(data) {
                loaded = p
            } else {
                let aside = Self.dir.appendingPathComponent("profile.unreadable-\(Int(Date().timeIntervalSince1970)).json")
                try? FileManager.default.copyItem(at: Self.profileFile, to: aside)
                problem = "Your saved profile couldn't be read, so the app started fresh. The old file was kept as \(aside.lastPathComponent)."
            }
        }
        profile = loaded
        reindex()
        saveProblem = problem
        #if DEBUG
        // The shots lane has no fingers. `-uitest` means "start from nothing and draw the account
        // the service holds": the name screen is skipped, firstRun adopt the service's own name and
        // look. A `-uitest-user <name>` is still honoured as an explicit override.
        let uitest = ProcessInfo.processInfo.arguments.contains("-uitest")
        if let seed = Self.seededUser {
            profile.username = seed
            if profile.displayName.isEmpty || profile.displayName == "Player1" { profile.displayName = seed }
            if profile.robux == 0 { profile.robux = 100_000 }
        }
        #endif
        avatar = UIImage(contentsOfFile: Self.avatarFile.path)
        #if DEBUG
        // The shots lane starts from the state a real phone was left in: a profile whose last
        // animation was adopted from a copied skin. `-uitest-carried <asset id>` seeds exactly that,
        // so the lane can prove the launch path refuses a clip that is not a stance instead of
        // dancing through the idle frames.
        if let carried = Self.seededCarried, profile.animation == nil {
            profile.animation = carried
            profile.animationName = nil
            profile.animationPicked = false
            Probe.say("anim: lane seam — the saved profile carries \(carried) from a skin (-uitest-carried)")
        }
        #endif
        Task {
            if await AvatarScene.prepare() { modelVersion = 1 }
            if let saved = profile.animation {
                if profile.animationPicked {
                    // one a finger chose on the shelf is put back on the rig exactly as it was
                    await play(animation: saved, named: profile.animationName, picked: true)
                } else {
                    // a clip a skin carried is KEPT, never played: the editor always opens on the idle
                    // this build ships, the way Roblox's own editor does. The id stays on the profile
                    // so the Animations shelf still lists it and one tap can play it.
                    AvatarScene.setClip(nil)
                    let kept = "anim: kept clip " + String(saved) + " from a skin → editor stands default idle (not picked, still on the profile)"
                    Probe.say(kept)
                }
            }
        }
        needsName = stored == nil || profile.username.isEmpty
            || (profile.username == "Player1" && profile.items.isEmpty)
        #if DEBUG
        if uitest { needsName = false }
        #endif
        Probe.say("init: user=\(profile.username) items=\(profile.items.count) needsName=\(needsName) model=\(ModelFiles.exists)")
        #if DEBUG
        let seeded = Self.seededCopy
        #endif
        if needsName {
            Task { serverName = await Roblox.me()?.name }     // prefilled on the first screen, never applied behind the user's back
        } else if profile.items.isEmpty || profile.username == "Player1" {
            Task {
                await self.firstRun()
                #if DEBUG
                if let name = seeded { await self.copySeededSkin(name) }
                #endif
            }
        }
        #if DEBUG
        if let name = seeded, !(profile.items.isEmpty || profile.username == "Player1") {
            Task { await self.copySeededSkin(name) }
        }
        #endif
    }

    #if DEBUG
    /// `-uitest-copy <user>`: the copy the owner makes on the Edit profile screen, made by the app
    /// because the shots lane has no fingers. It is the same `copyAvatar` — same resolve, same look,
    /// same install, same carried stance — so the frames after it are frames of a copied skin.
    private func copySeededSkin(_ name: String) async {
        guard !drawing else { return }
        do {
            try await copyAvatar(from: name)
            Probe.say("anim: lane seam — copied \(name); the skin's own stance went through the gate")
        } catch {
            Probe.say("anim: lane seam — copying \(name) failed: \(error.localizedDescription)")
        }
    }
    #endif

    /// The onboarding name: written to profile.json at once, so a slow avatar can never lose it.
    func setName(_ raw: String) {
        let clean = String(raw.trimmingCharacters(in: .whitespaces).prefix(20))
        guard !clean.isEmpty else { return }
        profile.username = clean
        if profile.displayName.isEmpty || profile.displayName == "Player1" || profile.displayName == "Player" {
            profile.displayName = clean
        }
        if profile.robux == 0 { profile.robux = 100_000 }
        needsName = false
        saveNow()
    }

    /// A brand-new install has no name, no Robux and no wardrobe. The avatar service knows whose
    /// cookie it holds, so one call fills all three — Me/Avatar stops being an empty "Player1" screen.
    private func firstRun() async {
        let t0 = Date()
        Probe.say("firstRun: asking the service for the account")
        guard let me = await Roblox.wardrobe() else { Probe.say("firstRun: /me/wardrobe gave no answer"); return }   // service asleep: ask again next launch
        Probe.say("firstRun: name=\(me.name) items=\(me.items.count) look=\(me.look != nil)")
        if profile.username.isEmpty || profile.username == "Player1" {
            profile.username = me.name
            profile.displayName = me.displayName
        }
        if profile.robux == 0 { profile.robux = 100_000 }
        if profile.items.isEmpty, !me.items.isEmpty {
            for item in me.items {
                var copy = item
                copy.copied = true
                copy.wearing = item.wearing
                profile.wear(copy, item.wearing)     // what the account actually has on
            }
            undone = []
            redone = []
        }
        if let look = me.look {
            do {
                try await install(look, since: t0)
                Probe.say("firstRun: model installed")
            } catch {
                Probe.say("firstRun: install failed \(error.localizedDescription)")
            }
            profile.definition = look.definition
            // the stance the account was wearing is played by `install` above — one path for it, so a
            // first run and a later copy behave the same.
        } else {
            Probe.say("firstRun: the wardrobe answer carried no look")
        }
        profile.drawn = drawSignature(profile.items, profile.definition)
        saveNow()
    }

    static func wipe() {
        try? FileManager.default.removeItem(at: profileFile)
        try? FileManager.default.removeItem(at: avatarFile)
        ModelFiles.wipe()
    }

    #if DEBUG
    /// `-uitest-user <name>`: the name the shots lane wants the simulator to start as.
    private static var seededUser: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-uitest-user"), i + 1 < args.count else { return nil }
        let name = args[i + 1].trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    /// `-uitest-carried <asset id>`: the animation a copied skin left on the saved profile. The
    /// shots lane starts in that state — a real phone was left in it — and the launch path has to
    /// refuse the clip instead of dancing through the idle frames.
    private static var seededCarried: Int64? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-uitest-carried"), i + 1 < args.count,
              let id = Int64(args[i + 1]), id > 0 else { return nil }
        return id
    }

    /// `-uitest-copy <user>`: the skin the owner copies on the Edit profile screen. The lane cannot
    /// press that button, so the app runs the same `copyAvatar` once the first look is installed.
    private static var seededCopy: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-uitest-copy"), i + 1 < args.count else { return nil }
        let name = args[i + 1].trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }
    #endif

    // MARK: Saving

    private func scheduleSave() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        do {
            try JSONEncoder().encode(profile).write(to: Self.profileFile, options: .atomic)
            if saveProblem.hasPrefix("Couldn't save") { saveProblem = "" }
        } catch {
            saveProblem = "Couldn't save your changes: \(error.localizedDescription)"
        }
    }

    // MARK: Wearing, with undo

    /// A worn row as the undo stack and the "did anything change" test see it: the part a package was
    /// worn as is part of the state, or wearing Korblox whole and then its left leg alone would look
    /// like no change at all and the screen would not redraw.
    private func stamp(_ item: Item) -> String { item.key + (item.part.map { ":p\($0)" } ?? "") }
    private var worn: [String] { profile.wearing.map(stamp) }

    func wear(_ item: Item, _ on: Bool, part: Int? = nil) {
        let before = worn
        profile.wear(item, on, part: part)
        if worn != before {
            undone.append(before)
            redone = []
            drawSoon()
        }
    }

    func undo() {
        guard let keys = undone.popLast() else { return }
        redone.append(worn)
        setWorn(keys)
        drawSoon()
    }

    func redo() {
        guard let keys = redone.popLast() else { return }
        undone.append(worn)
        setWorn(keys)
        drawSoon()
    }

    func setBody(_ definition: String) {
        guard definition != profile.definition else { return }
        profile.definition = definition
        drawSoon()
    }

    func wear(outfit: Outfit) {
        let before = worn
        setWorn(outfit.keys)
        if worn != before {
            undone.append(before)
            redone = []
            drawSoon()
        }
    }

    // MARK: Trying on

    @Published private(set) var trial: Item?

    var shown: Profile {
        guard let t = trial else { return profile }
        var p = profile
        p.wear(t)
        return p
    }

    func tryOn(_ item: Item?) {
        // The same package as a whole and as one leg are two different trials, not the same one: the
        // key alone would swallow the second tap and the leg would never be asked for.
        let same = trial?.key == item?.key && trial?.part == item?.part
        guard !same else { return }
        trial = item
        drawSoon()
    }

    func keepTrial() {
        guard let t = trial else { return }
        profile.wear(t)
        trial = nil
    }

    // MARK: Drawing on its own

    private var autoDraw: Task<Void, Never>?
    private static let drawsOnItsOwn = !ProcessInfo.processInfo.arguments.contains("-uitest")
        || ProcessInfo.processInfo.arguments.contains("-autodraw")

    private func drawSoon(after seconds: Double = 1.5, tries: Int = 0) {
        guard Self.drawsOnItsOwn else { return }
        if drawing, autoDraw != nil { return }
        autoDraw?.cancel()
        autoDraw = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled, self.shown.needsRedraw, self.modelVersion > 0 else { return }
            if self.drawing {
                self.autoDraw = nil
                return self.drawSoon(after: 2, tries: tries)
            }
            if let b = await Roblox.budget(), let left = b.left, left < 2, b.resetIn > 0 {
                guard !Task.isCancelled else { return }
                self.drawNote = "Your avatar updates in \(max(1, (b.resetIn + 59) / 60)) min"
                return self.drawSoon(after: Double(b.resetIn) + 3, tries: tries)
            }
            guard !Task.isCancelled else { return }
            let drew = await self.redraw()
            self.autoDraw = nil
            if !drew, tries < 4 { self.drawSoon(after: tries < 2 ? 6 : 60, tries: tries + 1) }      // busy or offline: try again, soon at first
            else if drew, self.shown.needsRedraw { self.drawSoon() }                  // changed again while drawing
        }
    }

    // the white bar that slides in on top, "You sent 200 Robux"
    func say(_ text: String) {
        toast = text
        Task {
            try? await Task.sleep(for: .seconds(4))
            if toast == text { toast = nil }
        }
    }

    // back from another app: a drawing that was cut off starts again at once instead of waiting out its timer
    func resumeDrawing() {
        guard shown.needsRedraw, !drawing, modelVersion > 0 else { return }
        drawNote = ""
        drawSoon(after: 0.4)
    }

    func saveOutfit(named name: String) {
        let outfit = profile.saveOutfit(named: name)
        if let png = avatar?.pngData() { try? png.write(to: Self.outfitPicture(outfit.id), options: .atomic) }
        OutfitPictures.forget(outfit.id)
        Probe.say("outfit: saved \"\(outfit.name)\" (\\(outfit.keys.count) keys)")
    }

    func deleteOutfit(_ outfit: Outfit) {
        profile.outfits.removeAll { $0.id == outfit.id }
        try? FileManager.default.removeItem(at: Self.outfitPicture(outfit.id))
        OutfitPictures.forget(outfit.id)
    }

    static func outfitPicture(_ id: Int) -> URL { dir.appendingPathComponent("outfit-\(id).png") }

    func fillKinds() async {
        let missing = profile.items.filter { $0.kind == nil && !$0.bundle }.map(\.id)
        for chunk in stride(from: 0, to: missing.count, by: 5).map({ Array(missing[$0..<min($0 + 5, missing.count)]) }) {
            let found = await withTaskGroup(of: (Int64, Int?).self) { group in
                for id in chunk {
                    group.addTask { (id, await Roblox.kind(of: id)) }
                }
                var all: [Int64: Int] = [:]
                for await (id, kind) in group { if let kind { all[id] = kind } }
                return all
            }
            for i in profile.items.indices where !profile.items[i].bundle && profile.items[i].kind == nil {
                profile.items[i].kind = found[profile.items[i].id]
            }
        }
    }

    private func setWorn(_ keys: [String]) {
        for i in profile.items.indices {
            let on = keys.contains(stamp(profile.items[i]))
            profile.items[i].wearing = on
            if !on { profile.items[i].part = nil }
        }
    }

    // MARK: The animation

    /// Put a clip on the character.
    ///
    /// The id is kept on the profile, so a relaunch plays the same animation without asking again, and
    /// `modelVersion` is bumped so every live stage re-dresses with the new keys. The clip itself is
    /// the service's reading of the animation asset — the phone never parses Roblox's binary.
    /// `picked` records that a person tapped this row on the shelf: the next skin that carries a
    /// stance of its own must not take it away, and only a picked clip is allowed on the rig.
    ///
    /// **A clip nobody picked is KEPT, not played.** The editor stands in the idle this build ships —
    /// one pose and a breath — exactly like the original, where a skin's animation belongs to the skin
    /// and the editor shows the stance. Copying a Ninja used to put its locomotion clip on the stand
    /// (build 61: «всё кроме idle, танцует или бежит»), and even the refused ones left the figure
    /// looking like something it was not. So a carried clip is read once for the diagnosis, written
    /// down, stored on the profile, and listed on the Animations shelf; a tap on that row (`picked`)
    /// is the only thing that ever puts it on the rig.
    func play(animation id: Int64, named name: String?, picked: Bool = false, carried: Bool = false) async {
        guard let clip = await AnimationLibrary.shared.clip(id: id) else {
            if !picked {
                // still kept: an asset the service could not read today may read tomorrow, and the
                // owner's rule is that a skin's clip is not thrown away, only not played.
                keep(id: id, named: name,
                     why: "anim: carried " + quoted(name ?? String(id)) + " — could not be read → kept on profile, editor stands default idle")
                return
            }
            note("That animation couldn't be read, so the avatar keeps the one it has.")
            standDefault("anim: skin clip \(id) — could not be read → default idle")
            return
        }
        if !picked {
            let read = clip.stance
            // The clip's own name first: "Locomotion_Ninja_Idle_v2" is what the shelf should list and
            // what makes the probe line readable — the slot's name ("Animations", "Idle") is only a
            // fallback for an asset the service read without one.
            let shown = clip.name ?? name ?? "?"
            // Built from locals on purpose: a probe line with nested quotes in one interpolation is
            // where this file's compile errors have always hidden.
            let head = "anim: carried " + quoted(shown) + " — " + read.kindText
            // The device log settled it: the copied skin's slot held "Cute Sit - v008 APPROVED", a
            // 23.5 s emote — playing the skin's clip is what made the figure dance on the stand.
            // The original Roblox editor does exactly this too: it shows the STANDARD idle, and the
            // skin's own animation applies in-game, not on the customize screen. So: keep the clip
            // on the profile (the Animations shelf still lists and plays it on a tap), stand in the
            // build's own lively idle.
            keep(id: id, named: shown,
                 why: head + " (" + read.detail + ") → kept on profile; editor shows the standard idle, as in the original")
            return
        }
        adopt(clip, id: id, named: name ?? clip.name, picked: true, carried: carried)
    }

    /// Back to the stance this build ships with — the way out of any pick, and what the Animations
    /// shelf's "Rthro idle" row sets. A clip the skin carried stays on the profile (the shelf keeps
    /// listing it); only the pick is taken off, so the figure stands again.
    func restoreIdle() {
        let changed = profile.animationPicked || AvatarScene.clip != nil
        AvatarScene.setClip(nil)
        profile.animationPicked = false
        if changed { modelVersion += 1 }
        let kept = profile.animation.map { " — the skin's clip stays on the profile (" + String($0) + ")" } ?? ""
        Probe.say("anim: back to the build's own Rthro idle" + kept)
    }

    /// Keep a skin's clip on the profile without putting it on the rig.
    ///
    /// This is the whole of the owner's rule for the editor: the id and the slot's name are stored
    /// (so the shelf lists it, a relaunch remembers it, and one tap plays it) while the character
    /// stands in the idle this build ships. Nothing is drawn from a clip here — `AvatarScene` is
    /// cleared, which is what `dress()` reads as "stance amplitude, one pose and a breath".
    private func keep(id: Int64, named name: String?, why: String) {
        AvatarScene.setClip(nil)
        profile.animation = id
        profile.animationName = name
        profile.animationPicked = false
        modelVersion += 1
        Probe.say(why)
    }

    /// A quoted name for a probe line, because the line the owner reads names the clip exactly.
    private func quoted(_ s: String) -> String { "\"" + s + "\"" }

    /// Stand in the idle this build ships with: no clip on the rig, nothing on the profile to replay.
    /// The renderer treats that as a stance — 0.35–0.65 of the clip per bone, feet planted — so the
    /// figure is alive and standing instead of a statue or a dance.
    private func standDefault(_ why: String?) {
        let changed = profile.animation != nil || AvatarScene.clip != nil || profile.animationPicked
        AvatarScene.setClip(nil)
        profile.animation = nil
        profile.animationName = nil
        profile.animationPicked = false
        if changed { modelVersion += 1 }
        if let why { Probe.say(why) }
    }

    /// The animation a look brought with it — KEPT on the profile, never put on the rig by itself.
    ///
    /// **The slot that comes first is `Animations`, not `Idle`.** Roblox keeps a skin's animation in
    /// its own slot (asset type 24, `animations` in the avatar answer) and the locomotion set
    /// (types 48–55: Climb…Walk) is a different thing — a pack. Build 59 read `Idle` first and
    /// classified it, so a Ninja crouch that swings its hips was "not an idle" and the skin's own
    /// animation never reached the stand; build 61 played every carried clip as authored and the
    /// figure "танцует или бежит". The rule now is the original's: the skin's clip is remembered and
    /// listed, the editor stands in the build's own idle, and only a tap plays it.
    ///
    /// Only a hand pick outranks it: after tapping a clip on the shelf a new copy must not take it
    /// away. Re-installing the same outfit (a hat on top, a sheet re-opened) compares ids first, so
    /// the clip is never re-read. A look that carries nothing at all leaves the build's own Rthro
    /// idle on the stand rather than the previous skin's animation — the owner's rule for an empty
    /// Animations slot.
    private func adoptCarriedStance(_ slots: [String: Int64]) {
        guard !profile.animationPicked else { return }
        // The package's own Idle (type 51) is the stance Roblox shows; the raw `Animations`
        // slot (type 24) is whatever single clip the creator attached and can be a Run — the
        // device log of build 63 caught exactly that. Idle first, then everything else.
        let order = ["Idle", "Animations", "Walk", "Run", "Jump", "Fall", "Swim", "Climb", "Death"]
        guard let pick = order.compactMap({ slot in slots[slot].map { (slot, $0) } }).first else {
            if profile.animation != nil {
                standDefault("anim: the look carries no Animations slot → default Rthro idle")
            }
            return
        }
        guard profile.animation != pick.1 else { return }
        Probe.say("anim: the look carries \(pick.0) (\(pick.1)) — reading it")
        let id = pick.1, name = pick.0
        Task { [weak self] in await self?.play(animation: id, named: name, carried: true) }
    }

    func play(animationBundle id: Int64, named name: String) async {
        guard let clip = await AnimationLibrary.shared.clip(bundle: id) else {
            note("That animation package couldn't be read. Try another one.")
            return
        }
        adopt(clip, id: clip.assetId ?? id, named: name, picked: true)
    }

    /// A skin that came with an animation brings it along: the service reports the animation asset id
    /// with the look, and this is what makes "copy this avatar" copy its animation as well as its
    /// clothes. Only a person's tap gets here (`picked: true`) — a carried clip is kept by `keep`.
    private func adopt(_ clip: AnimationClip, id: Int64?, named name: String?, picked: Bool, carried: Bool = false) {
        AvatarScene.setClip(clip, picked: picked, carried: carried)
        profile.animation = id ?? clip.assetId
        profile.animationName = name
        profile.animationPicked = picked
        modelVersion += 1
        Probe.say("anim: playing \"\(name ?? "?")\" — \(clip.bones.count) bones, \(clip.duration) s, id=\(id.map(String.init) ?? "?"), picked=\(picked), carried=\(carried)")
    }

    // MARK: Avatar

    @discardableResult
    func setAvatar(_ data: Data) -> Bool {
        guard let image = UIImage(data: data) else { return false }
        try? data.write(to: Self.avatarFile, options: .atomic)
        avatar = image
        return true
    }

    func usePhoto(_ data: Data) -> Bool {
        guard let picked = UIImage(data: data) else { return false }
        let longest = max(picked.size.width, picked.size.height)
        let scale = min(1, 1024 / max(longest, 1))
        let size = CGSize(width: picked.size.width * scale, height: picked.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in picked.draw(in: CGRect(origin: .zero, size: size)) }
        guard let png = small.pngData() else { return false }
        try? png.write(to: Self.avatarFile, options: .atomic)
        avatar = small
        ModelFiles.wipe()
        AvatarScene.forget()
        modelVersion = 0
        profile.crop = Crop(scale: 1.4, x: 0, y: 0)
        return true
    }

    func copyAvatar(from username: String) async throws {
        guard !drawing else { throw BloxError.said("The avatar is still being drawn. Try again in a moment.") }
        let asked = username.trimmingCharacters(in: .whitespaces)
        guard !asked.isEmpty else { throw BloxError.noUser }
        let user = try await Roblox.user(asked)
        // The name lands in profile.json the moment it is known, so a slow render can never cost it again.
        if profile.username.isEmpty || profile.username == "Player1" {
            profile.username = user.name
            profile.displayName = user.displayName
            saveNow()
        }
        drawing = true
        defer { drawing = false }
        // The wardrobe is the slow half — one Roblox call per worn item, up to half a minute when that
        // host is having a bad day — so it runs beside the render but is never waited for: the character
        // has to be on screen the moment the look lands, or the whole screen looks stuck.
        let wardrobe = Task<[Item], Never> { (try? await Roblox.wearing(user.id)) ?? [] }
        let t0 = Date()
        var came: Look?
        func adopt(_ look: Look) async throws {
            try await install(look, since: t0)
            profile.definition = look.definition
            profile.drawn = drawSignature(profile.items, profile.definition)
            undone = []
            redone = []
            came = look
        }
        do {
            try await adopt(Roblox.look(lookRequest(user: user.name)))
        } catch {
            // a look served from the on-disk cache can point at a model the service has swept away:
            // drop it and ask once more, for real, instead of failing where the user can see it
            Roblox.forgetLook(lookRequest(user: user.name))
            try await adopt(Roblox.look(lookRequest(user: user.name)))
        }
        // A skin with a stance of its own brings that too: the idle the service found on it, played on
        // this rig, instead of the copy standing in a pose the original never had. Started, not
        // awaited — the clip is a second round trip and the copy must not hang on it.
        if let carried = came?.animations { adoptCarriedStance(carried) }
        let items = await Self.within(12, wardrobe) ?? []
        if !items.isEmpty {
            profile.adopt(copiedItems: items)
            profile.drawn = drawSignature(profile.items, profile.definition)
        }
    }

    /// Wait for work, but not forever: the screen must never stay busy on a host that stopped answering.
    private static func within<T: Sendable>(_ seconds: Double, _ work: Task<T, Never>) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { await work.value }
            group.addTask { try? await Task.sleep(for: .seconds(seconds)); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    @discardableResult
    func redraw() async -> Bool {
        guard !drawing else { return false }
        drawing = true
        drawNote = ""
        defer { drawing = false }
        let now = shown         // with anything being tried on
        let wear = now.wearing, body = now.definition, asked = drawSignature(now.items, now.definition)
        let pressed = Date()
        do {
            let look = try await Roblox.look(lookRequest(definition: body, wear: wear))
            try await install(look, since: pressed)
            if Build.key(profile.definition) == Build.key(body) { profile.definition = look.definition }
            profile.drawn = asked
            return true
        } catch {
            note(error.localizedDescription)
            return false
        }
    }

    private func note(_ text: String) {
        drawNote = text
        guard !text.isEmpty else { return }
        Task {
            try? await Task.sleep(for: .seconds(12))
            if drawNote == text { drawNote = "" }
        }
    }

    /// `t0` is the moment the wear was asked for, so `probe.log` carries one unbroken chain from the
    /// tap to the character on screen — "about fifteen seconds" has to name a stage before anything
    /// is changed to fix it. t1 = OBJ on disk, t2 = mesh parsed and geometry built, t3 = the store
    /// version bumped (the view rebuilds on that), t4 = the round picture replaced.
    private func install(_ look: Look, since t0: Date) async throws {
        // The model comes from our own service, so it is installed first: the character has to appear
        // even when the phone cannot reach Roblox's CDN for the round picture. That CDN fetch used to
        // run first and throw, which left a fresh avatar with no model and a spinner where it should be.
        Probe.say("wear t0 asked obj=\(look.obj)")
        try await ModelFiles.install(look, since: t0)
        // On stage the moment the mesh is. The round picture is a second, slower fetch (Roblox's CDN,
        // up to a minute when that host is having a bad day); waiting for it before bumping the
        // version is what made a wear feel like fifteen seconds even when the model was local.
        modelVersion += 1
        Probe.say("wear t3 stage \(Probe.ms(t0))")
        // The look's own animations travel with it. The service already read them out of the outfit
        // definition — that is now how a WORN skin brings its stance too (the server reads the
        // animation assets 48–55 out of the set that was put on, not just out of a copied avatar).
        // A hand pick outranks them; a different skin's stance replaces the previous one.
        if look.animations != lookAnimations { lookAnimations = look.animations }
        adoptCarriedStance(look.animations)
        var picture: Data?
        if let link = look.image, let url = URL(string: link), !Self.photographs,
           let data = try? await Roblox.fetch(url), UIImage(data: data) != nil {
            picture = data
        }
        if let picture {
            setAvatar(picture)
        } else if let photo = AvatarScene.snapshot()?.pngData() {
            setAvatar(photo)
        } else {
            note("The round picture couldn't be redrawn, so it still shows the old look.")
        }
        Probe.say("wear t4 picture \(Probe.ms(t0))")
    }

    private static var photographs: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-photograph-avatar")
        #else
        return false
        #endif
    }

    func addFriend(_ username: String) async throws -> Bool {
        let person = try await Roblox.person(username)
        if let i = profile.friendList.firstIndex(where: { $0.id == person.id }) {
            profile.friendList[i].headshot = person.headshot
            return false
        }
        profile.friendList.append(person)
        return true
    }

    func addFriendById(_ id: Int64) async throws -> Bool {
        guard let p = Parse.person(try await Roblox.fetch(URL(string: "https://users.roblox.com/v1/users/\(id)")!)) else { throw BloxError.noUser }
        return try await addFriend(p.name)
    }

    // MARK: Keeping saved things fresh

    /// The purse is the account's, not this file's.
    ///
    /// `profile.robux` used to be the only wallet in the larp: it started at whatever the build
    /// seeded, went down on a buy and up on a top-up, and the mirror — the thing that actually holds
    /// the Robux and renders the Avatar Editor — never moved. Ask it on every launch and after every
    /// purchase, and keep the local number in step with its answer.
    func syncBalance() async {
        let was = profile.robux
        guard let left = await Mirror.balance() else {
            Probe.say("mirror: no balance from \(Mirror.base)/larp/balance — the local wallet stands alone (\(was))")
            return
        }
        if left != was { profile.robux = left }
        Probe.say("mirror: balance \(left) from the mirror (local was \(was))")
    }

    /// Buy on the account as well as here, then take the server's balance as the true one.
    ///
    /// The local purchase already happened when this is called (`profile.buy` ran): this only makes
    /// the mirror agree. A mirror that is down is reported, not fatal — the larp must survive its
    /// own VPS, and the item stays owned locally either way.
    func purchaseOnAccount(_ item: Item, wear: Bool) async {
        // A bundle is not an asset: Roblox sells one through its own bundle route, and writing it into
        // the mirror's ledger as `item/<bundleId>/purchase-item` would put a phantom "Purchased item"
        // in its wardrobe with a made-up asset type. The local wardrobe still takes it.
        if item.bundle {
            Probe.say("mirror: \(item.id) is a bundle — the mirror's asset ledger is left alone")
            return
        }
        guard let left = await Mirror.purchase(item, wear: wear) else {
            Probe.say("mirror: purchase of \(item.id) was not acknowledged — the item stays local only")
            return
        }
        profile.robux = left
        Probe.say("mirror: \(item.id) bought on the account (price \(item.price ?? 0), wear=\(wear))" +
                  " — server balance \(left)" +
                  (wear ? ", asset in the mirror's worn set" : ""))
    }

    func refreshSaved() async {
        await syncBalance()
        let games = profile.games + profile.experiences
        if !games.isEmpty, let now = await Roblox.playing(games.map(\.id)) {
            for i in profile.games.indices { profile.games[i].playing = now[profile.games[i].id] ?? profile.games[i].playing }
            for i in profile.experiences.indices { profile.experiences[i].playing = now[profile.experiences[i].id] ?? profile.experiences[i].playing }
        }
        guard Date().timeIntervalSince1970 - (profile.picturesAt ?? 0) > 7 * 86400 else { return }
        let tradeItems = profile.trades.flatMap { $0.giving + $0.receiving }
        let people = Array(Set(profile.friendList.map(\.id) + profile.trades.map(\.partner.id)))
        async let itemsFetched = Roblox.withThumbs(profile.items + tradeItems)
        async let facesFetched = Roblox.headshots(people)
        async let picturesFetched = Roblox.gamePictures(games.map(\.id))
        let (items, faces, pictures) = await (itemsFetched, facesFetched, picturesFetched)
        let thumbs = Dictionary(items.compactMap { i in i.thumb.map { (i.key, $0) } }, uniquingKeysWith: { a, _ in a })
        func renewItems(_ list: inout [Item]) { for i in list.indices { list[i].thumb = thumbs[list[i].key] ?? list[i].thumb } }
        func renewGames(_ list: inout [Game]) {
            for i in list.indices {
                list[i].icon = pictures.icons[list[i].id] ?? list[i].icon
                list[i].wide = pictures.wide[list[i].id] ?? list[i].wide
            }
        }
        var p = profile
        renewItems(&p.items)
        renewGames(&p.games)
        renewGames(&p.experiences)
        for i in p.friendList.indices { p.friendList[i].headshot = faces[p.friendList[i].id] ?? p.friendList[i].headshot }
        for i in p.trades.indices {
            renewItems(&p.trades[i].giving)
            renewItems(&p.trades[i].receiving)
            p.trades[i].partner.headshot = faces[p.trades[i].partner.id] ?? p.trades[i].partner.headshot
        }
        let nothingToRenew = p.items.isEmpty && people.isEmpty && games.isEmpty
        if !thumbs.isEmpty || !faces.isEmpty || !pictures.icons.isEmpty || nothingToRenew {
            p.picturesAt = Date().timeIntervalSince1970
        }
        profile = p
    }
}

/// Outfit thumbnails, decoded once.
///
/// The Customize shelf re-evaluates a cell's body on every scroll frame, and
/// `UIImage(contentsOfFile:)` inside it decoded a PNG from disk each time that happened — the
/// "picking a skin lags" the owner reported. The picture is written once per saved outfit and never
/// changes except on save or delete, so one decode per outfit per session is all that is needed.
@MainActor
enum OutfitPictures {
    private static let cache = NSCache<NSString, UIImage>()
    private static func key(_ id: Int) -> NSString { "\(id)" as NSString }

    static func image(_ id: Int) -> UIImage? {
        if let have = cache.object(forKey: key(id)) { return have }
        guard let picture = UIImage(contentsOfFile: Store.outfitPicture(id).path) else { return nil }
        cache.setObject(picture, forKey: key(id))
        return picture
    }

    static func forget(_ id: Int) { cache.removeObject(forKey: key(id)) }
}
