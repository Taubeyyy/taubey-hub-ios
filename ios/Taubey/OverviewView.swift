import SwiftUI
import Charts

@MainActor
struct OverviewView: View {
    @EnvironmentObject var store: HubStore
    @State private var metric = "cash"
    @State private var hours = 6
    @State private var points: [HistoryPoint] = []
    @State private var allRarities = false
    /// the point under the finger while it rests on the chart
    @State private var picked: HistoryPoint?
    /// all events, from the bell (their tab went to Trade)
    @State private var showEvents = false

    private let ranges: [(String, String)] = [("session", "Session"), ("today", "Heute"), ("7d", "7 Tage"), ("all", "Alles")]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if store.accounts.count > 1 {
                        AccountChips(selection: $store.account, accounts: store.accounts) { store.isOnline($0) }
                    }
                    if let error = store.error { ErrorBanner(text: error) }
                    if let update = store.update { UpdateBanner(release: update) }
                    accountCards.appear(0)
                    if let o = store.shown {
                        chart.appear(1)
                        numbers(o).appear(2)
                        if let next = o.nextRebirth { rebirth(next).appear(2) }
                        chancesCard(o).appear(3)
                        rarities(o).appear(3)
                        events(o).appear(4)
                    } else {
                        Skeleton(height: 210, radius: 18)
                        Skeleton(height: 120)
                        Skeleton(height: 280)
                    }
                }
                .padding(16)
            }
            .refreshable {
                await store.refresh()
                await loadHistory()
            }
            .screenBackground()
            .barRoom()
            .navigationTitle(store.who.isEmpty ? "Übersicht" : "Hi, \(store.who)")
            .toolbar {
                // no bell up here: next to the live chip, which changes every
                // few seconds, the bar redrew it each time and it kept playing
                // its fade (Edwin, 2026-11-23) - "Alle Events" sits in the card
                ToolbarItem(placement: .navigationBarTrailing) {
                    LiveChip(online: (store.overview?.online ?? 0) > 0, at: store.lastUpdate)
                }
            }
            .sheet(isPresented: $showEvents) {
                EventsView().presentationDragIndicator(.visible)
            }
            .onChange(of: store.openEvents) { wanted in
                if wanted { showEvents = true; store.openEvents = false }
            }
            .onChange(of: store.account) { _ in Task { await store.refresh() } }
            .task(id: "\(metric)-\(hours)-\(store.account)") { await loadHistory() }
        }
    }

    /// Every account with what it is doing, or only the picked one.
    @ViewBuilder
    private var accountCards: some View {
        let agents = store.agentsByName.filter { store.account.isEmpty || $0.account == store.account }
        if !agents.isEmpty {
            VStack(spacing: 12) {
                ForEach(agents) { agent in
                    AccountCard(agent: agent, open: agents.count > 1 ? {
                        Haptics.tap()
                        withAnimation(Motion.snap) { store.account = agent.account }
                    } : nil)
                }
                if agents.count > 1 { AllAccountsBar(agents: agents) }
            }
        }
    }

    @MainActor
    private func loadHistory() async {
        let m = metric, h = hours, a = store.account
        if let p = await store.call({ try await store.api.history(metric: m, hours: h, account: a) }) { points = p }
    }

    // MARK: the numbers - every total on one card

    private func numbers(_ o: Overview) -> some View {
        let n = Format.number
        return Card(title: store.account.isEmpty ? "Alle zusammen" : store.account, icon: "sum",
                    trailing: "\(o.online) von \(o.total) online") {
            FigureRow(items: [("Cash / Sek", n(o.cashPerSec)), ("Gems / Min", n(o.gemsPerMin)), ("Fänge / Min", n(o.catchesPerMin))])
            Rectangle().fill(Theme.line).frame(height: 1)
            FigureRow(items: [("Cash", n(o.cash)), ("Gems", n(o.gems)), ("Futter", n(o.food))])
            Rectangle().fill(Theme.line).frame(height: 1)
            FigureRow(items: [("Fänge", n(o.catches)), ("Würfe", n(o.casts)), ("Rebirths", n(o.rebirths))])
            VStack(spacing: 7) {
                if o.cashEarned > 0 { line("Cash insgesamt verdient", n(o.cashEarned)) }
                if o.gemsEarned > 0 { line("Gems insgesamt verdient", n(o.gemsEarned)) }
                if o.castsPerMin > 0 {
                    line("Würfe pro Minute", n(o.castsPerMin))
                    line("Fang-Rate", "\(Int(min(100, (o.catchesPerMin / o.castsPerMin * 100).rounded()))) % der Würfe")
                }
            }
        }
    }

    private func line(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundColor(Theme.muted)
            Spacer(minLength: 8)
            Text(value).fontWeight(.semibold).foregroundColor(Theme.text)
        }
        .font(.system(size: 13))
    }

    // MARK: sections

    /// The live odds per rarity and how long each takes on average.
    private func chancesCard(_ o: Overview) -> some View {
        Card(title: "Fang-Chancen", icon: "dice", trailing: o.chances.map { $0.account }) {
            if let c = o.chances {
                let rows = c.ordered(ladder: o.ladder)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(rows, id: \.name) { row in
                        VStack(alignment: .leading, spacing: 3) {
                            RarityText(name: row.name, size: 13)
                            Text("1 zu " + Format.number(row.odds))
                                .font(.system(size: 16, weight: .heavy, design: .rounded)).foregroundColor(Theme.text)
                                .lineLimit(1).minimumScaleFactor(0.7)
                            Text(c.minutes(row.odds).map(Self.eta) ?? "–")
                                .font(.system(size: 11.5)).foregroundColor(Theme.faint).lineLimit(1)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(0.03))
                        .overlay(RoundedRectangle(cornerRadius: 11).stroke(Theme.line, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 11))
                    }
                }
                if let total = c.mutationTotal {
                    Text("Mutation bei \(Format.number(total)) % der Fänge · mit Glück, Rute und Tränken")
                        .font(.system(size: 12)).foregroundColor(Theme.faint)
                }
            } else {
                Text("Noch keine Chancen – das Script liest sie aus dem „Current Chances“-Fenster des Spiels, sobald es einmal offen war.")
                    .font(.system(size: 13.5)).foregroundColor(Theme.muted)
            }
        }
    }

    /// "≈ 18 h bei diesem Tempo"
    private static func eta(_ minutes: Double) -> String {
        if minutes < 1 { return "fast jeder Fang" }
        if minutes < 60 { return "≈ \(Int(minutes.rounded())) min" }
        if minutes < 48 * 60 { return "≈ " + String(format: "%.1f", minutes / 60) + " h" }
        return "≈ \(Int((minutes / 1440).rounded())) Tage"
    }

    private func rebirth(_ next: NextRebirth) -> some View {
        Card(title: "Nächster Rebirth", icon: "arrow.triangle.2.circlepath", trailing: store.account.isEmpty ? next.account : nil) {
            HStack(alignment: .firstTextBaseline) {
                Text(next.short <= 0 ? "bereit" : "in \(Format.duration(next.eta))")
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundColor(next.short <= 0 ? Theme.good : Theme.text)
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    Text("kostet \(Format.number(next.cost))").font(.system(size: 14, weight: .semibold)).foregroundColor(Theme.text)
                    if next.short > 0 {
                        Text("fehlen \(Format.number(next.short))").font(.system(size: 12.5)).foregroundColor(Theme.muted)
                    }
                }
            }
            if next.cost > 0 {
                FillBar(fraction: CGFloat(1 - next.short / next.cost),
                        fill: LinearGradient(colors: [Theme.accent, Theme.accent2], startPoint: .leading, endPoint: .trailing),
                        glow: Theme.accent)
            }
        }
    }

    /// Hours for a day or less, weekdays for the week.
    private var timeFormat: Date.FormatStyle {
        let german = Locale(identifier: "de_DE")
        return hours > 24 ? Date.FormatStyle(locale: german).weekday(.abbreviated) : Date.FormatStyle(locale: german).hour().minute()
    }

    /// The mean of the range: what an hour really brought, stops included.
    private var average: Double {
        points.isEmpty ? 0 : points.reduce(0) { $0 + $1.value } / Double(points.count)
    }

    /// The big number over the chart: the point under the finger, else the mean.
    private var headline: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(Format.number(picked?.value ?? average))
                .font(.system(size: 30, weight: .heavy, design: .rounded)).foregroundColor(Theme.text)
                .contentTransition(.numericText())
            Text(picked.map { "pro Stunde · \($0.date.formatted(timeFormat))" } ?? "im Schnitt pro Stunde")
                .font(.system(size: 13)).foregroundColor(Theme.muted)
            Spacer(minLength: 0)
        }
        .lineLimit(1)
    }

    private var chart: some View {
        Card(title: "Farm-Leistung", icon: "chart.xyaxis.line", trailing: store.account.isEmpty ? "alle Accounts" : store.account) {
            SegPicker(selection: $metric, options: [("cash", "Cash"), ("gems", "Gems"), ("catches", "Fänge")])

            if points.isEmpty || points.allSatisfy({ $0.value == 0 }) {
                Text("Noch keine Daten in diesem Zeitraum.")
                    .font(.system(size: 14)).foregroundColor(Theme.muted)
                    .frame(maxWidth: .infinity, minHeight: 150)
            } else {
                headline
                Chart(points) { p in
                    AreaMark(x: .value("Zeit", p.date), y: .value("pro Stunde", p.value))
                        .foregroundStyle(LinearGradient(colors: [Theme.accent.opacity(0.45), Theme.accent.opacity(0.02)],
                                                        startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Zeit", p.date), y: .value("pro Stunde", p.value))
                        .foregroundStyle(Theme.accent)
                        .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round))
                        .interpolationMethod(.monotone)
                    if p.id == points.first?.id {
                        RuleMark(y: .value("Schnitt", average))
                            .foregroundStyle(Theme.accent2.opacity(0.55))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                    if let picked = picked, picked.id == p.id {
                        RuleMark(x: .value("Zeit", picked.date))
                            .foregroundStyle(Theme.line2)
                            .lineStyle(StrokeStyle(lineWidth: 1))
                        PointMark(x: .value("Zeit", picked.date), y: .value("pro Stunde", picked.value))
                            .foregroundStyle(Theme.text)
                            .symbolSize(70)
                    }
                }
                // a finger resting on the chart reads off the point under it
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        Rectangle().fill(Color.clear).contentShape(Rectangle())
                            // a short hold first, so a swipe over the chart still scrolls the page
                            .gesture(
                                LongPressGesture(minimumDuration: 0.18)
                                    .sequenced(before: DragGesture(minimumDistance: 0))
                                    .onChanged { value in
                                        guard case .second(true, let drag?) = value else { return }
                                        let x = drag.location.x - geo[proxy.plotAreaFrame].origin.x
                                        guard let date: Date = proxy.value(atX: x) else { return }
                                        let near = points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
                                        if near?.id != picked?.id {
                                            Haptics.tap()
                                            picked = near
                                        }
                                    }
                                    .onEnded { _ in withAnimation(.easeOut(duration: 0.25)) { picked = nil } }
                            )
                    }
                }
                // the axis ends a little above the highest point, not at the next
                // round power of a thousand - otherwise the curve hugs the floor
                .chartYScale(domain: 0...max(1, (points.map { $0.value }.max() ?? 1) * 1.15))
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine().foregroundStyle(Theme.outline)
                        AxisValueLabel {
                            if let v = value.as(Double.self) { Text(Format.number(v)).foregroundColor(Theme.faint) }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(preset: .aligned, values: .automatic(desiredCount: 4)) { _ in
                        AxisValueLabel(format: timeFormat)
                            .foregroundStyle(Theme.faint)
                    }
                }
                .frame(height: 170)
            }

            SegPicker(selection: $hours, options: [(6, "6 Stunden"), (24, "24 Stunden"), (168, "7 Tage")])
        }
    }

    private func rarities(_ o: Overview) -> some View {
        Card(title: "Fänge nach Seltenheit", icon: "sparkles") {
            SegPicker(selection: $store.rarityRange, options: ranges)
                .onChange(of: store.rarityRange) { _ in Task { await store.refresh() } }

            let all = o.raritiesBestFirst
            if all.isEmpty {
                Text("Noch nichts gefangen.").font(.system(size: 14)).foregroundColor(Theme.muted)
            } else {
                // log scale: one God next to 800 Commons is still a bar you can see
                let top = log10((all.map { $0.count }.max() ?? 1) + 1)
                let list = allRarities ? all : Array(all.prefix(6))
                VStack(spacing: 10) {
                    ForEach(list) { row in
                        HStack(spacing: 10) {
                            RarityText(name: row.name, size: 13.5).frame(width: 104, alignment: .leading)
                            FillBar(fraction: CGFloat(log10(row.count + 1) / max(0.3, top)),
                                    fill: Theme.gradient(rarity: row.name), glow: Theme.color(rarity: row.name))
                            Text(Format.number(row.count))
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .foregroundColor(Theme.text)
                                .frame(width: 52, alignment: .trailing)
                        }
                    }
                }
                if all.count > 6 {
                    Button {
                        Haptics.tap()
                        withAnimation(Motion.settle) { allRarities.toggle() }
                    } label: {
                        HStack(spacing: 5) {
                            Text(allRarities ? "Weniger" : "Alle \(all.count) Seltenheiten")
                            Image(systemName: allRarities ? "chevron.up" : "chevron.down").font(.system(size: 11, weight: .bold))
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Theme.accent2)
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }
    }

    private func events(_ o: Overview) -> some View {
        Card(title: "Zuletzt", icon: "clock") {
            if o.events.isEmpty {
                Text("Noch nichts passiert.").font(.system(size: 14)).foregroundColor(Theme.muted)
            } else {
                VStack(spacing: 12) {
                    ForEach(o.events.prefix(4)) { e in EventRow(event: e) }
                }
                Button {
                    Haptics.tap()
                    showEvents = true
                } label: {
                    HStack(spacing: 5) {
                        Text("Alle Events")
                        Image(systemName: "arrow.right").font(.system(size: 11, weight: .bold))
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Theme.accent2)
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(PressStyle())
                .accessibilityIdentifier("openEvents")
            }
        }
    }
}
