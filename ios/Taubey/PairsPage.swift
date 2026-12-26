import SwiftUI

/// The pairs of one account: what stands together, what could, and who is
/// missing. The script does the moving and only where it earns more.
struct PairsPage: View {
    let report: PlotReport
    let game: String
    let send: (String, [String: JSONValue]) async -> Void

    @State private var working = false
    @State private var showAll = false
    @State private var showMissing = false

    var body: some View {
        let active = report.pairs(.active), ready = report.pairs(.ready), half = report.pairs(.half)
        VStack(spacing: 14) {
            Card(title: "Pairs", icon: "person.2.fill", trailing: "\(active.count) aktiv") {
                Text("Stehen zwei Partner direkt nebeneinander, verdienen beide dreimal so viel.")
                    .font(.system(size: 13)).foregroundColor(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if !ready.isEmpty {
                    Button { order("pair.all", [:]) } label: {
                        Label(working ? "Wird aufgestellt …" : "Beste Pairs aufstellen", systemImage: "wand.and.stars")
                            .font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                            .frame(maxWidth: .infinity).padding(.vertical, 12)
                            .background(Theme.accentFill).clipShape(Capsule())
                    }
                    .buttonStyle(PressStyle(scale: 0.97))
                    .disabled(working)
                    .opacity(working ? 0.6 : 1)
                    Text("Nimmt bis zu fünf und tauscht nur, wenn danach mehr verdient wird.")
                        .font(.system(size: 12)).foregroundColor(Theme.faint)
                }
                if report.pairs.isEmpty {
                    Text("Das Script hat noch keine Pairs gemeldet.").font(.system(size: 13)).foregroundColor(Theme.faint)
                }
            }
            if !active.isEmpty {
                Card(title: "Stehen zusammen", icon: "checkmark.circle") {
                    ForEach(active) { row($0) { Text("×3").font(.system(size: 15, weight: .heavy, design: .rounded)).foregroundColor(Theme.good) } }
                }
            }
            if !ready.isEmpty {
                Card(title: "Kannst du aufstellen", icon: "arrow.left.arrow.right", trailing: "\(ready.count)") {
                    ForEach(showAll ? ready : Array(ready.prefix(6))) { pair in
                        row(pair) {
                            Button { order("pair.make", ["a": .string(pair.a), "b": .string(pair.b)]) } label: {
                                PillLabel(title: "Aufstellen", icon: "plus", tint: Theme.accent2)
                            }
                            .buttonStyle(PressStyle(scale: 0.95))
                            .disabled(working)
                        }
                    }
                    if ready.count > 6 { more($showAll, "Alle \(ready.count) zeigen") }
                }
            }
            if !half.isEmpty {
                Card(title: "Einer fehlt noch", icon: "magnifyingglass", trailing: "\(half.count)") {
                    ForEach(showMissing ? half : Array(half.prefix(4))) { pair in
                        row(pair) {
                            Text("fehlt: \(pair.missing ?? "?")").font(.system(size: 12)).foregroundColor(Theme.muted)
                                .multilineTextAlignment(.trailing).lineLimit(2)
                        }
                    }
                    if half.count > 4 { more($showMissing, "Alle \(half.count) zeigen") }
                }
            }
        }
    }

    private func row<Trailing: View>(_ pair: PlotPair, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: -10) {
                Portrait(name: pair.a, game: game, rarity: pair.rarityA, size: 38, radius: 10)
                Portrait(name: pair.b, game: game, rarity: pair.rarityB, size: 38, radius: 10)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(pair.a).font(.system(size: 13.5, weight: .semibold)).foregroundColor(Theme.text).lineLimit(1)
                Text("+ \(pair.b)").font(.system(size: 13.5, weight: .semibold)).foregroundColor(Theme.text).lineLimit(1)
                if pair.gain > 0 {
                    Text("bis +\(Format.number(pair.gain))/s").font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.good)
                }
            }
            Spacer(minLength: 6)
            trailing()
        }
    }

    private func more(_ open: Binding<Bool>, _ text: String) -> some View {
        Button { withAnimation { open.wrappedValue.toggle() } } label: {
            Text(open.wrappedValue ? "Weniger zeigen" : text)
                .font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.accent2)
                .frame(maxWidth: .infinity).padding(.top, 2)
        }
        .buttonStyle(.plain)
    }

    private func order(_ cmd: String, _ args: [String: JSONValue]) {
        guard !working else { return }
        Haptics.tap()
        working = true
        Task {
            await send(cmd, args)
            working = false
        }
    }
}
