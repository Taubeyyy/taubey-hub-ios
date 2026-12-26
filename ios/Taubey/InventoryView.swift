import SwiftUI

/// Everything the accounts hold, three ways: the characters (one row each,
/// a tap opens its levels and mutations), what is new,
/// and the items (boxes, potions, materials) - all of them together or one
/// account at a time.
@MainActor
struct InventoryView: View {
    @EnvironmentObject var store: HubStore
    @State private var inventory: Inventory?
    @State private var game = ""
    /// the bag by character, as sorted and searched: worked out when something
    /// changes, not with every redraw (a bag has 3500 entries)
    @State private var groups: [CharacterGroup] = []
    @State private var opened: Set<String> = []
    @State private var search = ""
    @State private var sort = "rarity"
    @State private var page: Page = .characters
    @State private var editing: Item?
    /// the account picked for the whole app
    private var account: String { store.account }
    /// bumped after a picture changed, so every row asks again
    @State private var pictures = 0
    @State private var busy = false

    enum Page: Hashable { case characters, fresh, items }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        if let inv = inventory, accounts(inv).count > 1 {
                            AccountChips(selection: $store.account, accounts: accounts(inv)) { name in
                                inv.rows.contains { $0.account == name && $0.online }
                            }
                        }
                        SegPicker(selection: $page, options: [(.characters, "Charaktere"), (.fresh, "Neu"), (.items, "Items")])
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 6, trailing: 0))
                }
                if let error = store.error { ErrorBanner(text: error).listRowBackground(Color.clear) }
                if let inv = inventory {
                    switch page {
                    case .characters: characters(inv)
                    case .fresh: fresh(inv)
                    case .items: items(inv)
                    }
                } else {
                    Section { ForEach(0..<7, id: \.self) { _ in SkeletonRow().rowSurface() } }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .screenBackground()
            .barRoom()
            .searchable(text: $search, prompt: "Charakter, Mutation oder Item")
            .refreshable { await load() }
            .navigationTitle("Inventar")
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { sortMenu } }
            .task { await load() }
            // a command changed the bag: fetch it again
            .onChange(of: store.lastCommandAt) { _ in Task { await load() } }
            .onChange(of: store.account) { _ in regroup() }
            .onChange(of: game) { _ in regroup() }
            .onChange(of: sort) { _ in regroup() }
            .onChange(of: search) { _ in regroup() }
            .sheet(item: $editing) { item in
                CharacterSheet(item: item, game: game,
                               holders: inventory?.holders(of: item.key, game: game, account: account) ?? []) { pictures += 1 }
                    .presentationDragIndicator(.visible)
            }
        }
    }

    private func load() async {
        if let inv = await store.call({ try await store.api.inventory() }) {
            inventory = inv
            if game.isEmpty || !inv.games.contains(game) {
                // the game with the most instances first
                let counts = Dictionary(grouping: inv.rows, by: { $0.game }).mapValues { $0.count }
                game = inv.games.max { (counts[$0] ?? 0) < (counts[$1] ?? 0) } ?? ""
            }
            regroup()
        }
    }

    private func regroup() {
        guard let inv = inventory else { return }
        groups = inv.sorted(inv.groups(game: game, account: account).compactMap { $0.matching(search) }, by: sort)
    }

    private func accounts(_ inv: Inventory) -> [String] {
        Array(Set(inv.rows.filter { $0.game == game }.map { $0.account })).sorted { $0.lowercased() < $1.lowercased() }
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sortieren", selection: $sort) {
                Label("Seltenheit", systemImage: "sparkles").tag("rarity")
                Label("Einkommen", systemImage: "dollarsign.circle").tag("cps")
                Label("Level", systemImage: "arrow.up.circle").tag("level")
                Label("Anzahl", systemImage: "number").tag("count")
                Label("Name", systemImage: "textformat").tag("name")
            }
            if let inv = inventory, inv.games.count > 1 {
                Picker("Spiel", selection: $game) {
                    ForEach(inv.games, id: \.self) { Text($0).tag($0) }
                }
            }
        } label: {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(Theme.text)
        }
        .accessibilityLabel("Sortieren")
    }

    private func matches(_ text: String...) -> Bool {
        guard !search.isEmpty else { return true }
        let q = search.lowercased()
        return text.contains { $0.lowercased().contains(q) }
    }

    // MARK: characters

    @ViewBuilder
    private func characters(_ inv: Inventory) -> some View {
        if groups.isEmpty {
            EmptyHint(icon: "person.3", title: "Nichts gefunden", text: emptyText(inv)).listRowBackground(Color.clear)
        } else {
            Section {
                ForEach(groups) { group in
                    Button { tap(group) } label: {
                        GroupRow(group: group, game: game, bust: pictures, open: opened.contains(group.id))
                    }
                    .buttonStyle(PressStyle(scale: 0.985))
                    .rowSurface()
                    if group.variants.count > 1 && opened.contains(group.id) {
                        ForEach(group.variants, id: \.key) { item in
                            Button { editing = item } label: {
                                VariantRow(item: item, boost: store.mutationBoosts[item.mutation])
                            }
                            .buttonStyle(PressStyle(scale: 0.985))
                            .rowSurface()
                        }
                    }
                }
            } header: {
                Text("\(groups.count) Charaktere · \(Format.number(Double(groups.reduce(0) { $0 + $1.count }))) Stück")
                    .foregroundColor(Theme.muted)
            }
        }
    }

    /// A character with one kind opens it right away, any other unfolds.
    private func tap(_ group: CharacterGroup) {
        Haptics.tap()
        if group.variants.count == 1 {
            editing = group.variants[0]
            return
        }
        withAnimation(Motion.snap) {
            if opened.contains(group.id) { opened.remove(group.id) } else { opened.insert(group.id) }
        }
    }

    private func emptyText(_ inv: Inventory) -> String {
        let rows = inv.rows.filter { $0.game == game && (account.isEmpty || $0.account == account) }
        if !search.isEmpty { return "Nichts passt zu „\(search)“." }
        if rows.allSatisfy({ $0.items == nil }) {
            return "Diese Instanzen haben noch kein Inventar gemeldet. Einmal den Rucksack im Spiel öffnen hilft."
        }
        return "Der Rucksack ist leer."
    }

    // MARK: what is new

    @ViewBuilder
    private func fresh(_ inv: Inventory) -> some View {
        let list = inv.fresh(game: game, account: account).filter { matches($0.item.name, $0.item.mutation, $0.item.rarity) }
        if list.isEmpty {
            EmptyHint(icon: "sparkle", title: "Nichts Neues",
                      text: "Charaktere, die ein Account noch nie hatte, stehen hier zwei Tage lang.")
                .listRowBackground(Color.clear)
        } else {
            Section {
                ForEach(list) { entry in
                    Button { editing = entry.item } label: {
                        ItemRow(item: entry.item, game: game, bust: pictures, note: Format.ago(entry.at), boost: store.mutationBoosts[entry.item.mutation])
                    }
                    .buttonStyle(PressStyle(scale: 0.985))
                    .rowSurface()
                }
            } header: {
                Text("\(list.count) neu in den letzten 48 Stunden").foregroundColor(Theme.muted)
            }
        }
    }

    // MARK: items

    @ViewBuilder
    private func items(_ inv: Inventory) -> some View {
        let rows = inv.things(game: game, account: account)
        if rows.isEmpty {
            EmptyHint(icon: "shippingbox", title: "Noch keine Items",
                      text: "Das Script meldet Boxen, Tränke und Material mit seinem nächsten Bericht – spätestens in einer Minute.")
                .listRowBackground(Color.clear)
        }
        if let agent = store.agentsByName.first(where: { $0.game == game && (account.isEmpty || $0.account == account) }) {
            NavigationLink { ShopView(start: agent) } label: {
                Label("Shop – mit Gems oder Cash kaufen", systemImage: "cart.fill").foregroundColor(Theme.text)
            }
            .rowSurface()
        }
        ForEach(rows) { row in
            let things = row.things ?? PlotReport.Items()
            let title = rows.count > 1 ? row.account + " · " : ""
            if !things.boxes.isEmpty {
                Section {
                    ForEach(things.boxes.filter { matches($0.name) }) { box in
                        ThingRow(entry: box, icon: "shippingbox.fill", tint: Theme.warn) {
                            if box.count >= 5 {
                                chip("5 öffnen") { _ = await store.run("box.open", args: ["key": .string(box.id), "n": .number(5)], agent: row.id) }
                            }
                            chip("1 öffnen") { _ = await store.run("box.open", args: ["key": .string(box.id), "n": .number(1)], agent: row.id) }
                        }
                        .rowSurface()
                    }
                } header: { Text(title + "Boxen").foregroundColor(Theme.muted) }
            }
            if !things.potions.isEmpty {
                Section {
                    ForEach(things.potions.filter { matches($0.name) }) { potion in
                        ThingRow(entry: potion, icon: "drop.fill", tint: Theme.accent, note: potion.running ? "läuft gerade" : nil) {
                            chip("Benutzen") { _ = await store.run("potion.use", args: ["name": .string(potion.name)], agent: row.id) }
                        }
                        .rowSurface()
                    }
                } header: { Text(title + "Tränke").foregroundColor(Theme.muted) }
            }
            if !things.other.isEmpty {
                Section {
                    ForEach(things.other.filter { matches($0.name) }) { item in
                        ThingRow(entry: item, icon: "bag.fill", tint: Theme.muted) { EmptyView() }.rowSurface()
                    }
                } header: { Text(title + "Sonstiges").foregroundColor(Theme.muted) }
            }
            if !things.materials.isEmpty {
                Section {
                    ForEach(things.materials.filter { matches($0.name) }) { item in
                        ThingRow(entry: item, icon: "cube.fill", tint: Theme.good) { EmptyView() }.rowSurface()
                    }
                } header: { Text(title + "Material").foregroundColor(Theme.muted) }
            }
        }
    }

    private func chip(_ title: String, action: @escaping () async -> Void) -> some View {
        Button {
            guard !busy else { return }
            Haptics.tap()
            Task {
                busy = true
                await action()
                busy = false
                await load()
            }
        } label: {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(Theme.text)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 11).padding(.vertical, 6)
                .background(Theme.accentSoft)
                .overlay(Capsule().stroke(Theme.accent.opacity(0.45), lineWidth: 1))
                .clipShape(Capsule())
                .opacity(busy ? 0.5 : 1)
        }
        .buttonStyle(.borderless)
    }
}

/// One character in the bag, all its copies together.
struct GroupRow: View {
    let group: CharacterGroup
    let game: String
    var bust: Int = 0
    let open: Bool

    var body: some View {
        HStack(spacing: 12) {
            Portrait(name: group.name, game: game, rarity: group.rarity, size: 44, radius: 11, bust: bust)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(group.name).font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.text).lineLimit(1)
                    if group.locked { Image(systemName: "lock.fill").font(.system(size: 10)).foregroundColor(Theme.muted) }
                }
                HStack(spacing: 7) {
                    RarityText(name: group.rarity, size: 12)
                    Text(group.summary).font(.system(size: 12)).foregroundColor(Theme.muted).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 4) {
                Text("×" + Format.number(Double(group.count)))
                    .font(.system(size: 15, weight: .bold, design: .rounded)).foregroundColor(Theme.text)
                Text(Format.number(group.cps) + "/s").font(.system(size: 12)).foregroundColor(Theme.muted)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .bold)).foregroundColor(Theme.faint)
                .rotationEffect(.degrees(open ? 90 : 0))
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// One kind of a character under its row: "2× Lava ×7 · Level 1".
struct VariantRow: View {
    let item: Item
    var boost: Double? = nil

    var body: some View {
        HStack(spacing: 10) {
            Text(Format.number(Double(item.count)) + "×")
                .font(.system(size: 14, weight: .bold, design: .rounded)).foregroundColor(Theme.text)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: 52, alignment: .trailing)
            if item.mutation.isEmpty {
                Text("ohne Mutation").font(.system(size: 12.5)).foregroundColor(Theme.muted)
            } else {
                MutationChip(name: item.mutation, boost: boost)
            }
            Text("Level \(max(1, item.level))")
                .font(.system(size: 12.5, weight: item.level > 1 ? .bold : .regular))
                .foregroundColor(item.level > 1 ? Theme.accent2 : Theme.muted)
                .lineLimit(1)
            if item.locked { Image(systemName: "lock.fill").font(.system(size: 10)).foregroundColor(Theme.muted) }
            Spacer(minLength: 6)
            Text(Format.number(item.cps) + "/s").font(.system(size: 12.5, design: .rounded)).foregroundColor(Theme.muted).lineLimit(1)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// One kind of character: picture, name, rarity and mutation, how many, and
/// what it earns - or, when given, a note in its place (when it showed up).
struct ItemRow: View {
    let item: Item
    let game: String
    var bust: Int = 0
    var note: String? = nil
    /// the mutation's multiplier, when the game's table is known
    var boost: Double? = nil

    var body: some View {
        HStack(spacing: 12) {
            // the same picture as everywhere else: the rarity's frame, its
            // initials while it loads or when there is none yet
            Portrait(name: item.name, game: game, rarity: item.rarity, size: 44, radius: 11, bust: bust)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(item.name).font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.text).lineLimit(1)
                    if item.locked { Image(systemName: "lock.fill").font(.system(size: 10)).foregroundColor(Theme.muted) }
                }
                HStack(spacing: 6) {
                    RarityText(name: item.rarity, size: 12)
                    if !item.mutation.isEmpty { MutationChip(name: item.mutation, boost: boost) }
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 4) {
                Text("×\(item.count)").font(.system(size: 15, weight: .bold, design: .rounded)).foregroundColor(Theme.text)
                if let note = note {
                    Text(note).font(.system(size: 12, weight: .medium)).foregroundColor(Theme.accent2)
                } else {
                    Text(Format.number(item.cps) + "/s").font(.system(size: 12)).foregroundColor(Theme.muted)
                }
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}

/// One item that is not a character, with what can be done with it.
struct ThingRow<Actions: View>: View {
    let entry: ItemEntry
    let icon: String
    let tint: Color
    var note: String? = nil
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: 12) {
            // the game's own picture once the script has sent it, the icon until then
            AsyncImage(url: HubAPI.itemURL(name: entry.name)) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFit().padding(3)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(tint)
                }
            }
                .frame(width: 40, height: 40)
                .background(tint.opacity(0.13))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name).font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.text)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Text("×" + Format.number(entry.count)).font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        .foregroundColor(Theme.muted)
                    if let note = note {
                        Text(note).font(.system(size: 11.5, weight: .semibold)).foregroundColor(Theme.good)
                    }
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) { actions }
        }
        .padding(.vertical, 2)
    }
}
