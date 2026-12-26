import Foundation
import CoreGraphics

// Logic tests, run on the CI runner with plain swiftc before the Xcode build:
//   swiftc Shared/*.swift Tests/*.swift -o /tmp/logic && /tmp/logic
// Everything that can be checked without a screen belongs here - a decoding
// mistake otherwise only shows up as an empty screen on the phone.

var failures = 0
var passed = 0

func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok {
        passed += 1
    } else {
        failures += 1
        print("✗ FAIL line \(line): \(what)")
    }
}

func json(_ text: String) -> JSONValue {
    do { return try JSONValue.parse(Data(text.utf8)) } catch {
        print("✗ FAIL fixture does not parse: \(error)")
        failures += 1
        return .null
    }
}

// MARK: numbers
check(Format.number(0) == "0", "0")
check(Format.number(999) == "999", "999")
check(Format.number(1500) == "1.5K", "1.5K got \(Format.number(1500))")
check(Format.number(12_300_000) == "12.3M", "12.3M got \(Format.number(12_300_000))")
check(Format.number(123_000_000_000) == "123B", "123B")
check(Format.number(113170867251891070) == "113Qa", "113Qa got \(Format.number(113170867251891070))")
check(Format.number(50430649109082735000) == "50.4Qi", "50.4Qi (what the script itself shows) got \(Format.number(50430649109082735000))")
check(Format.number(-2000) == "-2K", "-2K")
check(Format.number(.infinity) == "–", "infinity")
check(Format.duration(2086) == "34m 46s", "duration got \(Format.duration(2086))")
check(Format.duration(nil) == "–", "nil duration")
check(Format.slider(129.4, rounding: 0) == "129", "slider rounding")

// MARK: cookie
check(Cookie.panelSession(from: Fixtures.setCookie) == "eyJpZCI6IjcyOSJ9.c2ln%3D%3D", "cookie value")
check(Cookie.panelSession(from: "a=b; Path=/, " + Fixtures.setCookie) == "eyJpZCI6IjcyOSJ9.c2ln%3D%3D", "joined headers")
check(Cookie.panelSession(from: "other=1") == nil, "no cookie")

// MARK: overview
let ov = Overview(json(Fixtures.overview))
check(ov.who == "Taubey", "who")
check(ov.online == 1 && ov.total == 2, "online/total")
check(ov.rebirths == 193, "rebirths")
check(ov.nextRebirth?.eta == 2086, "next rebirth eta")
check(ov.nextRebirth?.account == "Taubeyyyy", "next rebirth account")
check(ov.events.count == 1, "a broken event costs only itself, got \(ov.events.count)")
check(ov.agents.count == 2, "two agents")
check(ov.agents.first?.online == true, "online agent")
check(ov.agents.last?.overrides == 0, "overrides as text")
check(ov.agents.last?.uptime == nil, "null uptime")
check(ov.agents.first?.note == "idle", "note")
check(ov.agents.first?.statLines.first?.0 == "Runtime", "stat order")
let best = ov.raritiesBestFirst
check(best.first?.name == "Supreme", "best first got \(String(describing: best.first))")
check(best.last?.name == "Halloween" && best.last?.count == 3, "unknown rarity goes last, count from text")

// MARK: inventory
let inv = Inventory(json(Fixtures.inventory))
check(inv.rows.count == 3, "rows")
check(inv.rows[2].items == nil, "never reported is nil, not empty")
check(inv.rows[0].items?.count == 2, "broken item dropped")
let all = inv.merged(game: "Fish an Anime RNG", account: "")
let rubie = all.first { $0.name == "Rubie Hoshi" }
check(rubie?.count == 80, "merged count got \(String(describing: rubie?.count))")
check(rubie?.accounts.count == 2, "merged accounts")
check(inv.merged(game: "Fish an Anime RNG", account: "Alt").count == 1, "one account")
check(inv.rank("Divine") > inv.rank("Ascended"), "ladder rank")
check(all.first { $0.name == "Itsi Naka" }?.count == 14, "count from text")

// MARK: schema + config
let schema = Schema(json(Fixtures.schema)["schema"])
check(schema != nil, "schema parses")
check(schema?.tabs == ["Home", "Bag"], "tabs without Debug got \(String(describing: schema?.tabs))")
check(schema?.sections.first { $0.group == "Clear" }?.items.count == 1, "unknown control dropped")
let slider = schema?.sections.first { $0.group == "Unattended" }?.items.first
check(slider?.kind == .slider && slider?.max == 240 && slider?.suffix == " fps", "slider fields")
check(Schema(.null) == nil, "no schema yet")

let cfg = AgentConfig(json(Fixtures.agent))
check(cfg.value("Paused").bool == true, "override wins")
check(cfg.value("HubFpsCap").double == 60, "the game default is what the instance is set to, before its last report")
check(AgentConfig(current: ["X": .number(1)], overrides: [:], defaults: [:]).value("X").double == 1, "last report when nothing is set")
check(cfg.value("ClearRarities").selection.isEmpty, "empty Lua list is an empty selection")
check(JSONValue.object(["Common": .bool(true), "Rare": .bool(false)]).selection == ["Common"], "selection")
check(cfg.value("Missing").isNull, "missing")

// MARK: history
let hist = parseHistory(json(Fixtures.history))
check(hist.count == 2 && hist[1].value == 8, "history")
check(abs(hist[0].date.timeIntervalSince1970 - 1794093481) < 1, "history ms to s")

// MARK: encoding round trip
let body: JSONValue = .object(["changes": .object(["Paused": .bool(true), "HubFpsCap": .number(60)])])
let back = try? JSONValue.parse(body.encoded())
check(back == body, "encode round trip")
check(JSONValue.string("3").int == 3, "int from text")
check(JSONValue.number(100000000000000001).string != nil, "big id as text")

// MARK: notifications
func ev(_ kind: String, _ at: Double, _ title: String = "t", _ detail: String = "") -> HubEvent {
    HubEvent(.object(["kind": .string(kind), "at": .number(at), "title": .string(title), "detail": .string(detail),
                      "account": .string("Taubeyyyy"), "game": .string("Fish an Anime RNG")]))!
}
let evs = (0..<10).map { ev($0 % 2 == 0 ? "catch" : "server", 1000 + Double($0)) } + [ev("trouble", 2000)]
let since = Date(timeIntervalSince1970: 1003)
let picked = AlertLogic.fresh(evs, since: since, kinds: ["catch", "trouble"], limit: 5)
check(picked.count == 4, "catch 1004,1006,1008 + trouble got \(picked.count)")
check(picked.first?.at == Date(timeIntervalSince1970: 1004) && picked.last?.kind == "trouble", "oldest first")
check(AlertLogic.fresh(evs, since: Date(timeIntervalSince1970: 0), kinds: ["catch"], limit: 2).count == 2, "limit")
check(AlertLogic.fresh(evs, since: since, kinds: []).isEmpty, "nothing wanted")
check(AlertLogic.newest(evs, after: since) == Date(timeIntervalSince1970: 2000), "newest")
check(AlertLogic.newest([], after: since) == since, "newest of none")
let catchText = AlertLogic.text(for: ev("catch", 1, "Rubie Hoshi [Electric]", "Divine"))
check(catchText.title.contains("Divine: Rubie Hoshi"), "catch title got \(catchText.title)")
check(catchText.body == "Taubeyyyy · Fish an Anime RNG", "catch body")
let agentsNow = ov.agents
check(AlertLogic.onlineIds(agentsNow) == ["100000000000000001|taubeyyyy|fish an anime rng"], "online ids")
check(AlertLogic.wentOffline(previous: ["729|alt|adopt me!"], agents: agentsNow).map { $0.account } == ["Alt"], "went offline")
check(AlertLogic.wentOffline(previous: [], agents: agentsNow).isEmpty, "nothing was online")

// the simulator tour's sample data has to parse like the real thing
let demoOverview = Overview(Demo.answer("/api/overview?range=session"))
check(demoOverview.agents.count == 2 && demoOverview.events.count == 6, "demo overview got \(demoOverview.agents.count)/\(demoOverview.events.count)")
// the watchdog's restarts come in as events of their own
check(demoOverview.events.contains { $0.title.hasPrefix("Watchdog") && $0.account == "Taubeyyyy" }, "demo watchdog event")
check(Overview(Demo.answer("/api/overview?range=session&account=Alt")).agents.count == 1, "demo account filter")
// nothing the script reports is dropped: gems and food in the totals, every
// metric either in the script's own lines or in the extra ones, never twice
check(demoOverview.food > 0 && demoOverview.gemsEarned > 0, "totals carry food and earned gems")
if let c = demoOverview.chances {
    check(c.ordered(ladder: demoOverview.ladder).first?.name == "Apex", "chances best first")
    check(abs((c.minutes(225000) ?? 0) - 225000 / 277.2) < 0.01, "minutes at the pace")
} else {
    check(false, "demo chances read")
}
if let main = demoOverview.agents.first(where: { $0.account == "Taubeyyyy" }) {
    let extra = main.extraLines.map { $0.0 }
    check(main.statLines.contains { $0.0 == "Gems" }, "gems line")
    check(extra.contains("Cash insgesamt verdient") && extra.contains("Rute") && extra.contains("Würfe"), "extra lines: \(extra)")
    check(!extra.contains("Cash") && !extra.contains("Gems"), "no value twice: \(extra)")
    check(main.rarityCounts.first?.name == "God", "rarities best first")
} else {
    check(false, "demo main agent")
}
check(Inventory(Demo.answer("/api/inventory")).rows.count == 2, "demo inventory")
check(Schema(Demo.answer("/api/game/x/schema")["schema"])?.tabs.count == 4, "demo schema")
check(parseHistory(Demo.answer("/api/history?metric=cash")).count == 48, "demo history")

check(HubAPI.imagePath(game: "Fish an Anime RNG", name: "Mari Kita II") == "/api/img/Fish%20an%20Anime%20RNG/Mari%20Kita%20II",
      "picture path got \(String(describing: HubAPI.imagePath(game: "Fish an Anime RNG", name: "Mari Kita II")))")
check(HubAPI.imageURL(game: "Fish an Anime RNG", name: "Kafka")?.absoluteString == "https://taubey.com/api/img/Fish%20an%20Anime%20RNG/Kafka",
      "picture url")

check(HubAPI.accountQuery("") == "", "no account, no filter")
check(HubAPI.accountQuery("Taubey yyy") == "&account=Taubey%20yyy", "account encoded got \(HubAPI.accountQuery("Taubey yyy"))")

// MARK: push
check(PushLogic.hex(Data([0x00, 0xab, 0x10, 0xff])) == "00ab10ff", "token hex got \(PushLogic.hex(Data([0x00, 0xab, 0x10, 0xff])))")
check(PushLogic.tab(for: "sessions") == 1 && PushLogic.tab(for: "accounts") == 1, "push opens the instances")
check(PushLogic.tab(for: "overview") == 0 && PushLogic.tab(for: "") == 0, "push opens the overview")
check(PushLogic.working(json("{\"ok\":true,\"configured\":true,\"lastOk\":\"2026-11-13 20:00:00\",\"lastError\":null}")), "push working")
check(!PushLogic.working(json("{\"ok\":true,\"configured\":true,\"lastOk\":null,\"lastError\":null}")), "no push through yet")
check(!PushLogic.working(json("{\"ok\":true,\"configured\":false,\"lastOk\":\"x\",\"lastError\":null}")), "no key on the server")
check(!PushLogic.working(json("{\"ok\":true,\"configured\":true,\"lastOk\":\"x\",\"lastError\":\"400 BadDeviceToken\"}")), "refused since")
let alertSettings = AlertSettings(json("{\"ok\":true,\"alerts\":{\"trouble\":false,\"silent\":true,\"back\":false,\"summary\":true,\"catches\":\"God\"},\"apns\":{\"available\":true,\"devices\":2}}"))
check(!alertSettings.trouble && alertSettings.silent && !alertSettings.back && alertSettings.catches == "God", "alert settings read")
check(alertSettings.appPush && alertSettings.appDevices == 2, "apns state read")
check(AlertSettings(Demo.answer("/api/alerts")).barkSet && AlertSettings(Demo.answer("/api/alerts")).barkHint == "…k3Qx", "demo alerts: bark")

// a Bark push opens the app on the right tab
check(HubLink.tab(for: URL(string: "taubey://open?view=activity")!) == 0, "bark link: events open on the overview")
check(HubLink.tab(for: URL(string: "taubey://open?view=trade")!) == 3, "bark link: trade")
check(HubLink.tab(for: URL(string: "taubey://open?view=sessions")!) == 1, "bark link: instances")
check(HubLink.tab(for: URL(string: "taubey://open")!) == 0, "bark link: overview")
check(HubLink.tab(for: URL(string: "https://taubey.com/dashboard")!) == nil, "only taubey:// links")
check(HubLink.url(view: "activity") == "taubey://open?view=activity" && HubLink.url(view: "") == "taubey://open", "bark link built")

// updates from GitHub's release page, installed by TrollStore
let releaseJSON = json("""
{"tag_name":"build-37","name":"Taubey Build 37","assets":[{"name":"Taubey.ipa","browser_download_url":"https://github.com/Taubeyyy/taubey-hub-ios/releases/download/build-37/Taubey.ipa"}]}
""")
if let r = AppRelease(releaseJSON) {
    check(r.build == 37 && r.isNewer(than: 36) && !r.isNewer(than: 37), "release build number")
    check(r.installURL?.absoluteString == "apple-magnifier://install?url=https://github.com/Taubeyyy/taubey-hub-ios/releases/download/build-37/Taubey.ipa",
          "trollstore link: \(r.installURL?.absoluteString ?? "nil")")
} else {
    check(false, "release parsed")
}
check(AppRelease(json("{\"tag_name\":\"v1\",\"assets\":[]}")) == nil, "no ipa, no release")
check(AlertSettings(json("{\"alerts\":{\"catches\":\"\",\"catchNames\":[\"AI Hoshi\"]}}")).catchNames == ["AI Hoshi"], "catch names read")

// a catch is announced by the server's rule: the floor set under Alerts, or a watched name
let tiers = ["Common", "Rare", "Divine", "God", "Apex"]
func catchEvent(_ title: String, _ rarity: String) -> HubEvent {
    HubEvent(json("{\"at\":1763200000,\"kind\":\"catch\",\"title\":\"\(title)\",\"detail\":\"\(rarity)\"}"))!
}
check(!AlertLogic.wanted(catchEvent("Rubie Hoshi [Electric]", "Divine"), floor: "God", names: [], ladder: tiers), "divine below a god floor")
check(AlertLogic.wanted(catchEvent("AI Hoshi", "God"), floor: "God", names: [], ladder: tiers), "god at a god floor")
check(AlertLogic.wanted(catchEvent("Kaito", "Apex"), floor: "God", names: [], ladder: tiers), "apex above a god floor")
check(AlertLogic.wanted(catchEvent("Aquella [Slime]", "Rare"), floor: "God", names: ["aquella"], ladder: tiers), "watched name, any mutation")
check(!AlertLogic.wanted(catchEvent("AI Hoshi", "God"), floor: "", names: [], ladder: tiers), "nothing set, nothing said")
check(AlertLogic.wanted(HubEvent(json("{\"at\":1763200000,\"kind\":\"trouble\",\"title\":\"x\"}"))!, floor: "", names: [], ladder: tiers), "trouble always")
// a screenshot of the photo stage: the card is found in the green screen
func stageShot(width: Int, height: Int, greenCharacter: Bool) -> CGImage {
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // the viewer's bars above and below, the game's green screen between (drawn in
    // CG's bottom-up space: y here counts from the bottom)
    ctx.setFillColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let game = CGRect(x: 0, y: 200, width: width, height: height - 500)
    ctx.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
    ctx.fill(game)
    let side = min(game.width, game.height) * 0.7
    let card = CGRect(x: game.midX - side / 2, y: game.midY - side / 2, width: side, height: side)
    ctx.setFillColor(red: 26 / 255, green: 22 / 255, blue: 32 / 255, alpha: 1)
    ctx.fill(card)
    // the character, a pale figure in the card - green clothes in the second case
    ctx.setFillColor(red: greenCharacter ? 0.1 : 0.95, green: greenCharacter ? 0.9 : 0.8, blue: greenCharacter ? 0.1 : 0.7, alpha: 1)
    ctx.fill(CGRect(x: card.midX - 40, y: card.minY, width: 80, height: side * 0.8))
    return ctx.makeImage()!
}
do {
    let shot = stageShot(width: 600, height: 1300, greenCharacter: false)
    // in the picture's pixels (top-down): the game spans y 300...1100, the card is 420 wide, centred
    let found = StageFinder.card(in: shot)
    check(found != nil, "stage: card found")
    if let r = found {
        check(abs(r.width - 420) < 20 && abs(r.height - r.width) < 1, "stage: card size \(r.width)")
        check(abs(r.midX - 300) < 6 && abs(r.midY - 700) < 6, "stage: card in the middle \(r.midX),\(r.midY)")
    }
    let green = StageFinder.card(in: stageShot(width: 600, height: 1300, greenCharacter: true))
    check(green.map { abs($0.width - 420) < 20 && abs($0.midY - 700) < 6 } == true, "stage: green clothes do not cut the card")
    let ctx = CGContext(data: nil, width: 300, height: 300, bitsPerComponent: 8, bytesPerRow: 1200,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(red: 0.3, green: 0.2, blue: 0.5, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 300))
    check(StageFinder.card(in: ctx.makeImage()!) == nil, "stage: no green screen, no card")
}
check(MissingPicture(json("{\"game\":\"Fish an Anime RNG\",\"name\":\"CeCe\",\"rarity\":\"God\"}"))?.id == "Fish an Anime RNG|CeCe", "missing picture parsed")
check(MissingPicture(json("{\"game\":\"x\"}")) == nil, "missing picture without a name")

// the picture of a catch is the character's, without the mutation
check(catchEvent("Rubie Hoshi [Electric]", "Divine").character == "Rubie Hoshi", "catch: character without the mutation")
check(catchEvent("Rubie Hoshi [Electric]", "Divine").mutation == "Electric", "catch: its mutation")
check(catchEvent("Mari Kita II", "God").character == "Mari Kita II" && catchEvent("Mari Kita II", "God").mutation.isEmpty, "catch: no mutation")

// MARK: German for what the script says
check(Lingo.label("Next rebirth") == "Nächster Rebirth" && Lingo.label("Whatever") == "Whatever", "labels")
check(Lingo.value("34m 46s  (236Qi short)") == "34m 46s (fehlen 236Qi)", "short got \(Lingo.value("34m 46s  (236Qi short)"))")
check(Lingo.value("all bought") == "alle gekauft", "all bought")
check(Lingo.value("hooked - Divine") == "am Haken – Divine", "status got \(Lingo.value("hooked - Divine"))")
check(Lingo.value("off") == "aus" && Lingo.value("Rod of the Heavens") == "Rod of the Heavens", "names stay")
check(Lingo.event("Rejoined after: teleported by the game") == "Neu verbunden – vom Spiel teleportiert",
      "rejoin event got \(Lingo.event("Rejoined after: teleported by the game"))")
check(Lingo.event("no catches for 10 min") == "Seit 10 min kein Fang", "stall event got \(Lingo.event("no catches for 10 min"))")
check(Lingo.event("Rubie Hoshi [Electric]") == "Rubie Hoshi [Electric]", "a catch stays")
check(Lingo.detail("afk screen off, fps cap 60 · Potassium") == "AFK-Bild aus, FPS-Limit 60 · Potassium", "detail")

// MARK: what is new, and the items
let demoInv = Inventory(Demo.answer("/api/inventory"))
let fresh = demoInv.fresh(game: "Fish an Anime RNG", account: "")
check(fresh.count == 2 && fresh[0].item.name == "Kaneko II" && fresh[1].item.name == "AI Hoshi", "fresh newest first got \(fresh.map { $0.item.name })")
check(demoInv.fresh(game: "Fish an Anime RNG", account: "Alt").isEmpty, "nothing new on the alt")
check(demoInv.things(game: "Fish an Anime RNG", account: "").count == 1, "items from one instance")
check(demoInv.things(game: "Fish an Anime RNG", account: "").first?.things?.boxes.first?.count == 21, "boxes in the inventory")

// MARK: the bag by character
let fishGame = "Fish an Anime RNG"
let demoGroups = demoInv.groups(game: fishGame, account: "")
if let itsi = demoGroups.first(where: { $0.name == "Itsi Naka" }) {
    check(itsi.variants.map { $0.level } == [543, 1, 1, 1], "highest level first got \(itsi.variants.map { $0.level })")
    check(itsi.variants.map { $0.mutation } == ["Lava", "Lava", "Void", ""], "same mutation, other level stays apart got \(itsi.variants.map { $0.mutation })")
    check(itsi.count == 40 && itsi.topLevel == 543 && itsi.locked, "group totals got \(itsi.count)")
    check(itsi.summary == "4 Sorten · Lv 543", "summary got \(itsi.summary)")
    check(itsi.matching("lava")?.variants.count == 2 && itsi.matching("itsi")?.variants.count == 4 && itsi.matching("xyz") == nil, "search in a group")
} else {
    check(false, "demo group")
}
check(demoGroups.first { $0.name == "AI Hoshi" }?.summary == "ohne Mutation · Lv 12", "one kind says which")
check(demoInv.groups(game: fishGame, account: "Alt").count == 2, "groups of one account")
check(demoGroups.first { $0.name == "Rubie Hoshi" }?.count == 80, "the same key adds up across accounts")
check(demoInv.sorted(demoGroups, by: "rarity").first?.name == "AI Hoshi", "best rarity first")
check(demoInv.sorted(demoGroups, by: "level").first?.name == "Itsi Naka", "highest level first")
let rubieHolders = demoInv.holders(of: "C|Rubie Hoshi|Electric", game: fishGame, account: "")
check(rubieHolders.map { $0.account } == ["Alt", "Taubeyyyy"] && rubieHolders[0].item.count == 4, "who has it")
check(demoInv.holders(of: "C|Rubie Hoshi|Electric", game: fishGame, account: "Alt").count == 1, "who has it, one account")

// MARK: two accounts
if let busy = demoOverview.agents.first(where: { $0.account == "Taubeyyyy" }), let alt = demoOverview.agents.first(where: { $0.account == "Alt" }) {
    check(busy.activity?.stoppable == true && busy.doing == "Charakter tauschen" && busy.activity?.waiting == ["Füttern"], "activity read")
    check(alt.activity == nil && !alt.doing.isEmpty, "a script without the activity still says something")
    check(busy.sacrifice?.ready == false && busy.sacrifice?.text == "noch 57 Rebirths", "way to the sacrifice got \(busy.sacrifice?.text ?? "nil")")
    check(alt.sacrifice?.ready == true && alt.sacrifice?.fraction == 1, "ready at 250")
    check(!busy.memoryHigh && alt.memoryHigh, "memory warning")
    check(busy.extraLines.contains { $0.0 == "Speicher vom Spiel (MB)" && $0.1 == "2299" }, "memory in whole MB")
    check(busy.extraLines.contains { $0.0 == "Script-Version" && $0.1 == "4.0" }, "script version stays text")
}
check(SacrificeProgress(rebirths: 249).text == "noch 1 Rebirth", "one rebirth left")
check(HubLink.account(for: URL(string: "taubey://open?view=overview&account=Taubeyyyy")!) == "Taubeyyyy", "link names the account")
check(HubLink.account(for: URL(string: "taubey://open?view=trade")!) == nil, "link without an account")
check(!AlertSettings(json("{\"alerts\":{\"sacrifice\":false}}")).sacrifice && AlertSettings(json("{}")).sacrifice, "sacrifice switch read")

// MARK: plot (remote control)
if let report = PlotReport(Demo.answer("/api/agent/1%7Calt/plot")) {
    check(report.shops.first?.sorted.first?.id == "TripleHook" && report.shops.first?.sorted.last?.owned == true, "the gem store, owned last")
    check(report.shops.first { $0.id == "boost" }?.sorted.first?.gems == 10000, "the boost shop, in stock first")
    check(report.shops.last?.offers.isEmpty == true && report.shops.last?.restockAt == nil, "no visitor")
    check(report.pairs(.active).count == 1 && report.pairs(.ready).first?.b == "Selene", "pairs, the best first")
    check(report.pairs(.half).first?.missing == "Exodia" && report.pairs(.nobody).first?.missing == nil, "who a pair lacks")
    check(report.stands.count == 7 && report.occupied == 6, "stands read got \(report.stands.count)/\(report.occupied)")
    check(report.usable.count == 6 && report.free == 0 && report.lockedCount == 1, "free and locked stands")
    check(report.stands[0].held && !report.stands[0].pinned && report.stands[0].costTen == 460000000, "stand flags and prices")
    check(report.stands[2].costTen == nil && report.stands[6].locked, "missing price stays nil, locked stand")
    check(report.stands[3].label == "Stand 5 · bezahlt" && report.stands[0].label == "Stand 1", "stand label got \(report.stands[3].label)")
    check(report.stands[3].number == 5 && report.stands[4].number == 17 && report.stands[0].number == 1, "stand numbers")
    check(report.jobs.count == 3 && report.jobs[1].whoName == "Kafka" && report.jobs[1].held, "jobs read")
    check(!report.jobs[2].busy && report.jobs[2].whoName.isEmpty, "free job")
    check(report.spare.count == 3 && report.spare[0].id == "C|Almira Eye|Gold|L353", "spare read")
    check(report.spare[1].potential > report.spare[0].potential, "a strong level-1 has more in it than a levelled one")
    check(report.spare[1].title == "Miki [Slime]" && report.spare[2].title == "Orihira", "spare titles")
    check(report.items.boxes.first?.count == 21 && report.items.potions[1].running && report.items.materials.count == 3, "items read")
    check(report.age == 12 && report.smart, "age and placer mode")
} else {
    check(false, "demo plot does not parse")
}
check(PlotReport(json("{\"ok\":true,\"plot\":null,\"age\":null}")) == nil, "no report yet")
let outcome = CommandOutcome(json("{\"id\":7,\"cmd\":\"stand.swap\",\"done\":true,\"result\":{\"ok\":false,\"note\":\"not in the bag\"}}"))
check(outcome?.done == true && outcome?.ok == false && outcome?.note == "not in the bag", "command outcome")
check(CommandOutcome(json("{\"id\":8,\"done\":false,\"result\":null}"))?.done == false, "command still out")
check(HubAPI.agentPath("1|alt|fish an anime rng") == "1%7Calt%7Cfish%20an%20anime%20rng", "agent path got \(HubAPI.agentPath("1|alt|fish an anime rng"))")

// MARK: trade (live from the script)
let tradeNow = Date(timeIntervalSince1970: 1_795_380_000)
let tradeDemo = TradeLive(Demo.answer("/api/agent/1%7Chelper/trade")["trade"], now: tradeNow)
check(tradeDemo.open && tradeDemo.partner == "Taubey" && tradeDemo.partnerTrusted, "trade: partner read")
check(tradeDemo.mine.count == 2 && tradeDemo.theirs.first?.name == "Changlia" && tradeDemo.theirs.first?.level == 357, "trade: both sides")
check(tradeDemo.selfFee == 300000 && tradeDemo.otherAccepted && !tradeDemo.selfAccepted, "trade: fee and accepts")
check(tradeDemo.request?.name == "Mystisyde" && tradeDemo.request?.left(now: tradeNow) == 14, "trade: request with time left")
check(tradeDemo.request?.left(now: tradeNow.addingTimeInterval(30)) == 0, "trade: a request runs out")
check(tradeDemo.players.count == 3 && tradeDemo.players.first { $0.name == "Mystisyde" }?.title == "Mysti (@Mystisyde)", "trade: players")
check(tradeDemo.trusted.map { $0.name } == ["Taubey"] && tradeDemo.settings.onlyReceive && !tradeDemo.settings.window, "trade: trusted and settings")
check(tradeDemo.items?.count == 9 && tradeDemo.items?.first { $0.gk == "C|Miki||L314" }?.locked == true, "trade: items with lock")
check(tradeDemo.offered["C|Orihira||L315"] == 1, "trade: what is in already")
check(tradeDemo.items?.first { $0.gk == "C|Orihira||L315" }?.placed == true && tradeDemo.gameSays == "Taubey accepted the trade!", "trade: on a stand, the game's word")
check(tradeDemo.status == "Taubey hat angenommen – jetzt du", "trade: status got \(tradeDemo.status)")
let tradeChars = TradeLogic.shown(tradeDemo.items ?? [], filter: .characters, search: "")
check(tradeChars.count == 6 && tradeChars.first?.name == "Kafkia", "trade: characters best first got \(tradeChars.first?.name ?? "-")")
check(TradeLogic.shown(tradeDemo.items ?? [], filter: .materials, search: "").count == 2, "trade: materials")
check(TradeLogic.shown(tradeDemo.items ?? [], filter: .all, search: "void").map { $0.name } == ["Sukana"], "trade: search by mutation")
check(TradeLogic.amount(step: 10, free: 3) == 3 && TradeLogic.amount(step: nil, free: 56) == 56 && TradeLogic.amount(step: 1, free: 0) == 0, "trade: amounts")
check(TradeLogic.german("waiting for Taubey to put something in") == "Warte, bis Taubey etwas reinlegt", "trade: why in German")
let tradeEmpty = TradeLive(json("{\"open\":false,\"players\":[],\"log\":[]}"), now: tradeNow)
check(!tradeEmpty.open && tradeEmpty.request == nil && tradeEmpty.items == nil && tradeEmpty.settings.take, "trade: nothing open")

// MARK: watchdog (pause from the app)
let wdNow = Date(timeIntervalSince1970: 1_795_373_000)
let wdRun = WatchdogState(json("{\"ok\":true,\"pauseUntil\":0,\"pauseLeft\":0,\"seenAgo\":14,\"version\":7,\"latest\":7}"))
check(wdRun.mood(now: wdNow) == .running && !wdRun.paused(now: wdNow) && !wdRun.needsInstall, "watchdog running")
check(wdRun.detail(now: wdNow).hasSuffix("v7"), "running detail names the version got \(wdRun.detail(now: wdNow))")
let wdPaused = WatchdogState(json("{\"pauseUntil\":1795376600,\"seenAgo\":5,\"version\":7,\"latest\":7}"))
check(wdPaused.mood(now: wdNow) == .paused && wdPaused.paused(now: wdNow), "watchdog paused")
check(!wdPaused.paused(now: Date(timeIntervalSince1970: 1_795_376_601)), "a pause runs out by itself")
let wdOld = WatchdogState(json("{\"pauseUntil\":0,\"seenAgo\":20,\"version\":0,\"latest\":7,\"install\":\"curl x | sh\"}"))
check(wdOld.needsInstall && wdOld.install == "curl x | sh", "a copy from before v7 needs one install")
let wdQuiet = WatchdogState(json("{\"pauseUntil\":0,\"seenAgo\":900,\"version\":7,\"latest\":7}"))
check(wdQuiet.mood(now: wdNow) == .quiet && !wdQuiet.needsInstall, "watchdog quiet")
check(WatchdogState(json("{\"ok\":true,\"seenAgo\":null,\"latest\":7}")).mood(now: wdNow) == .unknown, "never seen")
check(WatchdogState(Demo.answer("/api/watchdog/state")).listening, "demo watchdog listens")
let wdOff = WatchdogState(json("{\"seenAgo\":5,\"version\":10,\"latest\":10,\"off\":{\"Taubeyhelper\":1795376600,\"Old\":1795300000}}"))
check(wdOff.offUntil("Taubeyhelper", now: wdNow) != nil && wdOff.offUntil("Schlimakawak", now: wdNow) == nil, "one account off")
check(wdOff.offUntil("Old", now: wdNow) == nil && wdOff.offUntil("Taubeyhelper", now: Date(timeIntervalSince1970: 1_795_376_601)) == nil, "an account comes back by itself")

print("\(passed) passed, \(failures) failed")
if failures > 0 { exit(1) }
