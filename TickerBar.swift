// Ticker Bar: a menu bar watchlist, 5 boxes across and 6 down, with holdings, alerts and news.
// Build it with:  bash build.sh
// Prices come from Yahoo Finance's unofficial feed, with Nasdaq as a backup for US shares.
// They can be delayed, so don't use them for trade entries.

import AppKit
import ServiceManagement
import SwiftUI

// MARK: - Settings you may want to change

let columns = 5
let rows = 6
let maxPinned = 3                    // how many starred prices fit in the menu bar
let openRefresh: Double = 15         // seconds between updates while a market is trading
let closedRefresh: Double = 300      // seconds between updates for a closed market

// MARK: - Data

struct Quote {
    var price: Double
    var previous: Double
    var name: String
    var line: [Double]
    var sessions: Sessions?
    var source: String
    var fetched: Date
    var currency: String = "USD"
    var yearLow: Double?
    var yearHigh: Double?
    var stale: Bool = false

    var change: Double { price - previous }
    var percent: Double { previous == 0 ? 0 : change / previous * 100 }
}

// MARK: - Fetching prices

struct PriceError: Error {}

struct YahooReply: Decodable {
    struct Chart: Decodable { let result: [Entry]? }
    struct Entry: Decodable {
        let meta: Meta
        let timestamp: [Double]?
        let indicators: Indicators?
    }
    struct Meta: Decodable {
        let regularMarketPrice: Double?
        let regularMarketTime: Double?
        let chartPreviousClose: Double?
        let previousClose: Double?
        let shortName: String?
        let longName: String?
        let currency: String?
        let fiftyTwoWeekLow: Double?
        let fiftyTwoWeekHigh: Double?
        let currentTradingPeriod: Periods?
    }
    struct Periods: Decodable { let pre: Period?; let regular: Period?; let post: Period? }
    struct Period: Decodable { let start: Double; let end: Double }
    struct Indicators: Decodable { let quote: [Series]? }
    struct Series: Decodable { let close: [Double?]? }
    let chart: Chart
}

struct NasdaqReply: Decodable {
    struct Info: Decodable { let companyName: String?; let primaryData: Primary? }
    struct Primary: Decodable { let lastSalePrice: String?; let netChange: String? }
    let data: Info?
}

enum Prices {
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0", "Accept": "application/json"]
        return URLSession(configuration: config)
    }()

    static func load<T: Decodable>(_ type: T.Type, from address: String) async throws -> T {
        guard let url = URL(string: address) else { throw PriceError() }
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw PriceError() }
        return try JSONDecoder().decode(type, from: data)
    }

    static func quote(for symbol: String) async throws -> Quote {
        do {
            return try await yahoo(symbol)
        } catch {
            if symbol.hasSuffix(".AX") { throw error }
            return try await nasdaq(symbol)
        }
    }

    static func yahoo(_ symbol: String) async throws -> Quote {
        let address = "https://query1.finance.yahoo.com/v8/finance/chart/\(symbol)?interval=5m&range=1d&includePrePost=true"
        let reply = try await load(YahooReply.self, from: address)
        guard let entry = reply.chart.result?.first,
              let regularPrice = entry.meta.regularMarketPrice,
              let previous = entry.meta.chartPreviousClose ?? entry.meta.previousClose
        else { throw PriceError() }

        let closes: [Double?] = entry.indicators?.quote?.first?.close ?? []
        var line: [Double] = []
        var lastTime: Double = 0
        for (time, close) in zip(entry.timestamp ?? [], closes) {
            if let close = close {
                line.append(close)
                lastTime = time
            }
        }
        // A newer point than the regular price means a pre-market or after-hours trade.
        var price = regularPrice
        if let last = line.last, lastTime > (entry.meta.regularMarketTime ?? 0) { price = last }

        var sessions: Sessions?
        if let periods = entry.meta.currentTradingPeriod, let regular = range(periods.regular) {
            sessions = Sessions(pre: range(periods.pre), regular: regular, post: range(periods.post))
        }
        return Quote(price: price, previous: previous,
                     name: entry.meta.shortName ?? entry.meta.longName ?? "",
                     line: line, sessions: sessions, source: "Yahoo Finance", fetched: Date(),
                     currency: entry.meta.currency ?? (symbol.hasSuffix(".AX") ? "AUD" : "USD"),
                     yearLow: entry.meta.fiftyTwoWeekLow, yearHigh: entry.meta.fiftyTwoWeekHigh)
    }

    static func history(_ symbol: String, _ range: ChartRange) async throws -> [Point] {
        let reply = try await load(YahooReply.self, from: "https://query1.finance.yahoo.com/v8/finance/chart/\(inPath(symbol))?\(range.query)")
        guard let entry = reply.chart.result?.first else { throw PriceError() }
        let points = Point.join(entry.timestamp ?? [], entry.indicators?.quote?.first?.close ?? [])
        if points.count < 2 { throw PriceError() }
        return points
    }

    /// Index codes such as ^GSPC have a character that web addresses don't allow.
    static func inPath(_ symbol: String) -> String {
        symbol.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: ".-="))) ?? symbol
    }

    /// How much of one currency a unit of another buys.
    static func rate(from home: String, to other: String) async throws -> Double {
        let reply = try await load(YahooReply.self, from: "https://query1.finance.yahoo.com/v8/finance/chart/\(home)\(other)=X?interval=1d&range=1d")
        guard let rate = reply.chart.result?.first?.meta.regularMarketPrice, rate.isFinite, rate > 0 else { throw PriceError() }
        return rate
    }

    /// Yahoo's headlines for one or more codes, separated by commas.
    static func headlines(_ codes: String, australia: Bool = false) async throws -> [Headline] {
        let place = australia ? "region=AU&lang=en-AU" : "region=US&lang=en-US"
        let safe = codes.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: ".-,"))) ?? ""
        guard let url = URL(string: "https://feeds.finance.yahoo.com/rss/2.0/headline?s=\(safe)&\(place)") else { throw PriceError() }
        var request = URLRequest(url: url)
        request.setValue("application/rss+xml, text/xml, */*", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, data.count < 4_000_000 else { throw PriceError() }
        return FeedReader.read(data)
    }

    static func range(_ period: YahooReply.Period?) -> ClosedRange<Double>? {
        guard let period = period, period.end > period.start else { return nil }
        return period.start...period.end
    }

    static func nasdaq(_ symbol: String) async throws -> Quote {
        let address = "https://api.nasdaq.com/api/quote/\(symbol)/info?assetclass=stocks"
        let reply = try await load(NasdaqReply.self, from: address)
        guard let info = reply.data, let price = number(info.primaryData?.lastSalePrice) else { throw PriceError() }
        let change = number(info.primaryData?.netChange) ?? 0
        return Quote(price: price, previous: price - change, name: info.companyName ?? "",
                     line: [], sessions: nil, source: "Nasdaq", fetched: Date())
    }

    static func number(_ text: String?) -> Double? {
        guard let text = text else { return nil }
        return Double(text.filter { "0123456789.-".contains($0) })
    }
}

// MARK: - The watchlist

@MainActor
final class Watchlist: ObservableObject {
    @Published var slots: [Slot]
    @Published var quotes: [String: Quote] = [:]
    @Published var checking: Set<Int> = []
    @Published var message = ""
    @Published var updated = ""
    /// Alerts that have gone off and haven't been dismissed.
    @Published var bells: [String] = []

    @Published private(set) var rates = Rates(home: UserDefaults.standard.string(forKey: "home") ?? "AUD")
    @Published private(set) var ratesFailed = false
    @Published private(set) var moves = MoveWatch()
    @Published var showTotal = UserDefaults.standard.bool(forKey: "showTotal") {
        didSet { UserDefaults.standard.set(showTotal, forKey: "showTotal"); onChange() }
    }
    private var ratesFetched = Date.distantPast

    var onChange: () -> Void = {}
    private var refreshing = false
    private let key = "slots"

    init() {
        var start = (0..<(columns * rows)).map { Slot(id: $0) }
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode([Slot].self, from: data) {
            for slot in saved where start.indices.contains(slot.id) { start[slot.id] = slot }
        } else {
            start[0] = Slot(id: 0, symbol: "TSLA", name: "Tesla", pinned: true)
            start[1] = Slot(id: 1, symbol: "AMZN", name: "Amazon", pinned: true)
        }
        slots = start
        if let data = UserDefaults.standard.data(forKey: "moves"),
           let saved = try? JSONDecoder().decode(MoveWatch.self, from: data) { moves = saved }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(slots) { UserDefaults.standard.set(data, forKey: key) }
        onChange()
    }

    /// Puts a ticker in an empty box. Returns true if a price was found.
    func fill(_ id: Int, with text: String) async -> Bool {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty, !checking.contains(id) else { return false }
        guard let symbol = Slot.clean(text) else {
            message = "\(text) doesn't look like a ticker. Try NVDA, or BHP.AX for the ASX."
            return false
        }
        if slots.contains(where: { $0.symbol == symbol }) {
            message = "\(symbol) is already in a box."
            return false
        }
        checking.insert(id)
        defer { checking.remove(id) }
        do {
            let quote = try await Prices.quote(for: symbol)
            if slots.contains(where: { $0.symbol == symbol }) { return false }
            quotes[symbol] = quote
            slots[id] = Slot(id: id, symbol: symbol, name: quote.name)
            message = ""
            save()
            return true
        } catch {
            message = "Couldn't get a price for \(symbol). Check the code and your connection. ASX codes end in .AX."
            return false
        }
    }

    func dismissBells() {
        bells = []
        onChange()
    }

    func own(_ id: Int, _ purchases: [Holding]) {
        slots[id].own(purchases)
        save()
        Task { await refreshRates() }
    }

    func note(_ id: Int, _ text: String) {
        slots[id].note = text.isEmpty ? nil : String(text.prefix(2000))
        save()
    }

    func swap(_ from: Int, _ to: Int) {
        slots = Slot.swap(slots, from, to)
        save()
    }

    func setHome(_ currency: String) {
        guard currency != rates.home else { return }
        rates = Rates(home: currency)
        UserDefaults.standard.set(currency, forKey: "home")
        ratesFetched = .distantPast
        onChange()
        Task { await refreshRates() }
    }

    func setMove(_ percent: Double) {
        moves.percent = percent
        saveMoves()
        if percent > 0 { Notifier.shared.ask() }
    }
    private func saveMoves() {
        if let data = try? JSONEncoder().encode(moves) { UserDefaults.standard.set(data, forKey: "moves") }
    }

    /// Exchange rates for what's owned, at most every ten minutes.
    private func refreshRates() async {
        let needed = Set(slots.filter { $0.holding != nil }.compactMap { quotes[$0.symbol] }.map { Rates.parent($0.currency) })
            .subtracting([rates.home])
        let missing = needed.contains { rates.table[$0] == nil }
        guard !needed.isEmpty, missing || Date().timeIntervalSince(ratesFetched) > 600 else { return }
        let home = rates.home
        var failed = false
        for currency in needed.sorted() {
            if let rate = try? await Prices.rate(from: home, to: currency) {
                guard rates.home == home else { return }
                rates.table[currency] = rate
            } else { failed = true }
        }
        ratesFailed = failed
        if !failed { ratesFetched = Date() }
        onChange()
    }

    private func checkMove(_ index: Int, _ quote: Quote) {
        let slot = slots[index], now = Date()
        let market: Market = slot.symbol.hasSuffix(".AX") ? .asx : .us
        guard slot.holding != nil, market.hasOpenedToday(quote.sessions, now: now),
              moves.due(slot.symbol, change: quote.percent, day: market.day(now)) else { return }
        saveMoves()
        let text = "\(slot.symbol) is \(quote.percent > 0 ? "up" : "down") \(String(format: "%.1f", abs(quote.percent)))% today"
        ring("\(text), at \(Calculator.plain(quote.price)).")
        Notifier.shared.send(title: text, body: "Now \(Calculator.plain(quote.price)).")
    }

    private func ring(_ text: String) {
        bells.append(text)
        if bells.count > 6 { bells.removeFirst(bells.count - 6) }
    }

    // MARK: Opening with the Mac

    // Asking macOS is slow, so it's asked when the window opens or the setting changes, not on every redraw.
    @Published private(set) var opensAtLogin = false

    func checkLogin() {
        let on = SMAppService.mainApp.status == .enabled
        if on != opensAtLogin { opensAtLogin = on }
    }

    func toggleLogin() {
        checkLogin()
        defer { checkLogin() }
        do {
            if opensAtLogin { try SMAppService.mainApp.unregister(); message = ""; return }
            guard Bundle.main.bundlePath.contains("/Applications/") else {
                message = "Move Ticker Bar to your Applications folder first, then turn this on."
                return
            }
            try SMAppService.mainApp.register()
            message = ""
        } catch {
            message = "macOS wouldn't change that. Look in System Settings, General, Login Items."
        }
        if SMAppService.mainApp.status == .requiresApproval {
            message = "Turn on Ticker Bar in the Login Items window that just opened."
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    /// Returns a line to show when the alert can't be set.
    func addAlert(_ id: Int, level: Double) -> String? {
        guard let quote = quotes[slots[id].symbol], !quote.stale else { return "Wait for a fresh price, then try again." }
        guard let alert = PriceAlert.make(level: level, price: quote.price) else { return "It's at that price now." }
        var alerts = slots[id].alerts ?? []
        if alerts.contains(alert) { return "You already have that alert." }
        if alerts.count >= 5 { return "Five alerts is the most for one share." }
        alerts.append(alert)
        slots[id].alerts = alerts.sorted { $0.level > $1.level }
        save()
        Notifier.shared.ask()
        return nil
    }

    func removeAlert(_ id: Int, _ alert: PriceAlert) {
        slots[id].alerts?.removeAll { $0 == alert }
        save()
    }

    private func checkAlerts(_ index: Int, price: Double) {
        guard let alerts = slots[index].alerts, !alerts.isEmpty else { return }
        let result = PriceAlert.split(alerts, price: price)
        guard !result.reached.isEmpty else { return }
        // Each alert goes off once.
        slots[index].alerts = result.waiting
        let symbol = slots[index].symbol
        for alert in result.reached {
            let side = alert.above ? "rose to" : "fell to"
            let time = Date().formatted(date: .omitted, time: .shortened)
            ring("\(symbol) \(side) \(Calculator.plain(price)) at \(time). Your alert was \(Calculator.plain(alert.level)).")
            Notifier.shared.send(title: "\(symbol) \(side) \(Calculator.plain(price))", body: "Your alert was set at \(Calculator.plain(alert.level)).")
        }
        save()
    }

    /// Emptying a box also forgets its holding and alerts, so check first.
    func askToClear(_ id: Int) {
        let slot = slots[id]
        if slot.holding != nil || !(slot.alerts ?? []).isEmpty || slot.note != nil {
            let alert = NSAlert()
            alert.messageText = "Empty the \(slot.symbol) box?"
            alert.informativeText = "This also forgets what you own, your alerts and your note for it."
            alert.addButton(withTitle: "Empty")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        clear(id)
    }

    func clear(_ id: Int) {
        quotes[slots[id].symbol] = nil
        slots[id] = Slot(id: id)
        message = ""
        save()
    }

    func togglePin(_ id: Int) {
        if !slots[id].pinned && slots.filter({ $0.pinned }).count >= maxPinned {
            message = "The menu bar fits \(maxPinned). Turn off another star first."
            return
        }
        slots[id].pinned.toggle()
        message = ""
        save()
    }

    func refresh(everything: Bool = false) async {
        if refreshing { return }
        refreshing = true
        defer { refreshing = false }

        let now = Date()
        let due = slots.map { $0.symbol }.filter { symbol in
            if symbol.isEmpty { return false }
            guard !everything, let quote = quotes[symbol], !quote.stale, let sessions = quote.sessions else { return true }
            if sessions.phase(at: now.timeIntervalSince1970) != .closed { return true }
            // Yesterday's hours don't show that the market has opened today.
            let market: Market = symbol.hasSuffix(".AX") ? .asx : .us
            if let today = market.hours(on: now), today.contains(now.timeIntervalSince1970),
               sessions.regular.upperBound < today.lowerBound { return true }
            return now.timeIntervalSince(quote.fetched) > closedRefresh
        }
        var failed: [String] = []
        // Five at a time, to go easy on the price feed.
        for first in stride(from: 0, to: due.count, by: 5) {
            let batch = Array(due[first..<min(first + 5, due.count)])
            let results = await withTaskGroup(of: (String, Quote?).self) { group -> [(String, Quote?)] in
                for symbol in batch {
                    group.addTask { (symbol, try? await Prices.quote(for: symbol)) }
                }
                var found: [(String, Quote?)] = []
                for await result in group { found.append(result) }
                return found
            }
            // One redraw for the batch, instead of one for every share.
            var latest = quotes
            for (symbol, quote) in results {
                if let quote = quote { latest[symbol] = quote } else { latest[symbol]?.stale = true }
            }
            quotes = latest
            for (symbol, quote) in results {
                guard let index = slots.firstIndex(where: { $0.symbol == symbol }) else { continue }
                if let quote = quote {
                    if slots[index].name.isEmpty { slots[index].name = quote.name }
                    checkAlerts(index, price: quote.price)
                    checkMove(index, quote)
                } else {
                    failed.append(symbol)
                }
            }
        }
        if !failed.isEmpty {
            message = "Couldn't update \(failed.joined(separator: ", ")). Trying again shortly."
        } else if message.hasPrefix("Couldn't update") {
            message = ""
        }
        if failed.count < due.count {
            let sources = Set(quotes.values.map { $0.source }).sorted().joined(separator: ", ")
            updated = "\(sources), \(now.formatted(date: .omitted, time: .standard))"
        }
        await refreshRates()
        onChange()
    }

    var menuBarText: String {
        var parts = [stars]
        if showTotal && !Looks.hidden, let total = homeTotal {
            let mark = Money.mark(rates.home)
            parts.append((total.today < 0 ? "▼ " : "▲ ") + mark + abs(total.today).formatted(.number.precision(.fractionLength(0))))
        }
        return parts.filter { !$0.isEmpty }.joined(separator: "  ")
    }
    private var stars: String {
        slots.filter { $0.pinned }.compactMap { (slot: Slot) -> String? in
            guard let quote = quotes[slot.symbol] else { return nil }
            return "\(slot.symbol) \(String(format: "%.2f", quote.price))"
        }.joined(separator: "  ")
    }

    func marketText(_ market: Market, at now: Date) -> String {
        let asx = market == .asx
        let sessions = slots.map { $0.symbol }.filter { !$0.isEmpty && $0.hasSuffix(".AX") == asx }
            .compactMap { quotes[$0]?.sessions }.first
        return market.status(sessions, now: now) { date in
            let time = date.formatted(date: .omitted, time: .shortened)
            // Name the day when it isn't today.
            return Calendar.current.isDate(date, inSameDayAs: now) ? time
                : date.formatted(.dateTime.weekday(.abbreviated)) + " " + time
        }
    }

    /// Everything in the home currency. nil until every price and exchange rate is in.
    var homeTotal: Total? {
        let held = slots.filter { $0.holding != nil }
        guard !held.isEmpty, held.allSatisfy({ quotes[$0.symbol] != nil }) else { return nil }
        return rates.add(totals)
    }

    /// Holdings added up separately for each currency.
    var totals: [(currency: String, total: Total)] {
        var found: [String: Total] = [:]
        for slot in slots {
            guard let holding = slot.holding, let quote = quotes[slot.symbol] else { continue }
            found[quote.currency, default: Total()].add(holding, price: quote.price, change: quote.change)
        }
        return found.sorted { $0.key < $1.key }.map { (currency: $0.key, total: $0.value) }
    }
}

// MARK: - Percentage calculator

/// Change = (To - From) / |From| x 100. Type in To or Change and the other one follows.
@MainActor
final class Calculator: ObservableObject {
    @Published private(set) var from: String = ""
    @Published private(set) var to: String = ""
    @Published private(set) var percent: String = ""
    private var percentIsTyped = false

    // The "same text" checks matter: a text field can send its value again when it gains or
    // loses focus, and recalculating from a rounded number would nudge the other one.
    func setFrom(_ text: String) {
        if text == from { return }
        from = text
        if percentIsTyped { solveTo() } else { solvePercent() }
    }

    func setTo(_ text: String) {
        if text == to { return }
        to = text
        percentIsTyped = false
        solvePercent()
    }

    func setPercent(_ text: String) {
        if text == percent { return }
        percent = text
        percentIsTyped = true
        solveTo()
    }

    func clear() {
        from = ""
        to = ""
        percent = ""
        percentIsTyped = false
    }

    var difference: Double? {
        guard let start = Calculator.number(from), let end = Calculator.number(to) else { return nil }
        return end - start
    }

    private func solvePercent() {
        guard let start = Calculator.number(from), let end = Calculator.number(to), start != 0 else {
            percent = ""
            return
        }
        percent = String(format: "%.2f", (end - start) / abs(start) * 100)
    }

    private func solveTo() {
        guard let start = Calculator.number(from), let change = Calculator.number(percent) else {
            to = ""
            return
        }
        to = Calculator.plain(start + abs(start) * change / 100)
    }

    static func number(_ text: String) -> Double? {
        Double(text.filter { !", $%+".contains($0) })
    }

    static func plain(_ value: Double) -> String {
        String(format: abs(value) < 1 ? "%.4f" : "%.2f", value)
    }
}

// MARK: - The window

extension Color {
    init(_ shade: Shade) { self.init(red: shade.red, green: shade.green, blue: shade.blue) }
    static var ground: Color { Color(Looks.current.ground) }
    static var box: Color { Color(Looks.current.box) }
    static var edge: Color { Color(Looks.current.edge) }
    static var soft: Color { Color(Looks.current.soft) }
    static var accent: Color { Color(Looks.current.accent) }
    static let rise = Color(Skin.rise)
    static let fall = Color(Skin.fall)
}

struct Sparkline: View {
    let line: [Double]
    let previous: Double
    let color: Color

    var body: some View {
        GeometryReader { area in
            let low = min(line.min() ?? previous, previous)
            let high = max(line.max() ?? previous, previous)
            let span = high > low ? high - low : 1
            let height = area.size.height
            let width = area.size.width
            Path { path in
                let y = height * CGFloat(1 - (previous - low) / span)
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: width, y: y))
            }
            .stroke(Color.soft.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
            Path { path in
                guard line.count > 1 else { return }
                for (index, value) in line.enumerated() {
                    let point = CGPoint(x: width * CGFloat(index) / CGFloat(line.count - 1),
                                        y: height * CGFloat(1 - (value - low) / span))
                    if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
            }
            .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        }
    }
}

struct CalculatorBar: View {
    @ObservedObject var calculator: Calculator

    var body: some View {
        HStack(spacing: 10) {
            Text("% change").font(.system(size: 13, weight: .semibold))
            field("From", Binding(get: { calculator.from }, set: { calculator.setFrom($0) }))
            field("To", Binding(get: { calculator.to }, set: { calculator.setTo($0) }))
            field("Change %", Binding(get: { calculator.percent }, set: { calculator.setPercent($0) }))
            if let difference = calculator.difference {
                Text((difference >= 0 ? "▲ " : "▼ ") + String(format: abs(difference) < 1 ? "%+.4f" : "%+.2f", difference))
                    .font(.system(size: 14, weight: .medium)).monospacedDigit()
                    .foregroundColor(difference >= 0 ? .rise : .fall)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button("Clear") { calculator.clear() }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundColor(.soft)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.box))
    }

    private func field(_ label: String, _ value: Binding<String>) -> some View {
        HStack(spacing: 6) {
            Text(label).font(.system(size: 12)).foregroundColor(.soft).fixedSize()
            TextField("0", text: value)
                .textFieldStyle(.plain)
                .font(.system(size: 14)).monospacedDigit()
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .frame(minWidth: 60, maxWidth: 100)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.ground))
        }
    }
}

struct FilledBox: View {
    @ObservedObject var list: Watchlist
    let calculator: Calculator
    let slot: Slot
    let open: () -> Void

    var body: some View {
        let quote = list.quotes[slot.symbol]
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 8) {
                Text(slot.symbol).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                if !(slot.alerts ?? []).isEmpty {
                    Image(systemName: "bell.fill").font(.system(size: 10)).foregroundColor(.accent).help("Has a price alert")
                }
                Spacer(minLength: 0)
                // Only this handle drags. Making the whole box draggable slowed down every click on it.
                Image(systemName: "line.3.horizontal").font(.system(size: 11)).foregroundColor(.soft)
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
                    .draggable("ticker-box:\(slot.id)") { Text(slot.symbol).font(.system(size: 14, weight: .semibold)).padding(8) }
                    .help("Drag to move this box")
                Button { list.togglePin(slot.id) } label: {
                    Image(systemName: slot.pinned ? "star.fill" : "star")
                        .foregroundColor(slot.pinned ? .accent : .soft)
                }
                .help("Show \(slot.symbol) in the menu bar")
                Button { list.askToClear(slot.id) } label: {
                    Image(systemName: "xmark").foregroundColor(.soft)
                }
                .help("Empty this box")
            }
            .buttonStyle(.plain)
            Text(slot.name).font(.system(size: 11)).foregroundColor(.soft).lineLimit(1)
            if let quote = quote {
                Text(quote.price, format: .number.precision(.fractionLength(quote.price < 1 ? 4 : 2)))
                    .font(.system(size: 23, weight: .light)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .contentShape(Rectangle())
                    .onTapGesture { calculator.setFrom(Calculator.plain(quote.price)) }
                    .help("Click to use this as From in the calculator")
                Text((quote.change >= 0 ? "▲ " : "▼ ") + String(format: "%+.2f (%+.2f%%)", quote.change, quote.percent))
                    .font(.system(size: 12, weight: .medium)).monospacedDigit()
                    .foregroundColor(quote.change >= 0 ? .rise : .fall)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Sparkline(line: quote.line, previous: quote.previous, color: quote.change >= 0 ? .rise : .fall)
                    .frame(minHeight: 10)
                    .padding(.top, 3)
            } else {
                Text("–").font(.system(size: 23, weight: .light))
                Spacer(minLength: 0)
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.box))
        // Anywhere on the box opens it, apart from the price and the buttons.
        .contentShape(Rectangle())
        .onTapGesture { open() }
        .opacity(quote?.stale == true ? 0.55 : 1)
    }
}

final class Entry: ObservableObject {
    @Published var text = ""
}

struct EmptyBox: View {
    @ObservedObject var list: Watchlist
    let id: Int
    var focus: FocusState<Int?>.Binding
    @StateObject private var entry = Entry()

    init(list: Watchlist, id: Int, focus: FocusState<Int?>.Binding) {
        self.list = list
        self.id = id
        self.focus = focus
    }

    var body: some View {
        VStack(spacing: 4) {
            TextField("Ticker", text: $entry.text)
                .textFieldStyle(.plain)
                .multilineTextAlignment(.center)
                .font(.system(size: 15, weight: .medium))
                .focused(focus, equals: id)
                .disabled(list.checking.contains(id))
                .onSubmit { submit() }
            if list.checking.contains(id) {
                Text("Checking…").font(.system(size: 11)).foregroundColor(.soft)
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(Color.edge, style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
        )
        .contentShape(Rectangle())
        .onTapGesture { focus.wrappedValue = id }
    }

    private func submit() {
        let typed = entry.text
        Task { @MainActor in
            if await list.fill(id, with: typed) {
                entry.text = ""
                focus.wrappedValue = list.slots.first(where: { $0.symbol.isEmpty })?.id
            } else {
                focus.wrappedValue = id
            }
        }
    }
}

struct WatchlistView: View {
    @ObservedObject var list: Watchlist
    let calculator: Calculator
    @ObservedObject var looks: Looks
    @ObservedObject var pages: Pages
    let news: News
    @FocusState private var focus: Int?

    init(list: Watchlist, calculator: Calculator, looks: Looks, pages: Pages, news: News) {
        self.list = list
        self.calculator = calculator
        self.looks = looks
        self.pages = pages
        self.news = news
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if !list.bells.isEmpty { bells }
            if let id = pages.open, list.slots.indices.contains(id), !list.slots[id].symbol.isEmpty {
                DetailView(list: list, news: news, slot: list.slots[id]) { pages.open = nil }
                    .id(list.slots[id].symbol)
            } else {
                switch pages.page {
                case .shares:
                    boxes
                    CalculatorBar(calculator: calculator)
                case .holdings:
                    HoldingsView(list: list) { pages.open = $0 }
                case .news:
                    NewsView(list: list, news: news)
                }
            }
            HStack {
                Text(list.message.isEmpty ? hint : list.message)
                    .foregroundColor(list.message.isEmpty ? .soft : .fall)
                Spacer()
                Text(list.updated).foregroundColor(.soft)
            }
            .font(.system(size: 12))
            .lineLimit(1)
        }
        .padding(12)
        .frame(minWidth: 780, minHeight: 650)
        .foregroundColor(.white)
        .background(Color.ground)
        .preferredColorScheme(.dark)
        // Every colour is read again when the skin changes.
        .id("\(looks.skin.rawValue) \(looks.hidingAmounts)")
    }

    private var hint: String {
        pages.page == .shares && pages.open == nil
            ? "Type a ticker in an empty box and press Return. ASX codes end in .AX. Click a box for more, or drag its ☰ to move it." : ""
    }

    private var header: some View {
        HStack(spacing: 14) {
            Picker("Page", selection: Binding(get: { pages.page }, set: { pages.show($0) })) {
                ForEach(Pages.Page.allCases, id: \.self) { page in Text(page.rawValue).tag(page) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 230)
            Spacer(minLength: 0)
            TimelineView(.periodic(from: Date(timeIntervalSince1970: 0), by: 20)) { moment in
                HStack(spacing: 16) {
                    ForEach(Market.allCases, id: \.self) { market in
                        Text(list.marketText(market, at: moment.date)).fontWeight(.semibold).lineLimit(1)
                    }
                }
                .font(.system(size: 12))
            }
            Button {
                looks.hide(!looks.hidingAmounts)
                list.onChange()
            } label: { Image(systemName: looks.hidingAmounts ? "eye.slash" : "eye") }
            .buttonStyle(.plain)
            .help(looks.hidingAmounts ? "Show my amounts" : "Hide my amounts")
            OptionsMenu(list: list, looks: looks)
        }
    }

    private var bells: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "bell.fill").foregroundColor(.accent)
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(list.bells.enumerated()), id: \.offset) { bell in Text(bell.element) }
            }
            Spacer(minLength: 0)
            Button("Dismiss") { list.dismissBells() }.buttonStyle(.plain).foregroundColor(.soft)
        }
        .font(.system(size: 13, weight: .medium))
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.box))
    }

    private func drop(_ items: [String], on id: Int) -> Bool {
        guard let text = items.first, text.hasPrefix("ticker-box:"), let from = Int(text.dropFirst(11)) else { return false }
        list.swap(from, id)
        return true
    }

    private var boxes: some View {
        ForEach(0..<rows, id: \.self) { row in
            HStack(spacing: 8) {
                ForEach(0..<columns, id: \.self) { column in
                    let slot = list.slots[row * columns + column]
                    if slot.symbol.isEmpty {
                        EmptyBox(list: list, id: slot.id, focus: $focus)
                            .dropDestination(for: String.self) { items, _ in drop(items, on: slot.id) }
                    } else {
                        FilledBox(list: list, calculator: calculator, slot: slot) { pages.open = slot.id }
                            .dropDestination(for: String.self) { items, _ in drop(items, on: slot.id) }
                    }
                }
            }
        }
    }
}

// MARK: - The menu bar item

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let list = Watchlist()
    private let calculator = Calculator()
    private let looks = Looks()
    private let pages = Pages()
    private let news = News()
    private var item: NSStatusItem!
    private var window: NSWindow!
    private var loop: Task<Void, Never>?
    private var activity: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Opened by the Mac starting up: stay in the menu bar and leave the screen alone.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        buildMenu()
        buildWindow()

        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "chart.line.uptrend.xyaxis", accessibilityDescription: "Ticker Bar")
            button.imagePosition = .imageLeading
            button.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            button.target = self
            button.action = #selector(pressed)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        list.onChange = { [weak self] in
            guard let self = self else { return }
            let text = self.list.menuBarText
            self.item.button?.title = text.isEmpty ? "" : " " + text
            self.item.button?.image = NSImage(systemSymbolName: self.list.bells.isEmpty ? "chart.line.uptrend.xyaxis" : "bell.badge.fill",
                                              accessibilityDescription: self.list.bells.isEmpty ? "Ticker Bar" : "Ticker Bar, price alert")
        }

        // Keeps macOS from slowing the updates while the window is hidden. The Mac can still sleep.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                         reason: "Updating share prices")
        loop = Task { [list] in
            while !Task.isCancelled {
                await list.refresh()
                try? await Task.sleep(nanoseconds: UInt64(openRefresh * 1_000_000_000))
            }
        }
        // A moment for macOS to put the icon in the menu bar, so the window knows where to open.
        Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            if !atLogin { showWindow() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return true
    }

    // The red button hides the window and leaves the prices in the menu bar.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }

    private func buildWindow() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 790),
                          styleMask: [.titled, .closable, .resizable, .miniaturizable],
                          backing: .buffered, defer: false)
        window.title = "Ticker Bar"
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace]   // opens on the desktop you're using
        window.delegate = self
        window.contentView = NSHostingView(rootView: WatchlistView(list: list, calculator: calculator, looks: looks, pages: pages, news: news))
        window.center()
        window.setFrameAutosaveName("TickerBar")
    }

    // Not visible in a menu bar app, but it makes copy, paste and Command-Q work.
    private func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Ticker Bar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    @objc private func pressed() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            menu.addItem(withTitle: "Show prices", action: #selector(showWindow), keyEquivalent: "").target = self
            menu.addItem(withTitle: "Refresh now", action: #selector(refreshNow), keyEquivalent: "").target = self
            menu.addItem(.separator())
            let total = menu.addItem(withTitle: "Show today's total here", action: #selector(toggleTotal), keyEquivalent: "")
            total.target = self
            total.state = list.showTotal ? .on : .off
            let hide = menu.addItem(withTitle: "Hide my amounts", action: #selector(toggleHidden), keyEquivalent: "")
            hide.target = self
            hide.state = looks.hidingAmounts ? .on : .off
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit Ticker Bar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
            item.menu = menu
            item.button?.performClick(nil)
            item.menu = nil
        } else if window.isVisible && window.isOnActiveSpace && window.occlusionState.contains(.visible) {
            // On screen, even if another app is in front: hide it. If it's fully covered, bring it up instead.
            window.orderOut(nil)
        } else {
            showWindow()
        }
    }

    @objc private func showWindow() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        list.checkLogin()
        placeUnderIcon()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// Hangs the window just below the menu bar icon, kept inside the screen.
    private func placeUnderIcon() {
        guard let iconWindow = item.button?.window,
              let screen = iconWindow.screen ?? NSScreen.main else { return }
        let icon = iconWindow.frame
        let area = screen.visibleFrame
        var frame = window.frame
        frame.size.width = min(frame.width, area.width)
        frame.size.height = min(frame.height, area.height - 4)
        let left = icon.midX - frame.width / 2
        frame.origin.x = max(area.minX, min(left, area.maxX - frame.width))
        frame.origin.y = area.maxY - frame.height - 4
        window.setFrame(frame, display: true)
    }

    @objc private func toggleTotal() { list.showTotal.toggle() }

    @objc private func toggleHidden() {
        looks.hide(!looks.hidingAmounts)
        list.onChange()
    }

    @objc private func refreshNow() {
        Task { await list.refresh(everything: true) }
    }
}

@main
enum TickerBarApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)       // shows in the Dock (and the menu bar); click the Dock icon to bring up the prices
        withExtendedLifetime(delegate) { app.run() }
    }
}
