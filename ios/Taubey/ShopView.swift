import SwiftUI

/// The game's shops for one account, bought from by hand: one unit a tap,
/// after a question that names the price. Nothing here buys on its own.
@MainActor
struct ShopView: View {
    @EnvironmentObject var store: HubStore
    let start: Agent
    @State private var picked = ""
    @State private var report: PlotReport?
    @State private var loaded = false
    @State private var asking: Purchase?
    @State private var buying = false

    struct Purchase: Identifiable {
        let shop: PlotShop
        let offer: PlotShop.Offer
        let currency: String
        let cost: Double
        var id: String { shop.id + offer.id + currency }
        var price: String { Format.number(cost) + " " + currency }
    }

    private var agent: Agent {
        let all = store.overview?.agents ?? []
        if !picked.isEmpty, let other = all.first(where: { $0.account == picked && $0.game == start.game }) { return other }
        return all.first { $0.id == start.id } ?? start
    }

    private var accounts: [String] {
        store.agentsByName.filter { $0.game == start.game }.map { $0.account }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if accounts.count > 1 {
                    AccountChips(selection: Binding(get: { agent.account }, set: { switchTo($0) }), accounts: accounts,
                                 allowAll: false) { store.isOnline($0) }
                }
                if let r = report {
                    HStack(spacing: 10) {
                        Tile(caption: "Gems", value: Format.number(r.gems))
                        Tile(caption: "Cash", value: Format.number(r.cash))
                    }
                    if r.shops.isEmpty {
                        EmptyHint(icon: "cart", title: "Noch keine Shops gemeldet",
                                  text: "Dafür muss das Script einmal neu gestartet sein.")
                    }
                    ForEach(r.shops) { shop in card(shop, r) }
                } else if loaded {
                    EmptyHint(icon: "cart", title: "Noch kein Bericht",
                              text: agent.online ? "Das Script schickt ihn spätestens in 30 Sekunden." : "Die Instanz ist offline.")
                } else {
                    Skeleton(height: 84)
                    Skeleton(height: 320)
                }
            }
            .padding(16)
        }
        .screenBackground()
        .barRoom()
        .navigationTitle("Shop")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await reload() }
        .task {
            while !Task.isCancelled {
                await reload()
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
        .confirmationDialog(asking.map { "\($0.offer.name) für \($0.price) kaufen?" } ?? "",
                            isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
                            titleVisibility: .visible, presenting: asking) { p in
            Button("Kaufen für \(p.price)") { buy(p) }
            Button("Abbrechen", role: .cancel) {}
        } message: { _ in
            Text("1 Stück für \(agent.account).")
        }
    }

    private func card(_ shop: PlotShop, _ r: PlotReport) -> some View {
        Card(title: shop.name, icon: icon(shop), trailing: refill(shop)) {
            if shop.offers.isEmpty {
                Text(shop.id == "secret" ? "Gerade ist kein Besucher da." : "Gerade gibt es hier nichts.")
                    .font(.system(size: 13)).foregroundColor(Theme.muted)
            }
            ForEach(shop.sorted) { offer in row(offer, shop, r) }
        }
    }

    private func icon(_ shop: PlotShop) -> String {
        ["secret": "person.fill.questionmark", "gem": "diamond.fill"][shop.id] ?? "bolt.fill"
    }

    /// "2 da"; the gem store sells each thing once.
    private func state(_ offer: PlotShop.Offer, _ shop: PlotShop) -> String {
        if offer.owned { return "hast du" }
        if offer.stock <= 0 { return "ausverkauft" }
        return shop.id == "gem" ? "" : "\(offer.stock) da"
    }

    private func refill(_ shop: PlotShop) -> String? {
        if shop.id == "gem" { return "\(shop.offers.filter { $0.owned }.count) von \(shop.offers.count)" }
        guard let at = shop.restockAt, !shop.offers.isEmpty else { return nil }
        let left = at.timeIntervalSinceNow
        guard left > 0, left < 86_400 else { return nil }
        return (shop.id == "secret" ? "geht in " : "neu in ") + Format.duration(left)
    }

    private func row(_ offer: PlotShop.Offer, _ shop: PlotShop, _ r: PlotReport) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(offer.name).font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.text)
                    if !offer.benefit.isEmpty {
                        Text(offer.benefit).font(.system(size: 12)).foregroundColor(Theme.muted)
                    }
                }
                Spacer(minLength: 8)
                Text(state(offer, shop))
                    .font(.system(size: 12.5, weight: .semibold)).foregroundColor(offer.stock > 0 || offer.owned ? Theme.good : Theme.faint)
            }
            if offer.stock > 0 {
                HStack(spacing: 8) {
                    if let gems = offer.gems { price(offer, shop, "Gems", gems, enough: r.gems >= gems) }
                    if let cash = offer.cash { price(offer, shop, "Cash", cash, enough: r.cash >= cash) }
                    Spacer(minLength: 0)
                }
            }
        }
        .opacity(offer.stock > 0 ? 1 : 0.55)
    }

    private func price(_ offer: PlotShop.Offer, _ shop: PlotShop, _ currency: String, _ cost: Double, enough: Bool) -> some View {
        Button {
            Haptics.tap()
            asking = Purchase(shop: shop, offer: offer, currency: currency, cost: cost)
        } label: {
            PillLabel(title: "\(Format.number(cost)) \(currency)", icon: currency == "Gems" ? "diamond.fill" : "banknote.fill",
                      tint: enough ? (currency == "Gems" ? Theme.accent2 : Theme.good) : Theme.faint, game: currency)
        }
        .buttonStyle(PressStyle(scale: 0.95))
        .disabled(!enough || buying || !agent.online)
    }

    private func buy(_ p: Purchase) {
        guard !buying else { return }
        buying = true
        let id = agent.id
        Task {
            _ = await store.run("shop.buy", args: ["shop": .string(p.shop.id), "id": .string(p.offer.id),
                                                   "currency": .string(p.currency), "cost": .number(p.cost)], agent: id)
            buying = false
            await reload()
        }
    }

    private func reload() async {
        let id = agent.id
        let fresh = try? await store.api.plot(agent: id)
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
}
