// The pages behind the watchlist: one share in detail, holdings and news. Also skins and notifications.

import AppKit
import SwiftUI
import UserNotifications

final class Looks: ObservableObject {
    private(set) static var current = Skin(rawValue: UserDefaults.standard.string(forKey: "skin") ?? "") ?? .plum
    @Published private(set) var skin = Looks.current

    private(set) static var hidden = UserDefaults.standard.bool(forKey: "hideAmounts")
    @Published private(set) var hidingAmounts = Looks.hidden

    /// For when someone's looking. Percentages and share prices stay.
    func hide(_ on: Bool) {
        Looks.hidden = on
        UserDefaults.standard.set(on, forKey: "hideAmounts")
        hidingAmounts = on
    }

    func wear(_ next: Skin) {
        Looks.current = next
        UserDefaults.standard.set(next.rawValue, forKey: "skin")
        skin = next
    }
}

final class Pages: ObservableObject {
    enum Page: String, CaseIterable { case shares = "Shares", holdings = "Holdings", news = "News" }
    @Published var page: Page = .shares
    @Published var open: Int?                // the box being looked at in detail

    func show(_ next: Page) {
        open = nil
        page = next
    }
}

// MARK: - Options

struct OptionsMenu: View {
    @ObservedObject var list: Watchlist
    @ObservedObject var looks: Looks

    var body: some View {
        Menu {
            Menu("Skin") {
                ForEach(Skin.allCases, id: \.self) { skin in tick(skin.rawValue, looks.skin == skin) { looks.wear(skin) } }
            }
            Menu("Main currency") {
                ForEach(Rates.homes, id: \.self) { code in tick(code, list.rates.home == code) { list.setHome(code) } }
            }
            tick("Show today's total in the menu bar", list.showTotal) { list.showTotal.toggle() }
            tick("Open when your Mac starts", list.opensAtLogin) { list.toggleLogin() }
        } label: { Image(systemName: "gearshape") }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Options")
    }

    private func tick(_ title: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button { action() } label: {
            if on { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }
}

// MARK: - Notifications

final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    func ask() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { @Sendable _, _ in }
    }

    /// The window and the menu bar show the alert as well, in case notifications are turned off.
    func send(title: String, body: String) {
        NSSound(named: "Glass")?.play()
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list])
    }
}

// MARK: - News

@MainActor
final class News: ObservableObject {
    struct Shelf {
        var stories: [Headline] = []
        var fetched: Date?
        var failed = false
    }
    enum Topic: String, CaseIterable { case us = "US market", asx = "ASX", mine = "My shares" }

    @Published var topic: Topic = .us
    @Published private(set) var shelves: [String: Shelf] = [:]
    @Published private(set) var loading: Set<String> = []

    private static let us = ["^GSPC", "^IXIC,^DJI", "SPY,QQQ,DIA"]
    private static let asx = ["^AXJO", "^AORD", "BHP.AX,CBA.AX,CSL.AX"]

    /// Headlines are kept for ten minutes. "Refresh" fetches them straight away.
    func load(_ topic: Topic, symbols: [String], fresh: Bool = false) async {
        switch topic {
        case .us: await fill(topic.rawValue, News.us.map { ($0, false) }, stopAtFirst: true, fresh)
        case .asx: await fill(topic.rawValue, News.asx.map { ($0, true) }, stopAtFirst: true, fresh)
        case .mine:
            let us = symbols.filter { !$0.hasSuffix(".AX") }, asx = symbols.filter { $0.hasSuffix(".AX") }
            // A few codes at a time, so one busy company doesn't crowd out the rest.
            let groups = [(us, false), (asx, true)].flatMap { list, home in
                stride(from: 0, to: list.count, by: 5).map { (list[$0..<min($0 + 5, list.count)].joined(separator: ","), home) }
            }
            await fill(topic.rawValue, groups, stopAtFirst: false, fresh)
        }
    }

    func load(share symbol: String) async {
        await fill(symbol, [(symbol, symbol.hasSuffix(".AX"))], stopAtFirst: true, false)
    }

    private func fill(_ key: String, _ groups: [(String, Bool)], stopAtFirst: Bool, _ fresh: Bool) async {
        if loading.contains(key) { return }
        if !fresh, let shelf = shelves[key], !shelf.failed, let fetched = shelf.fetched,
           Date().timeIntervalSince(fetched) < 600 { return }
        loading.insert(key)
        defer { loading.remove(key) }
        var lists: [[Headline]] = []
        var worked = groups.isEmpty
        for (codes, home) in groups {
            guard let found = try? await Prices.headlines(codes, australia: home) else { continue }
            worked = true
            if !found.isEmpty { lists.append(found) }
            if stopAtFirst && !found.isEmpty { break }
        }
        if worked {
            shelves[key] = Shelf(stories: Headline.merge(lists, most: 40), fetched: Date(), failed: false)
        } else {
            // Keep the older headlines on screen and say they couldn't be updated.
            shelves[key, default: Shelf()].failed = true
        }
    }
}

struct StoryRow: View {
    let story: Headline
    let now: Date

    var body: some View {
        Button { NSWorkspace.shared.open(story.link) } label: {
            HStack(alignment: .top, spacing: 12) {
                Text(story.title).font(.system(size: 13)).multilineTextAlignment(.leading).lineLimit(2)
                Spacer(minLength: 0)
                Text(story.age(at: now)).font(.system(size: 11)).foregroundColor(.soft).fixedSize()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.box))
        .help("Open in your browser")
    }
}

struct Stories: View {
    let shelf: News.Shelf?
    let loading: Bool
    let empty: String
    var inline = false                       // part of a page that already scrolls

    var body: some View {
        if let shelf = shelf, !shelf.stories.isEmpty, inline {
            VStack(alignment: .leading, spacing: 6) {
                if shelf.failed { note("Couldn't update the headlines. These are the last ones found.") }
                ForEach(shelf.stories.prefix(12)) { story in StoryRow(story: story, now: Date()) }
                note("Headlines from Yahoo Finance. Click one to read it in your browser.")
            }
        } else if let shelf = shelf, !shelf.stories.isEmpty {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if shelf.failed { note("Couldn't update the headlines. These are the last ones found.") }
                    ForEach(shelf.stories) { story in StoryRow(story: story, now: Date()) }
                    note("Headlines from Yahoo Finance. Click one to read it in your browser.")
                }
            }
        } else {
            VStack(spacing: 8) {
                Spacer()
                if loading { ProgressView() }
                Text(loading ? "Getting the headlines…" : (shelf?.failed == true ? "Couldn't get the headlines. Your prices aren't affected." : empty))
                    .font(.system(size: 13)).foregroundColor(.soft).multilineTextAlignment(.center)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundColor(.soft).padding(.vertical, 4)
    }
}

struct NewsView: View {
    @ObservedObject var list: Watchlist
    @ObservedObject var news: News

    private var symbols: [String] { list.slots.map { $0.symbol }.filter { !$0.isEmpty } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Picker("News", selection: $news.topic) {
                    ForEach(News.Topic.allCases, id: \.self) { topic in Text(topic.rawValue).tag(topic) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 280)
                Spacer(minLength: 0)
                Button("Refresh") { Task { await news.load(news.topic, symbols: symbols, fresh: true) } }
                    .disabled(news.loading.contains(news.topic.rawValue))
            }
            Stories(shelf: news.shelves[news.topic.rawValue], loading: news.loading.contains(news.topic.rawValue),
                    empty: news.topic == .mine && symbols.isEmpty ? "Add some shares first, and their news will show here." : "No headlines right now.")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Loads when the page opens or the topic changes, then every ten minutes while it's on show.
        .task(id: news.topic) {
            while !Task.isCancelled {
                await news.load(news.topic, symbols: symbols)
                try? await Task.sleep(nanoseconds: 601_000_000_000)
            }
        }
    }
}

// MARK: - Holdings

enum Money {
    static func text(_ value: Double, _ currency: String, signed: Bool = false) -> String {
        if Looks.hidden { return "•••" }
        let sign = value < 0 ? "-" : (signed ? "+" : "")
        return sign + mark(currency) + abs(value).formatted(.number.precision(.fractionLength(2)))
    }
    static func mark(_ currency: String) -> String {
        ["USD": "US$", "AUD": "A$", "NZD": "NZ$", "CAD": "C$", "GBP": "£", "EUR": "€"][currency] ?? currency + " "
    }
    static func count(_ shares: Double) -> String { Looks.hidden ? "•••" : Typed.plain(shares) }
    static func percent(_ value: Double) -> String { String(format: "%+.2f%%", value) }
    static func color(_ value: Double) -> Color { value >= 0 ? .rise : .fall }
}

struct HoldingsView: View {
    @ObservedObject var list: Watchlist
    let open: (Int) -> Void

    private var held: [Slot] { list.slots.filter { $0.holding != nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if held.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Text("No holdings yet").font(.system(size: 18, weight: .semibold))
                    Text("On the Shares page, click a share, then enter how many you own and what you paid.")
                        .font(.system(size: 13)).foregroundColor(.soft).multilineTextAlignment(.center)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                everything
                HStack(spacing: 10) {
                    ForEach(list.totals, id: \.currency) { group in total(group.currency, group.total) }
                }
                row(["Share", "Owned", "Paid", "Price", "Value", "Today", "Gain or loss"], colors: [:])
                    .font(.system(size: 11)).foregroundColor(.soft)
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(held) { slot in line(slot) }
                    }
                }
                HStack(spacing: 8) {
                    Text("Tell me when something I own moves in a day by").font(.system(size: 12))
                    Picker("Move", selection: Binding(get: { list.moves.percent }, set: { list.setMove($0) })) {
                        ForEach(MoveWatch.choices, id: \.self) { choice in
                            Text(choice == 0 ? "Off" : "\(Int(choice))%").tag(choice)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 210)
                }
                Text("Kept only on this Mac. Brokerage and dividends aren't included.")
                    .font(.system(size: 11)).foregroundColor(.soft)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func rateNote(_ others: [String], _ home: String) -> String {
        var parts: [String] = []
        for code in others {
            guard let rate = list.rates.toHome(code) else { continue }
            parts.append(Money.mark(code) + "1 = " + Money.mark(home) + String(format: "%.4f", rate))
        }
        parts.append("Converted at today's rate, so gains don't include changes in the exchange rate.")
        return parts.joined(separator: "   ")
    }

    /// One figure for the lot, when more than the home currency is involved.
    @ViewBuilder private var everything: some View {
        let home = list.rates.home
        let others = list.totals.map { $0.currency }.filter { $0 != home }
        if !others.isEmpty {
            if let all = list.homeTotal {
                total(home, all, title: "Everything in \(home)")
                Text(rateNote(others, home))
                    .font(.system(size: 11)).foregroundColor(.soft)
            } else {
                Text(list.ratesFailed ? "Couldn't get the exchange rate, so there's no single total right now." : "Working out one total…")
                    .font(.system(size: 12)).foregroundColor(.soft)
            }
        }
    }

    private func total(_ currency: String, _ total: Total, title: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title ?? "Total in \(currency)").font(.system(size: 11)).foregroundColor(.soft)
            Text(Money.text(total.value, currency)).font(.system(size: 24, weight: .light)).monospacedDigit()
            Text("\(Money.text(total.gain, currency, signed: true)) (\(Money.percent(total.gainPercent))) in all")
                .foregroundColor(Money.color(total.gain))
            Text("\(Money.text(total.today, currency, signed: true)) (\(Money.percent(total.todayPercent))) today")
                .foregroundColor(Money.color(total.today))
        }
        .font(.system(size: 12, weight: .medium)).monospacedDigit()
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.box))
    }

    private func line(_ slot: Slot) -> some View {
        let holding = slot.holding ?? Holding(shares: 0, paid: 0)
        var cells = [slot.symbol, Money.count(holding.shares), Calculator.plain(holding.paid), "–", "–", "–", "–"]
        var colors: [Int: Color] = [:]
        if let quote = list.quotes[slot.symbol] {
            let today = holding.shares * quote.change, gain = holding.gain(at: quote.price)
            cells[3] = Calculator.plain(quote.price)
            cells[4] = Money.text(holding.value(at: quote.price), quote.currency)
            cells[5] = Money.text(today, quote.currency, signed: true)
            cells[6] = "\(Money.text(gain, quote.currency, signed: true)) (\(Money.percent(holding.gainPercent(at: quote.price))))"
            colors = [5: Money.color(today), 6: Money.color(gain)]
        }
        return Button { open(slot.id) } label: {
            row(cells, colors: colors)
                .font(.system(size: 13)).monospacedDigit()
                .padding(.vertical, 9)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.box))
        .help("Click to change it")
    }

    private func row(_ cells: [String], colors: [Int: Color]) -> some View {
        HStack(spacing: 8) {
            ForEach(Array(cells.enumerated()), id: \.offset) { cell in
                Text(cell.element)
                    .foregroundColor(colors[cell.offset])
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(minWidth: cell.offset == 6 ? 170 : 60, maxWidth: .infinity, alignment: cell.offset == 0 ? .leading : .trailing)
            }
        }
        .padding(.horizontal, 12)
    }
}

// MARK: - One share in detail

@MainActor
final class Detail: ObservableObject {
    @Published var range: ChartRange = .day
    @Published private(set) var points: [ChartRange: [Point]] = [:]
    @Published private(set) var failed: Set<ChartRange> = []
    @Published var pointer: Double?              // how far across the chart the mouse is, 0 to 1
    @Published var shares = ""
    @Published var paid = ""
    @Published var level = ""
    @Published var note = ""

    @Published var words: String
    @Published var against: String?              // the code this share is being compared with
    @Published private(set) var others: [String: [Point]] = [:]
    @Published private(set) var compareFailed = false

    init(_ slot: Slot) { words = slot.note ?? "" }

    func compare(with symbol: String?) {
        against = symbol
        pointer = nil
        // Different markets aren't open at the same time, so one day can't be compared.
        if symbol != nil && range == .day { range = .month }
    }
    var comparing: Bool { against != nil && range != .day }

    func loadOther() async {
        compareFailed = false
        guard let symbol = against, range != .day else { return }
        let range = self.range, key = symbol + range.rawValue
        if others[key] != nil { return }
        if let found = try? await Prices.history(symbol, range) { others[key] = found }
        else if !Task.isCancelled { compareFailed = true }
    }
    var other: [Point] { against.map { others[$0 + range.rawValue] ?? [] } ?? [] }

    func load(_ symbol: String, _ range: ChartRange) async {
        failed.remove(range)
        if let found = try? await Prices.history(symbol, range) { points[range] = found }
        else if !Task.isCancelled && points[range] == nil { failed.insert(range) }
    }
}

struct DetailView: View {
    @ObservedObject var list: Watchlist
    @ObservedObject var news: News
    let slot: Slot
    let close: () -> Void
    @StateObject private var detail: Detail

    init(list: Watchlist, news: News, slot: Slot, close: @escaping () -> Void) {
        self.list = list
        self.news = news
        self.slot = slot
        self.close = close
        _detail = StateObject(wrappedValue: Detail(slot))
    }

    var body: some View {
        let quote = list.quotes[slot.symbol]
        VStack(alignment: .leading, spacing: 10) {
            top(quote)
            ScrollView { details(quote) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: detail.range) {
            while !Task.isCancelled {
                await detail.load(slot.symbol, detail.range)
                try? await Task.sleep(nanoseconds: detail.range == .day ? 60_000_000_000 : 900_000_000_000)
            }
        }
        .task(id: (detail.against ?? "") + detail.range.rawValue) { await detail.loadOther() }
        .task(id: slot.symbol) { await news.load(share: slot.symbol) }
    }

    private func top(_ quote: Quote?) -> some View {
            HStack(alignment: .center, spacing: 12) {
                Button(action: close) { Label("Back", systemImage: "chevron.left") }
                    .keyboardShortcut(.cancelAction)
                VStack(alignment: .leading, spacing: 0) {
                    Text(slot.symbol).font(.system(size: 18, weight: .semibold))
                    Text(slot.name).font(.system(size: 12)).foregroundColor(.soft).lineLimit(1)
                }
                Spacer(minLength: 0)
                if let quote = quote {
                    Text(Calculator.plain(quote.price)).font(.system(size: 28, weight: .light)).monospacedDigit()
                    Text(String(format: "%+.2f (%+.2f%%) today", quote.change, quote.percent))
                        .font(.system(size: 13, weight: .medium)).monospacedDigit()
                        .foregroundColor(Money.color(quote.change))
                }
            }
    }

    private static let markets = [("S&P 500", "^GSPC"), ("Nasdaq", "^IXIC"), ("ASX 200", "^AXJO")]

    private func label(_ symbol: String) -> String {
        DetailView.markets.first { $0.1 == symbol }?.0 ?? symbol
    }

    private func details(_ quote: Quote?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Picker("Range", selection: $detail.range) {
                    ForEach(ChartRange.allCases, id: \.self) { range in Text(range.rawValue).tag(range) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 320)
                Menu(detail.against.map { "Compared with \(label($0))" } ?? "Compare with…") {
                    if detail.against != nil { Button("Stop comparing") { detail.compare(with: nil) } }
                    ForEach(DetailView.markets, id: \.1) { market in Button(market.0) { detail.compare(with: market.1) } }
                    Divider()
                    ForEach(list.slots.map { $0.symbol }.filter { !$0.isEmpty && $0 != slot.symbol }, id: \.self) { symbol in
                        Button(symbol) { detail.compare(with: symbol) }
                    }
                }
                .fixedSize()
                if detail.against != nil && detail.range == .day {
                    Text("Comparing starts at 5D.").font(.system(size: 12)).foregroundColor(.soft)
                }
                Spacer(minLength: 0)
            }
            BigChart(detail: detail, previous: quote?.previous, name: slot.symbol, other: detail.against.map { label($0) } ?? "")
                .frame(height: 240)
            if let quote = quote, let low = quote.yearLow, let high = quote.yearHigh,
               let place = YearRange.place(quote.price, low: low, high: high) {
                yearBar(low, high, place)
            }
            HStack(alignment: .top, spacing: 10) {
                owned(quote)
                alerts(quote)
            }
            card("Notes") {
                TextField("Why you bought it, or what to watch for", text: $detail.words, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .lineLimit(1...6)
                    .padding(7)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.ground))
                    .onChange(of: detail.words) { list.note(slot.id, $0) }
            }
            Text("News").font(.system(size: 13, weight: .semibold))
            Stories(shelf: news.shelves[slot.symbol], loading: news.loading.contains(slot.symbol),
                    empty: "No headlines for \(slot.symbol) right now.", inline: true)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func yearBar(_ low: Double, _ high: Double, _ place: Double) -> some View {
        HStack(spacing: 10) {
            Text("52-week low \(Calculator.plain(low))").fixedSize()
            GeometryReader { area in
                Rectangle().fill(Color.edge).frame(height: 3).position(x: area.size.width / 2, y: area.size.height / 2)
                Circle().fill(Color.accent).frame(width: 11, height: 11)
                    .position(x: area.size.width * CGFloat(place), y: area.size.height / 2)
            }
            .frame(height: 14)
            Text("high \(Calculator.plain(high))").fixedSize()
        }
        .font(.system(size: 12)).monospacedDigit()
        .foregroundColor(.soft)
        .padding(.horizontal, 12)
        .help("Where today's price sits between the lowest and highest of the past year")
    }

    private func owned(_ quote: Quote?) -> some View {
        card("What you own") {
            HStack(spacing: 8) {
                field("Shares", $detail.shares, save)
                field("Paid each", $detail.paid, save)
                Button("Add", action: save)
            }
            ForEach(Array(slot.purchases.enumerated()), id: \.offset) { purchase in
                HStack(spacing: 6) {
                    Text("\(Money.count(purchase.element.shares)) at \(Calculator.plain(purchase.element.paid))")
                    Button { remove(purchase.offset) } label: { Image(systemName: "xmark").foregroundColor(.soft) }
                        .buttonStyle(.plain)
                        .help("Remove this purchase")
                }
            }
            if let holding = slot.holding, let quote = quote {
                let gain = holding.gain(at: quote.price)
                if slot.purchases.count > 1 {
                    Text("\(Money.count(holding.shares)) in all, \(Calculator.plain(holding.paid)) each on average").foregroundColor(.soft)
                }
                Text("Worth \(Money.text(holding.value(at: quote.price), quote.currency)), \(Money.text(gain, quote.currency, signed: true)) (\(Money.percent(holding.gainPercent(at: quote.price))))")
                    .foregroundColor(Money.color(gain))
            } else {
                Text("Add each time you bought some. The average is worked out for you.").foregroundColor(.soft)
            }
        }
    }

    private func alerts(_ quote: Quote?) -> some View {
        card("Price alerts") {
            HStack(spacing: 8) {
                field("Tell me at", $detail.level, addAlert)
                Button("Add", action: addAlert)
                Text(detail.note).foregroundColor(.fall).lineLimit(2)
            }
            if (slot.alerts ?? []).isEmpty {
                Text("You're told once, when the price gets there. Ticker Bar has to be open.").foregroundColor(.soft)
            }
            ForEach(Array((slot.alerts ?? []).enumerated()), id: \.offset) { alert in
                HStack(spacing: 6) {
                    Text("\(alert.element.above ? "Rises to" : "Falls to") \(Calculator.plain(alert.element.level))")
                    Button { list.removeAlert(slot.id, alert.element) } label: { Image(systemName: "xmark").foregroundColor(.soft) }
                        .buttonStyle(.plain)
                        .help("Remove this alert")
                }
            }
        }
    }

    private func save() {
        guard let shares = Typed.positive(detail.shares), let paid = Typed.positive(detail.paid) else {
            list.message = "Enter the number of shares and the price paid, both above zero."
            return
        }
        list.message = ""
        guard slot.purchases.count < 50 else {
            list.message = "Fifty purchases is the most for one share."
            return
        }
        list.own(slot.id, slot.purchases + [Holding(shares: shares, paid: paid)])
        detail.shares = ""
        detail.paid = ""
    }

    private func remove(_ position: Int) {
        var left = slot.purchases
        guard left.indices.contains(position) else { return }
        left.remove(at: position)
        list.own(slot.id, left)
    }

    private func addAlert() {
        guard let level = Typed.positive(detail.level) else {
            detail.note = "Enter a price."
            return
        }
        if let problem = list.addAlert(slot.id, level: level) { detail.note = problem; return }
        detail.note = ""
        detail.level = ""
    }

    private func card<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 13, weight: .semibold))
            content()
        }
        .font(.system(size: 12))
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.box))
    }

    private func field(_ label: String, _ text: Binding<String>, _ done: @escaping () -> Void) -> some View {
        HStack(spacing: 5) {
            Text(label).foregroundColor(.soft).fixedSize()
            TextField("0", text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 13)).monospacedDigit()
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .frame(minWidth: 50, maxWidth: 90)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.ground))
                .onSubmit(done)
        }
    }
}

struct BigChart: View {
    @ObservedObject var detail: Detail
    let previous: Double?
    var name = ""
    var other = ""

    var body: some View {
        let points = detail.points[detail.range] ?? []
        VStack(alignment: .leading, spacing: 4) {
            if detail.comparing {
                if let pair = Compare.lines(points, detail.other) {
                    comparison(pair.a, pair.b)
                } else {
                    let stuck = detail.compareFailed || detail.failed.contains(detail.range) || (points.count > 1 && detail.other.count > 1)
                    Text(stuck ? "Couldn't compare these. Try another range." : "Getting the charts…")
                        .font(.system(size: 13)).foregroundColor(.soft)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if points.count > 1 {
                // A day is measured from yesterday's close, longer ranges from their first price.
                let base = detail.range == .day ? (previous ?? points[0].price) : points[0].price
                caption(points, base)
                chart(points, base)
                HStack {
                    Text(label(points[0].time))
                    Spacer()
                    Text(label(points[points.count - 1].time))
                }
                .font(.system(size: 11)).foregroundColor(.soft)
            } else {
                Text(detail.failed.contains(detail.range) ? "Couldn't get this chart. Try another range." : "Getting the chart…")
                    .font(.system(size: 13)).foregroundColor(.soft)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.box))
    }

    // Both start at 0%, whatever they cost.
    @ViewBuilder private func comparison(_ a: [Point], _ b: [Point]) -> some View {
        let first = min(a[0].time, b[0].time), last = max(a[a.count - 1].time, b[b.count - 1].time)
        let time = detail.pointer.map { first + $0 * (last - first) }
        let here = time.flatMap { Compare.nearest(a, to: $0) } ?? a[a.count - 1]
        let there = time.flatMap { Compare.nearest(b, to: $0) } ?? b[b.count - 1]
        HStack(spacing: 16) {
            key(name, here.price, .accent)
            key(other, there.price, .white)
            Spacer(minLength: 0)
            if time != nil { Text(label(here.time)).foregroundColor(.soft) }
        }
        .font(.system(size: 12, weight: .medium)).monospacedDigit()
        GeometryReader { area in
            let all = (a + b).map { $0.price } + [0]
            let low = all.min() ?? 0, high = all.max() ?? 1
            let scale = Scale(first: first, last: last, low: low, high: high, size: area.size)
            Path { path in
                path.move(to: CGPoint(x: 0, y: scale.y(0)))
                path.addLine(to: CGPoint(x: area.size.width, y: scale.y(0)))
            }
            .stroke(Color.soft.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
            scale.line(b).stroke(Color.white.opacity(0.75), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            scale.line(a).stroke(Color.accent, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
            if time != nil {
                Circle().fill(Color.white).frame(width: 7, height: 7).position(scale.point(there))
                Circle().fill(Color.accent).frame(width: 8, height: 8).position(scale.point(here))
            }
            hover(area.size.width)
        }
        HStack {
            Text(label(first))
            Spacer()
            Text(label(last))
        }
        .font(.system(size: 11)).foregroundColor(.soft)
    }

    private func key(_ name: String, _ percent: Double, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text("\(name) \(Money.percent(percent))")
        }
    }

    private struct Scale {
        let first: Double, last: Double, low: Double, high: Double
        let size: CGSize

        func x(_ time: Double) -> CGFloat { last > first ? size.width * CGFloat((time - first) / (last - first)) : 0 }
        func y(_ value: Double) -> CGFloat { high > low ? size.height * CGFloat(1 - (value - low) / (high - low)) : size.height / 2 }
        func point(_ point: Point) -> CGPoint { CGPoint(x: x(point.time), y: y(point.price)) }
        func line(_ points: [Point]) -> Path {
            Path { path in
                for (index, value) in points.enumerated() {
                    if index == 0 { path.move(to: point(value)) } else { path.addLine(to: point(value)) }
                }
            }
        }
    }

    private func hover(_ width: CGFloat) -> some View {
        Rectangle().fill(Color.white.opacity(0.001))
            .onContinuousHover { phase in
                switch phase {
                case .active(let place): detail.pointer = width > 0 ? min(1, max(0, Double(place.x / width))) : nil
                case .ended: detail.pointer = nil
                }
            }
    }

    private func picked(_ points: [Point]) -> Int? {
        guard let pointer = detail.pointer else { return nil }
        return min(points.count - 1, max(0, Int((pointer * Double(points.count - 1)).rounded())))
    }

    private func caption(_ points: [Point], _ base: Double) -> some View {
        let index = picked(points)
        let point = points[index ?? points.count - 1]
        let change = point.price - base
        let percent = base == 0 ? 0 : change / base * 100
        let low = points.map { $0.price }.min() ?? 0, high = points.map { $0.price }.max() ?? 0
        return HStack(spacing: 12) {
            Text(index == nil ? "\(detail.range.rawValue) change" : "\(label(point.time)): \(Calculator.plain(point.price))")
            Text(String(format: "%+.2f (%+.2f%%)", change, percent)).foregroundColor(Money.color(change))
            Spacer(minLength: 0)
            Text("Low \(Calculator.plain(low))   High \(Calculator.plain(high))").foregroundColor(.soft)
        }
        .font(.system(size: 12, weight: .medium)).monospacedDigit()
        .lineLimit(1)
    }

    private func chart(_ points: [Point], _ base: Double) -> some View {
        let last = points[points.count - 1].price
        let color = Money.color(last - base)
        return GeometryReader { area in
            let low = min(points.map { $0.price }.min() ?? base, base), high = max(points.map { $0.price }.max() ?? base, base)
            let span = high > low ? high - low : 1
            let width = area.size.width, height = area.size.height
            Sparkline(line: points.map { $0.price }, previous: base, color: color)
            if let index = picked(points) {
                let x = width * CGFloat(index) / CGFloat(points.count - 1)
                let y = height * CGFloat(1 - (points[index].price - low) / span)
                Path { path in
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: height))
                }
                .stroke(Color.soft.opacity(0.6), style: StrokeStyle(lineWidth: 1))
                Circle().fill(Color.accent).frame(width: 8, height: 8).position(x: x, y: y)
            }
            hover(width)
        }
    }

    private func label(_ time: Double) -> String {
        let date = Date(timeIntervalSince1970: time)
        return detail.range.showsTime ? date.formatted(.dateTime.weekday(.abbreviated).day().hour().minute())
            : date.formatted(.dateTime.day().month(.abbreviated).year())
    }
}
