import SwiftUI

/// "Stände & Jobs": one instance's plot, steered from the phone. Every action
/// is a command the script runs with the same moves it makes on its own; the
/// answer comes back on its next beat and shows as a toast. (Items live in
/// the inventory.)
@MainActor
struct PlotView: View {
    @EnvironmentObject var store: HubStore
    /// the instance it was opened for; the chips at the top switch
    let start: Agent
    @State private var picked = ""

    /// The newest copy from the store, so the activity follows along.
    private var agent: Agent {
        let all = store.overview?.agents ?? []
        if !picked.isEmpty, let other = all.first(where: { $0.account == picked && $0.game == start.game }) { return other }
        return all.first { $0.id == start.id } ?? start
    }

    private var accounts: [String] {
        store.agentsByName.filter { $0.game == start.game }.map { $0.account }
    }

    enum Page: Hashable { case stands, jobs, pairs }

    @State private var page: Page = .stands
    @State private var report: PlotReport?
    @State private var loaded = false
    @State private var standSheet: PlotStand?
    @State private var jobSheet: PlotJob?

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if accounts.count > 1 {
                    AccountChips(selection: Binding(get: { agent.account }, set: { switchTo($0) }), accounts: accounts,
                                 allowAll: false) { store.isOnline($0) }
                }
                ActivityStrip(agent: agent).padding(14).cardSurface()
                if let r = report {
                    summary(r).appear(0)
                    SegPicker(selection: $page, options: [(.stands, "Stände · \(r.stands.count)"), (.jobs, "Jobs · \(r.jobs.count)"),
                                                          (.pairs, "Pairs · \(r.pairs(.active).count)")])
                    switch page {
                    case .stands: stands(r).appear(1)
                    case .jobs: jobs(r).appear(1)
                    case .pairs: PairsPage(report: r, game: agent.game) { cmd, args in await send(cmd, args, patience: 90) }.appear(1)
                    }
                } else if loaded {
                    EmptyHint(icon: "square.grid.3x3", title: "Noch kein Bericht",
                              text: agent.online ? "Das Script schickt ihn spätestens in 30 Sekunden." : "Die Instanz ist offline.")
                } else {
                    HStack(spacing: 10) { Skeleton(height: 84); Skeleton(height: 84); Skeleton(height: 84) }
                    Skeleton(height: 36, radius: 18)
                    Skeleton(height: 320)
                }
            }
            .padding(16)
        }
        .screenBackground()
        .barRoom()
        .navigationTitle("Stände & Jobs")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await reload() }
        // while this is open the script reports its plot every few seconds
        // (the server tells it someone is looking), so a short look here
        .task {
            while !Task.isCancelled {
                await reload()
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
        // a command finished: its effect is already on the server
        .onChange(of: store.lastCommandAt) { _ in Task { await reload() } }
        .sheet(item: $standSheet) { stand in
            StandSheet(stand: stand, game: agent.game, spare: report?.spare ?? [], food: report?.food ?? 0, smart: report?.smart ?? true) { cmd, args in
                await send(cmd, args)
            }
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $jobSheet) { job in
            JobSheet(job: job, game: agent.game, spare: report?.spare ?? []) { cmd, args in
                await send(cmd, args)
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    // MARK: pages

    private func summary(_ r: PlotReport) -> some View {
        HStack(spacing: 10) {
            Tile(caption: "Einkommen", value: Format.number(r.income) + "/s")
            Tile(caption: "Futter", value: Format.number(r.food))
            Tile(caption: "Belegt", value: "\(r.occupied)/\(r.usable.count)", sub: standsLeft(r))
        }
    }

    private func standsLeft(_ r: PlotReport) -> String {
        let free = r.free == 0 ? "keiner frei" : "\(r.free) frei"
        return r.lockedCount == 0 ? free : "\(free) · \(r.lockedCount) zu"
    }

    private func stands(_ r: PlotReport) -> some View {
        let list = r.stands.sorted { $0.number == $1.number ? $0.id < $1.id : $0.number < $1.number }
        return Card(title: "Stände", icon: "square.grid.3x3", trailing: r.age.map { "vor \(Format.duration(Double($0)))" }) {
            if !r.smart {
                note("Das Script platziert gerade mit dem Equip Best des Spiels – das hält sich nicht an „In Ruhe lassen“.")
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(list) { stand in
                    Button {
                        Haptics.tap()
                        standSheet = stand
                    } label: { StandTile(stand: stand, game: agent.game) }
                        .buttonStyle(PressStyle(scale: 0.95))
                        .disabled(stand.locked && !stand.has)
                }
            }
        }
    }

    private func jobs(_ r: PlotReport) -> some View {
        Card(title: "Jobs", icon: "briefcase") {
            if r.jobs.isEmpty { note("Keine Jobs auf dem Plot gefunden.") }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(r.jobs) { job in
                    Button {
                        Haptics.tap()
                        jobSheet = job
                    } label: { JobTile(job: job, game: agent.game) }.buttonStyle(PressStyle(scale: 0.96))
                }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 12.5)).foregroundColor(Theme.faint)
    }

    // MARK: talking to the script

    private func reload() async {
        let id = agent.id
        let fresh = try? await store.api.plot(agent: id)
        // switched while it was on its way: that answer is the other account's
        guard id == agent.id else { return }
        if let fresh = fresh { report = fresh }
        loaded = true
    }

    private func switchTo(_ account: String) {
        guard account != agent.account else { return }
        picked = account
        report = nil
        loaded = false
        Task { await reload() }
    }

    /// One command; the store shows what it came to, then the plot is read again.
    private func send(_ cmd: String, _ args: [String: JSONValue], patience: Int = 15) async {
        _ = await store.run(cmd, args: args, agent: agent.id, patience: patience)
        await reload()
    }
}

// MARK: sheets

/// One stand: level it, swap who stands there, take them off, leave it alone.
private struct StandSheet: View {
    let stand: PlotStand
    let game: String
    let spare: [SpareChar]
    let food: Double
    let smart: Bool
    let send: (String, [String: JSONValue]) async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var held: Bool
    @State private var confirmPickup = false

    init(stand: PlotStand, game: String, spare: [SpareChar], food: Double, smart: Bool, send: @escaping (String, [String: JSONValue]) async -> Void) {
        self.stand = stand
        self.game = game
        self.spare = spare
        self.food = food
        self.smart = smart
        self.send = send
        _held = State(initialValue: stand.held)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        if stand.has { Portrait(name: stand.name, game: game, rarity: stand.rarity, size: 64, radius: 16) }
                        VStack(alignment: .leading, spacing: 3) {
                            if stand.has { RarityText(name: stand.rarity, size: 13) }
                            Text(stand.has ? stand.name : "Leerer Stand").font(.system(size: 20, weight: .bold)).foregroundColor(Theme.text)
                            Text(stand.has ? "Level \(stand.level) · \(Format.number(stand.cps))/s" : stand.label)
                                .font(.system(size: 13)).foregroundColor(Theme.muted)
                        }
                        Spacer()
                    }
                }
                .rowSurface()

                if stand.has && !stand.locked {
                    Section {
                        levelButton("+1 Level", n: .number(1), cost: stand.costOne)
                        levelButton("+5 Level", n: .number(5), cost: stand.costOne.map { $0 * 5.3 }, approx: true)
                        levelButton("+10 Level", n: .number(10), cost: stand.costTen)
                        levelButton("So weit das Futter reicht", n: .string("max"), cost: stand.costMax)
                    } header: { Text("Leveln") } footer: {
                        Text("Futter: \(Format.number(food)). Das Script läuft dafür kurz zum Stand.").foregroundColor(Theme.faint)
                    }
                    .rowSurface()
                }

                if !stand.locked {
                    Section {
                        NavigationLink {
                            SparePicker(spare: spare, title: stand.has ? "Wer kommt auf \(stand.label)?" : "Wer kommt drauf?",
                                        game: game, close: { dismiss() }) { char in
                                Task { await send("stand.swap", ["stand": .string(stand.id), "key": .string(char.id)]) }
                                dismiss()
                            }
                        } label: {
                            Label(stand.has ? "Tauschen …" : "Besetzen …", systemImage: "arrow.left.arrow.right")
                        }
                        if stand.has {
                            Button(role: .destructive) { confirmPickup = true } label: {
                                Label("Runternehmen", systemImage: "arrow.down.to.line")
                            }
                        }
                    } header: { Text("Wer steht hier") }
                    .rowSurface()

                    Section {
                        Toggle(isOn: Binding(get: { held }, set: { value in
                            held = value
                            Task { await send("stand.hold", ["stand": .string(stand.id), "on": .bool(value)]) }
                        })) {
                            Label("In Ruhe lassen", systemImage: "hand.raised")
                        }
                        if stand.pinned && !stand.held {
                            Button {
                                Task { await send("stand.unpin", ["stand": .string(stand.id)]) }
                                dismiss()
                            } label: { Label("Automatik darf wieder ran", systemImage: "pin.slash") }
                        }
                    } footer: {
                        Text(smart
                             ? "Der Platzierer tauscht diesen Stand dann nie – auch nach einem Neustart. Geleveled wird trotzdem. Was du hier tauschst, lässt er sowieso 6 Stunden stehen."
                             : "Achtung: das Script nutzt gerade das Equip Best des Spiels, das hält sich nicht daran.")
                            .foregroundColor(Theme.faint)
                    }
                    .tint(Theme.accent)
                    .rowSurface()
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .screenBackground()
            .navigationTitle(stand.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
            .confirmationDialog("\(stand.name) in den Rucksack nehmen?", isPresented: $confirmPickup, titleVisibility: .visible) {
                Button("Runternehmen", role: .destructive) {
                    Task { await send("stand.pickup", ["stand": .string(stand.id)]) }
                    dismiss()
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func levelButton(_ title: String, n: JSONValue, cost: Double?, approx: Bool = false) -> some View {
        Button {
            Task { await send("stand.level", ["stand": .string(stand.id), "n": n]) }
            dismiss()
        } label: {
            HStack {
                Label(title, systemImage: "arrow.up.circle")
                Spacer()
                if let cost = cost {
                    Text((approx ? "≈ " : "") + Format.number(cost))
                        .foregroundColor(cost <= food ? Theme.muted : Theme.bad)
                }
            }
        }
        .disabled(cost == nil || (cost ?? 0) > food)
    }
}

/// One job: who works there, put someone else there, free it, leave it alone.
private struct JobSheet: View {
    let job: PlotJob
    let game: String
    let spare: [SpareChar]
    let send: (String, [String: JSONValue]) async -> Void
    @EnvironmentObject var store: HubStore
    @Environment(\.dismiss) private var dismiss
    @State private var held: Bool

    private var ladder: [String] { store.overview?.ladder ?? [] }
    private var boosts: [String: Double] { store.mutationBoosts }

    init(job: PlotJob, game: String, spare: [SpareChar], send: @escaping (String, [String: JSONValue]) async -> Void) {
        self.job = job
        self.game = game
        self.spare = spare
        self.send = send
        _held = State(initialValue: job.held)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        if job.busy && !job.whoName.isEmpty {
                            Portrait(name: job.whoName, game: game, rarity: job.whoRarity, size: 64, radius: 16)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Job · " + PlotJob.kindName(job.kind)).font(.system(size: 13)).foregroundColor(Theme.muted)
                            Text(job.name).font(.system(size: 20, weight: .bold)).foregroundColor(Theme.text)
                            if job.busy && !job.whoName.isEmpty {
                                HStack(spacing: 6) {
                                    Text(job.whoName).font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.text)
                                    RarityText(name: job.whoRarity, size: 12)
                                }
                            } else {
                                Text(job.busy ? "besetzt" : "frei").font(.system(size: 13)).foregroundColor(job.busy ? Theme.muted : Theme.warn)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }
                .rowSurface()

                Section {
                    NavigationLink {
                        SparePicker(spare: spare, title: "Wer arbeitet bei \(job.name)?", game: game, forJob: true,
                                    ladder: ladder, boosts: boosts, close: { dismiss() }) { char in
                            Task { await send("job.set", ["job": .string(job.id), "key": .string(char.id)]) }
                            dismiss()
                        }
                    } label: { Label(job.busy ? "Jemand anderes …" : "Besetzen …", systemImage: "arrow.left.arrow.right") }
                    if job.busy {
                        Button(role: .destructive) {
                            Task { await send("job.clear", ["job": .string(job.id)]) }
                            dismiss()
                        } label: { Label("Freimachen", systemImage: "person.crop.circle.badge.minus") }
                    }
                }
                .rowSurface()

                Section {
                    Toggle(isOn: Binding(get: { held }, set: { value in
                        held = value
                        Task { await send("job.hold", ["job": .string(job.id), "on": .bool(value)]) }
                    })) { Label("In Ruhe lassen", systemImage: "hand.raised") }
                    if job.pinned && !job.held {
                        Button {
                            Task { await send("job.unpin", ["job": .string(job.id)]) }
                            dismiss()
                        } label: { Label("Automatik darf wieder ran", systemImage: "pin.slash") }
                    }
                } footer: {
                    Text("Der Job-Verteiler fasst diesen Platz dann nie an – auch nach einem Neustart.").foregroundColor(Theme.faint)
                }
                .tint(Theme.accent)
                .rowSurface()
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .screenBackground()
            .navigationTitle(job.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }
}

/// The spare characters, sortable by what they earn now or what is in them.
private struct SparePicker: View {
    let spare: [SpareChar]
    let title: String
    var game: String = ""
    /// a job pays by rarity and mutation only, so for one the list is ranked by those
    var forJob = false
    var ladder: [String] = []
    var boosts: [String: Double] = [:]
    /// closes the whole sheet, not just this list
    let close: () -> Void
    let pick: (SpareChar) -> Void
    @State private var byPotential = false
    @State private var search = ""

    private func jobValue(_ c: SpareChar) -> Double {
        Double(ladder.firstIndex(of: c.rarity) ?? -1) * 1000 + (boosts[c.mutation] ?? 1)
    }

    private var shown: [SpareChar] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty { return sorted }
        return sorted.filter { c in [c.name, c.mutation, c.rarity].contains { $0.lowercased().contains(q) } }
    }

    private var sorted: [SpareChar] {
        if forJob { return spare.sorted { jobValue($0) == jobValue($1) ? $0.level < $1.level : jobValue($0) > jobValue($1) } }
        return spare.sorted { byPotential ? $0.potential > $1.potential : $0.cps > $1.cps }
    }

    var body: some View {
        List {
            Section {
                if !forJob {
                    SegPicker(selection: $byPotential, options: [(false, "Verdient jetzt"), (true, "Steckt am meisten drin")])
                        .listRowBackground(Color.clear)
                }
            } footer: {
                Text(forJob
                     ? "Ein Job zahlt nur nach Seltenheit und Mutation – Level und Einkommen zählen dort nicht. Beste zuerst, ungelevelte vorn."
                     : "„Steckt am meisten drin“: Einkommen pro Level – ein starker Level-1 mit guter Mutation schlägt dann einen hoch gelevelten schwachen.")
                    .foregroundColor(Theme.faint)
            }
            Section {
                if spare.isEmpty { Text("Keine freien Charaktere gemeldet.").foregroundColor(Theme.muted) }
                if !spare.isEmpty && shown.isEmpty { Text("Nichts passt zu „\(search)“.").foregroundColor(Theme.muted) }
                ForEach(shown) { char in
                    Button { pick(char) } label: {
                        HStack(spacing: 10) {
                            Portrait(name: char.name, game: game, rarity: char.rarity, size: 40, radius: 11)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(char.name).font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.text).lineLimit(1)
                                HStack(spacing: 6) {
                                    RarityText(name: char.rarity, size: 12)
                                    if !char.mutation.isEmpty { MutationChip(name: char.mutation, boost: boosts[char.mutation]) }
                                    Text("Lv \(char.level)" + (char.count > 1 ? " · ×\(char.count)" : ""))
                                        .font(.system(size: 12)).foregroundColor(Theme.muted)
                                }
                            }
                            Spacer()
                            if forJob {
                                Text("×" + Format.number(boosts[char.mutation] ?? 1))
                                    .font(.system(size: 13, weight: .heavy, design: .rounded)).foregroundColor(Theme.accent2)
                            } else {
                                Text(Format.number(char.cps) + "/s").font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundColor(Theme.text)
                            }
                        }
                    }
                }
            }
            .rowSurface()
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .screenBackground()
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Charakter oder Mutation")
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { close() } } }
    }
}
