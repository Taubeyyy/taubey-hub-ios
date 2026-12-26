import Foundation

/// What a script is doing with the character right now (metrics.activity,
/// since script 4.0): who has it, who waits for it, and whether the app can
/// stop it.
struct Activity: Hashable {
    let now: String
    let waiting: [String]
    let stoppable: Bool

    init?(_ j: JSONValue) {
        guard j.object != nil, let now = j["now"].string, !now.isEmpty else { return nil }
        self.now = now
        waiting = j["waiting"].strings
        stoppable = j["stoppable"].bool ?? false
    }
}

/// The way to the next sacrifice: the game asks for 250 rebirths each time.
struct SacrificeProgress: Hashable {
    static let goal = 250
    let rebirths: Int

    var ready: Bool { rebirths >= SacrificeProgress.goal }
    var fraction: Double { min(1, max(0, Double(rebirths) / Double(SacrificeProgress.goal))) }
    var text: String {
        if ready { return "Bereit zum Sacrifice" }
        let left = SacrificeProgress.goal - rebirths
        return left == 1 ? "noch 1 Rebirth" : "noch \(left) Rebirths"
    }
}

extension Agent {
    var activity: Activity? { metrics["activity"].flatMap { Activity($0) } }

    /// nil for other games, and until the script has said how many rebirths.
    var sacrifice: SacrificeProgress? {
        guard game == "Fish an Anime RNG", let n = metrics["rebirths"]?.int else { return nil }
        return SacrificeProgress(rebirths: n)
    }

    /// One line on what it is doing, for the cards and rows.
    var doing: String {
        if !online { return "offline" }
        if paused { return "Pausiert" }
        if let a = activity { return a.now }
        return note.isEmpty ? "läuft" : Lingo.value(note)
    }

    /// The game's memory on the device in MB, when the script knows it.
    var memory: Double? {
        guard let m = metrics["memMb"]?.double, m > 0 else { return nil }
        return m
    }

    /// Close to the 3500 MB at which the phone's watchdog restarts the game.
    /// A script that says it has its menu runs on a PC, where nothing does.
    var memoryHigh: Bool { metrics["headless"]?.bool != false && (memory ?? 0) >= 3200 }
}

/// One character with everything of it in the bag: "Itsi Naka" and under it
/// 1x Lava level 543, 2x Lava level 1, 23x without a mutation.
struct CharacterGroup: Identifiable, Hashable {
    let name: String
    let rarity: String
    /// one per bag key, highest level first, then what earns most
    let variants: [Item]
    let count: Int
    let topLevel: Int
    let cps: Double
    let locked: Bool

    var id: String { name }

    init(name: String, rarity: String, variants: [Item]) {
        self.name = name
        self.rarity = rarity
        self.variants = variants.sorted { a, b in
            if a.level != b.level { return a.level > b.level }
            if a.cps != b.cps { return a.cps > b.cps }
            return a.key < b.key
        }
        count = variants.reduce(0) { $0 + $1.count }
        topLevel = variants.map { max(1, $0.level) }.max() ?? 1
        cps = variants.map { $0.cps }.max() ?? 0
        locked = variants.contains { $0.locked }
    }

    var summary: String {
        if variants.count == 1 {
            let what = variants[0].mutation.isEmpty ? "ohne Mutation" : variants[0].mutation
            return topLevel > 1 ? "\(what) · Lv \(topLevel)" : what
        }
        return topLevel > 1 ? "\(variants.count) Sorten · Lv \(topLevel)" : "\(variants.count) Sorten"
    }

    /// The group as far as it fits a search: by name or rarity all of it, by
    /// mutation only the copies that have it; nil when nothing fits.
    func matching(_ search: String) -> CharacterGroup? {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty || name.lowercased().contains(q) || rarity.lowercased().contains(q) { return self }
        let fit = variants.filter { $0.mutation.lowercased().contains(q) }
        return fit.isEmpty ? nil : CharacterGroup(name: name, rarity: rarity, variants: fit)
    }
}

/// An account that has a character in its bag - where a move can go.
struct ItemHolder: Identifiable, Hashable {
    /// the instance's id
    let id: String
    let account: String
    let online: Bool
    let item: Item
}

extension Inventory {
    /// The bag by character. The same key on two accounts adds up; different
    /// levels stay apart.
    func groups(game: String, account: String) -> [CharacterGroup] {
        var byKey: [String: Item] = [:]
        for row in rows where row.game == game && (account.isEmpty || row.account == account) {
            for item in row.items ?? [] {
                if var have = byKey[item.key] {
                    have.count += item.count
                    have.accounts.formUnion(item.accounts)
                    have.locked = have.locked || item.locked
                    byKey[item.key] = have
                } else {
                    byKey[item.key] = item
                }
            }
        }
        return Dictionary(grouping: byKey.values, by: { $0.name }).map { entry in
            CharacterGroup(name: entry.key, rarity: entry.value.first?.rarity ?? "Unknown", variants: entry.value)
        }
    }

    func sorted(_ groups: [CharacterGroup], by sort: String) -> [CharacterGroup] {
        groups.sorted { a, b in
            switch sort {
            case "cps": if a.cps != b.cps { return a.cps > b.cps }
            case "count": if a.count != b.count { return a.count > b.count }
            case "level": if a.topLevel != b.topLevel { return a.topLevel > b.topLevel }
            case "name": break
            default:
                let x = rank(a.rarity), y = rank(b.rarity)
                if x != y { return x > y }
                if a.cps != b.cps { return a.cps > b.cps }
            }
            return a.name.lowercased() < b.name.lowercased()
        }
    }

    /// Who has exactly this bag key ("" = look on every account).
    func holders(of key: String, game: String, account: String) -> [ItemHolder] {
        var out: [ItemHolder] = []
        for row in rows where row.game == game && (account.isEmpty || row.account == account) {
            guard let item = (row.items ?? []).first(where: { $0.key == key }) else { continue }
            out.append(ItemHolder(id: row.id, account: row.account, online: row.online, item: item))
        }
        return out.sorted { $0.account.lowercased() < $1.account.lowercased() }
    }
}
