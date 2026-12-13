import Foundation

public struct Item: Codable, Identifiable, Hashable, Sendable {
    public var id: Int64
    public var bundle: Bool
    public var name: String
    public var creator: String
    public var price: Int?
    public var thumb: String?
    public var wearing: Bool
    public var creatorVerified: Bool?
    public var limited: Bool?
    public var copied: Bool?
    public var kind: Int?
    /// Roblox's bundle type for a bundle row: 1 = an avatar/body package, 2 = an animation package.
    /// It is what tells a Korblox leg bundle from a walk animation in the same list.
    public var bundleType: Int?
    /// The asset types inside a bundle (`bundledItems[].assetType`), which is what makes a body
    /// package routable to the part it actually contains: Korblox Deathspeaker carries 27/28/29/30/31,
    /// while a one-part package carries exactly one of them. Optional so an old cached row still decodes.
    public var parts: [Int]?
    /// Set when this row is worn **as one part of its package** — the asset type of the slot that was
    /// tapped ("Left Leg" → 30). The service folds the bundle down to that one asset and leaves the
    /// rest of the body alone; nil means the whole package goes on, which is what the Full Body slot
    /// sends. It travels in `wear` (`{"id":244,"bundle":true,"part":30}`), so a wear replays the same
    /// way after a relaunch.
    public var part: Int?

    /// The part asset types this row carries, bundle or not.
    public var partTypes: [Int] { parts ?? (kind.map { [$0] } ?? []) }

    public static let bodyPartTypes: Set<Int> = [17, 27, 28, 29, 30, 31, 76, 77, 78, 79]

    public static let background = 92
    public var isBackground: Bool { kind == Item.background }
    public var isAnimationBundle: Bool { bundle && bundleType == 2 }

    public init(id: Int64, bundle: Bool = false, name: String, creator: String = "Roblox", price: Int?,
                thumb: String? = nil, wearing: Bool = false, creatorVerified: Bool? = nil, limited: Bool? = nil,
                kind: Int? = nil, bundleType: Int? = nil, parts: [Int]? = nil, part: Int? = nil) {
        self.id = id; self.bundle = bundle; self.name = name; self.creator = creator
        self.price = price; self.thumb = thumb; self.wearing = wearing; self.creatorVerified = creatorVerified
        self.limited = limited; self.kind = kind; self.bundleType = bundleType; self.parts = parts
        self.part = part
    }

    public func same(_ other: Item) -> Bool { id == other.id && bundle == other.bundle }
    public var key: String { (bundle ? "b" : "") + "\(id)" }

    public var showsCreatorCheck: Bool { creatorVerified ?? (creator == "Roblox") }
}

public struct Outfit: Codable, Identifiable, Hashable, Sendable {
    public var id: Int
    public var name: String
    public var keys: [String]
    public init(id: Int, name: String, keys: [String]) { self.id = id; self.name = name; self.keys = keys }
}

public enum Shelf: String, CaseIterable, Sendable {
    case avatars = "Avatars", body = "Body", clothing = "Clothing", accessories = "Accessories", backgrounds = "Backgrounds"
    case animations = "Animations"

    public static func of(_ item: Item) -> Shelf {
        if item.bundle { return item.isAnimationBundle ? .animations : .avatars }
        switch item.kind ?? 0 {
        case 17, 18, 27...31, 41, 76...79: return .body
        case 2, 11, 12, 64...72: return .clothing
        case Item.background: return .backgrounds
        case 48...56, 61: return .animations                    // walk, run, jump... and emotes
        default: return .accessories
        }
    }

    public var slots: [Slot] { Slot.all.filter { $0.shelf == self } }
}

public struct Slot: Hashable, Sendable {
    public let name: String
    public let shelf: Shelf
    public let kinds: Set<Int>
    public let taxonomy: String
    /// Body packages (Korblox Deathspeaker, Rthro, …) are bundles, not assets: without this the
    /// Full Body slot could never hold the very thing people mean by "a body", and Korblox's legs
    /// had nowhere to be picked from.
    public let takesBundles: Bool

    public init(name: String, shelf: Shelf, kinds: Set<Int>, taxonomy: String, takesBundles: Bool = false) {
        self.name = name; self.shelf = shelf; self.kinds = kinds; self.taxonomy = taxonomy; self.takesBundles = takesBundles
    }

    public func holds(_ item: Item) -> Bool {
        if item.bundle {
            if item.isBackground { return false }
            // A body package belongs to Full Body, and to every part slot its own contents name:
            // Korblox Deathspeaker carries 27/28/29/30/31, so it is pickable from Torso, both arms,
            // both legs and the head, not only from the legs. A one-part package (30 alone) lands
            // in the leg slot and nowhere else.
            if takesBundles { return item.bundleType == nil || item.bundleType == 1 }
            guard item.bundleType == 1, !kinds.isEmpty else { return false }
            // A package whose own asset types are unknown (the answer carried no `bundledItems`, or
            // the row came from a shelf that does not list them) is still offered here: the service
            // checks the real types and answers with the part or with nothing at all, so offering it
            // can never wear a whole body from a part slot — refusing it would hide Korblox from
            // "Left Leg", which is the owner's report.
            if item.parts == nil { return true }
            return !kinds.isDisjoint(with: item.partTypes)
        }
        guard let kind = item.kind else { return shelf == .accessories && name == "Other" }
        return kinds.contains(kind)
    }

    /// The R15 part this slot is about, when it is about one.
    public var partKinds: Set<Int> { shelf == .body && kinds.count == 1 ? kinds : [] }

    /// The single asset type this slot is about, when it is about one: that is what the shelf uses
    /// to say "Left Leg" instead of the umbrella "Body".
    public var exactKind: Int? { kinds.count == 1 ? kinds.first : nil }

    /// The catalog taxonomy of body PACKAGES. A part slot asks for it as well as for its own part
    /// taxonomy, because a package is what carries a named body: Korblox's torso and legs live in
    /// bundle `Korblox Mage`, and only the packages listing them can put them in the right slot.
    public static let bodyPackages = "kfHzJwaNYM8s2CWRqYUhRa"

    public static let all: [Slot] = [
        // Full Body is the body PACKAGES slot (bundles); a single part is routed to its own part
        // slot by the asset types the package carries, never swallowed here.
        Slot(name: "Full Body", shelf: .body, kinds: [], taxonomy: "kfHzJwaNYM8s2CWRqYUhRa", takesBundles: true),
        Slot(name: "Head", shelf: .body, kinds: [17, 79, 18, 76, 77, 78], taxonomy: "s5NLP7BS9PRLKvUVca4XKg"),
        Slot(name: "Hair", shelf: .body, kinds: [41], taxonomy: "d6a7M7r9MMrpf7z7VxW9ZS"),
        // One slot per R15 part: choosing "Left Leg" shows the leg assets themselves (Korblox's own
        // leg is assetType 30), which "Full Body" used to bury under five types at once.
        Slot(name: "Torso", shelf: .body, kinds: [27], taxonomy: "mwkR3QvDBVzYk4o9RAVVa2"),
        Slot(name: "Right Arm", shelf: .body, kinds: [28], taxonomy: "mwkR3QvDBVzYk4o9RAVVa2"),
        Slot(name: "Left Arm", shelf: .body, kinds: [29], taxonomy: "mwkR3QvDBVzYk4o9RAVVa2"),
        Slot(name: "Right Leg", shelf: .body, kinds: [31], taxonomy: "mwkR3QvDBVzYk4o9RAVVa2"),
        Slot(name: "Left Leg", shelf: .body, kinds: [30], taxonomy: "mwkR3QvDBVzYk4o9RAVVa2"),
        Slot(name: "Build", shelf: .body, kinds: [], taxonomy: ""),
        Slot(name: "Skin", shelf: .body, kinds: [], taxonomy: ""),       // its colour
        Slot(name: "Top", shelf: .clothing, kinds: [64, 65], taxonomy: "pJ71PxerdfEuarTNRtSZYs"),
        Slot(name: "Outerwear", shelf: .clothing, kinds: [67, 68], taxonomy: "kPZpEVNdProGcqMbj1jDKJ"),
        Slot(name: "Bottom", shelf: .clothing, kinds: [66, 69, 72], taxonomy: "1MvRtnnsy2FJWmkErSBxBa"),
        Slot(name: "Shoes", shelf: .clothing, kinds: [70, 71], taxonomy: "uLRgNoJ1awZkhpVw9WyvKo"),
        Slot(name: "Shirt Classic", shelf: .clothing, kinds: [11], taxonomy: "2a2rf9qyeTd8W5iegK2Prc"),
        Slot(name: "Pants Classic", shelf: .clothing, kinds: [12], taxonomy: "49cFNAJWuwiJJVUSADG6DR"),
        Slot(name: "T-Shirt Classic", shelf: .clothing, kinds: [2], taxonomy: "43H35nJKHzCQM63q3wPaJG"),
        Slot(name: "Head", shelf: .accessories, kinds: [8], taxonomy: "thukPQUFe5EHxRrtsgq43u"),
        Slot(name: "Face", shelf: .accessories, kinds: [42], taxonomy: "b5rkQhGSfwhfTK177y6ERa"),
        Slot(name: "Neck", shelf: .accessories, kinds: [43], taxonomy: "tvckLAbtDAGwF9Y2sph2Ce"),
        Slot(name: "Back", shelf: .accessories, kinds: [46], taxonomy: "7yGywzp5JeDsNjhXWJqSw3"),
        Slot(name: "Waist", shelf: .accessories, kinds: [47], taxonomy: "6jYQPDtkVwQZcKtvVpyYAN"),
        Slot(name: "Shoulder", shelf: .accessories, kinds: [44], taxonomy: "8i1sggNTrxoN799hpRrR1S"),
        Slot(name: "Front", shelf: .accessories, kinds: [45], taxonomy: "kj535RzJxHTCnXPBLo5KaE"),
        Slot(name: "Gear", shelf: .accessories, kinds: [19], taxonomy: "gUtxkR951g3VPgRkb5ay8u"),
        Slot(name: "Other", shelf: .accessories, kinds: [], taxonomy: "wNYJso48d1XnhMyFWT3oX3"),   // type not known (yet)
        Slot(name: "Emotes", shelf: .animations, kinds: [61], taxonomy: "ioNxAT977DFP2hMnAJbsbF"),
        Slot(name: "Animations", shelf: .animations, kinds: [48, 49, 50, 51, 52, 53, 54, 55, 56], taxonomy: "whf6kUVBwk2xdwKUmRYN6G"),
    ]
}

public struct ItemDetail: Equatable, Sendable {
    public var item: Item
    public var favorites: Int
    public var type: String
    public var description: String
    public var parts: [Item]
    public var bundleType: Int?

    public var placement: String {
        if item.bundle { return item.isAnimationBundle ? "Animations" : (bundleType == 1 ? "Body | Full Body" : "Avatars") }
        let shelf = Shelf.of(item)
        // the narrowest slot that holds it: a Korblox leg is "Body | Left Leg", not "Body | Full Body"
        let slot = shelf.slots.filter { $0.holds(item) && $0.name != "Other" }
            .min { $0.kinds.count < $1.kinds.count }
        guard let slot else { return shelf.rawValue }
        return "\(shelf.rawValue) | \(slot.name)"
    }
}

public struct ItemInfo: Equatable, Sendable {
    public var description: String
    public var type: String
    public var limited: Bool
    public var created: String
}
