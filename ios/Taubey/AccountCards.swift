import SwiftUI

/// What the script does with the character right now, who waits for it, and
/// the button that stops it.
struct ActivityStrip: View {
    @EnvironmentObject var store: HubStore
    let agent: Agent
    @State private var stopping = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: agent.paused ? "pause.fill" : "figure.walk")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(agent.online ? Theme.accent2 : Theme.faint)
                .frame(width: 30, height: 30)
                .background(Theme.accentSoft)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(agent.doing)
                    .font(.system(size: 14, weight: .semibold)).foregroundColor(agent.online ? Theme.text : Theme.muted).lineLimit(1)
                if let line = below {
                    Text(line).font(.system(size: 12)).foregroundColor(Theme.muted).lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            if agent.online && agent.activity?.stoppable == true {
                Button {
                    guard !stopping else { return }
                    Haptics.tap()
                    Task {
                        stopping = true
                        _ = await store.run("activity.stop", args: [:], agent: agent.id, patience: 5)
                        stopping = false
                        await store.refresh()
                    }
                } label: {
                    PillLabel(title: "Stopp", icon: "stop.fill", tint: Theme.bad)
                }
                .buttonStyle(.borderless)
                .opacity(stopping ? 0.5 : 1)
                .accessibilityIdentifier("activityStop-\(agent.account)")
            }
        }
    }

    private var below: String? {
        guard agent.online else { return "zuletzt vor \(Format.duration(Double(agent.age ?? 0)))" }
        guard let waiting = agent.activity?.waiting, !waiting.isEmpty else { return nil }
        return "Danach: " + waiting.joined(separator: ", ")
    }
}

/// A small tinted capsule - the look of the buttons on the account cards.
struct PillLabel: View {
    let title: String
    let icon: String
    let tint: Color
    /// "Cash" or "Gems": the game's own picture instead of the symbol
    var game: String? = nil

    var body: some View {
        HStack(spacing: 6) {
            if let game = game {
                GameIcon(name: game, size: 15, symbol: icon)
            } else {
                Image(systemName: icon).font(.system(size: 11, weight: .bold))
            }
            Text(title).lineLimit(1)
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundColor(tint)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(tint.opacity(0.12))
        .clipShape(Capsule())
        .contentShape(Capsule())
    }
}

/// One account on the overview: is it on, what is it doing, how far to the
/// sacrifice, how full the memory - and its two buttons.
struct AccountCard: View {
    @EnvironmentObject var store: HubStore
    let agent: Agent
    /// opens the account on its own; nil when it already is
    var open: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Button { open?() } label: { head }
                .buttonStyle(PressStyle(scale: 0.98))
                .disabled(open == nil)
                .accessibilityIdentifier("accountCard-\(agent.account)")
            ActivityStrip(agent: agent)
            if let s = agent.sacrifice { sacrifice(s) }
            HStack(spacing: 8) {
                Button { Task { await store.setPaused(!agent.paused, agent: agent) } } label: {
                    PillLabel(title: agent.paused ? "Weiter" : "Pause", icon: agent.paused ? "play.fill" : "pause.fill",
                              tint: agent.paused ? Theme.good : Theme.warn)
                }
                .buttonStyle(.borderless)
                NavigationLink { PlotView(start: agent) } label: {
                    PillLabel(title: "Stände & Jobs", icon: "square.grid.3x3.fill", tint: Theme.accent2)
                }
                .buttonStyle(.borderless)
                Spacer(minLength: 0)
                if let mb = agent.memory {
                    HStack(spacing: 4) {
                        Image(systemName: "memorychip").font(.system(size: 11))
                        Text(String(format: "%.1f GB", mb / 1000))
                            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    }
                    .foregroundColor(agent.memoryHigh ? Theme.warn : Theme.muted)
                    .fixedSize()
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    private var head: some View {
        HStack(spacing: 12) {
            Avatar(name: agent.account, size: 40, online: agent.online)
            Text(agent.account).font(.system(size: 17, weight: .bold)).foregroundColor(Theme.text)
                .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 6)
            GameIcon(name: "Cash", size: 16)
            Text(Format.number(agent.metric("cashPerSec")) + "/s")
                .font(.system(size: 14.5, weight: .bold, design: .rounded)).foregroundColor(agent.online ? Theme.good : Theme.faint)
                .lineLimit(1)
            if open != nil {
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.faint)
            }
        }
        .contentShape(Rectangle())
    }

    private func sacrifice(_ s: SacrificeProgress) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Rebirth \(s.rebirths) / \(SacrificeProgress.goal)")
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded)).foregroundColor(Theme.text)
                Spacer()
                Text(s.text).font(.system(size: 12, weight: s.ready ? .bold : .regular))
                    .foregroundColor(s.ready ? Theme.good : Theme.muted)
            }
            FillBar(fraction: CGFloat(s.fraction),
                    fill: LinearGradient(colors: s.ready ? [Theme.good, Theme.good] : [Theme.accent, Theme.accent2],
                                         startPoint: .leading, endPoint: .trailing),
                    glow: s.ready ? Theme.good : Theme.accent)
        }
    }
}

/// What makes sense for every account at once. Swapping and selling are not
/// here on purpose.
struct AllAccountsBar: View {
    @EnvironmentObject var store: HubStore
    let agents: [Agent]
    @State private var confirmRejoin = false

    var body: some View {
        let online = agents.filter { $0.online }
        let allPaused = !online.isEmpty && online.allSatisfy { $0.paused }
        HStack(spacing: 8) {
            Text("Für alle").font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.muted)
            Spacer(minLength: 4)
            Button { Task { await store.setPaused(!allPaused, agents: online) } } label: {
                PillLabel(title: allPaused ? "Weiter" : "Pause", icon: allPaused ? "play.fill" : "pause.fill",
                          tint: allPaused ? Theme.good : Theme.warn)
            }
            .accessibilityIdentifier("allPause")
            Button { confirmRejoin = true } label: { PillLabel(title: "Rejoin", icon: "arrow.clockwise", tint: Theme.accent2) }
                .accessibilityIdentifier("allRejoin")
        }
        .buttonStyle(.borderless)
        .disabled(online.isEmpty)
        .padding(.horizontal, 4)
        .confirmationDialog("Alle \(online.count) Accounts neu verbinden?", isPresented: $confirmRejoin, titleVisibility: .visible) {
            Button("Rejoin") { Task { await store.command("rejoin", agents: online.map { $0.id }) } }
        }
    }
}
