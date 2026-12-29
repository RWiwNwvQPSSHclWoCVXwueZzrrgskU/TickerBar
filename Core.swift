// The rules behind holdings, alerts, market hours and news. No windows in here, so SelfTest can check it all.

import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

// MARK: - A box

struct Slot: Codable, Identifiable, Equatable {
    var id: Int
    var symbol: String = ""
    var name: String = ""
    var pinned: Bool = false
    var holding: Holding?            // everything owned, at its average price
    var alerts: [PriceAlert]?
    var lots: [Holding]?             // each purchase. Before 1.5 there was only the total.
    var note: String?

    var purchases: [Holding] { lots ?? holding.map { [$0] } ?? [] }

    mutating func own(_ purchases: [Holding]) {
        lots = purchases.isEmpty ? nil : purchases
        holding = Holding.combine(purchases)
    }

    /// Accepts NVDA, BHP.AX, ASX:BHP, NASDAQ:NVDA or NYSE:IBM.
    static func clean(_ text: String) -> String? {
        var symbol = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if symbol.hasPrefix("ASX:") { symbol = String(symbol.dropFirst(4)) + ".AX" }
        for prefix in ["NASDAQ:", "NYSE:"] where symbol.hasPrefix(prefix) {
            symbol = String(symbol.dropFirst(prefix.count))
        }
        let pattern = "^[A-Z0-9]{1,6}([.-][A-Z0-9]{1,3})?$"
        return symbol.range(of: pattern, options: .regularExpression) == nil ? nil : symbol
    }

    /// Swaps what two boxes hold. The boxes keep their own numbers.
    static func swap(_ slots: [Slot], _ from: Int, _ to: Int) -> [Slot] {
        guard from != to, slots.indices.contains(from), slots.indices.contains(to) else { return slots }
        var next = slots
        next[from] = slots[to]
        next[to] = slots[from]
        next[from].id = from
        next[to].id = to
        return next
    }
}

// MARK: - Holdings and alerts

struct Holding: Codable, Equatable {
    var shares: Double
    var paid: Double                 // average price paid for one share

    func value(at price: Double) -> Double { shares * price }
    func gain(at price: Double) -> Double { shares * (price - paid) }
    func gainPercent(at price: Double) -> Double { paid == 0 ? 0 : (price - paid) / paid * 100 }

    /// Several purchases as one, at the average price for each share.
    static func combine(_ purchases: [Holding]) -> Holding? {
        let shares = purchases.reduce(0) { $0 + $1.shares }
        guard shares > 0 else { return nil }
        return Holding(shares: shares, paid: purchases.reduce(0) { $0 + $1.shares * $1.paid } / shares)
    }
}

struct PriceAlert: Codable, Equatable {
    var level: Double
    var above: Bool                  // true: tell me at or over the level. false: at or under it.

    /// The side is worked out from today's price. nil when the price is already there.
    static func make(level: Double, price: Double) -> PriceAlert? {
        guard level.isFinite, level > 0, level != price else { return nil }
        return PriceAlert(level: level, above: level > price)
    }
    func reached(by price: Double) -> Bool { above ? price >= level : price <= level }

    static func split(_ alerts: [PriceAlert], price: Double) -> (reached: [PriceAlert], waiting: [PriceAlert]) {
        (alerts.filter { $0.reached(by: price) }, alerts.filter { !$0.reached(by: price) })
    }
}

/// What a group of holdings in one currency adds up to.
struct Total: Equatable {
    var value = 0.0
    var cost = 0.0
    var today = 0.0
    var gain: Double { value - cost }
    var gainPercent: Double { cost == 0 ? 0 : gain / cost * 100 }
    var todayPercent: Double { value - today == 0 ? 0 : today / (value - today) * 100 }

    mutating func add(_ holding: Holding, price: Double, change: Double) {
        value += holding.value(at: price)
        cost += holding.shares * holding.paid
        today += holding.shares * change
    }
    mutating func add(_ other: Total, times rate: Double) {
        value += other.value * rate
        cost += other.cost * rate
        today += other.today * rate
    }
}

/// Exchange rates, kept as how much of each currency one unit of the home currency buys.
struct Rates: Equatable {
    static let homes = ["AUD", "USD", "NZD", "GBP", "EUR", "CAD"]
    var home: String
    var table: [String: Double] = [:]

    /// The currency to look up. London prices come in pence.
    static func parent(_ currency: String) -> String { currency == "GBp" ? "GBP" : currency }

    func toHome(_ currency: String) -> Double? {
        let parent = Rates.parent(currency), part = currency == parent ? 1.0 : 0.01
        if parent == home { return part }
        guard let rate = table[parent], rate.isFinite, rate > 0 else { return nil }
        return part / rate
    }
    /// nil when a rate is missing, because a total with a piece left out would mislead.
    func add(_ totals: [(currency: String, total: Total)]) -> Total? {
        var all = Total()
        for group in totals {
            guard let rate = toHome(group.currency) else { return nil }
            all.add(group.total, times: rate)
        }
        return all
    }
}

/// Speaks up once a day for each share that makes a big move, and once more if it swings the other way.
struct MoveWatch: Codable, Equatable {
    static let choices: [Double] = [0, 3, 5, 10]
    var percent: Double = 0          // 0 is off
    var told: [String: String] = [:]

    mutating func due(_ symbol: String, change: Double, day: String) -> Bool {
        guard percent > 0, change.isFinite, abs(change) >= percent else { return false }
        let key = symbol + (change > 0 ? "+" : "-")
        if told[key] == day { return false }
        told = told.filter { $0.value >= day || $0.key.hasPrefix(symbol) }
        told[key] = day
        return true
    }
}

enum YearRange {
    /// Where a price sits between the year's low and high, from 0 to 1.
    static func place(_ price: Double, low: Double, high: Double) -> Double? {
        guard low.isFinite, high.isFinite, price.isFinite, high > low, low > 0 else { return nil }
        return min(1, max(0, (price - low) / (high - low)))
    }
}

enum Typed {
    /// A number above zero, however it was typed: "1,200", "$12.50" or " 3 ".
    static func positive(_ text: String) -> Double? {
        let digits = text.filter { !", $".contains($0) }
        guard !digits.isEmpty, digits.allSatisfy({ "0123456789.".contains($0) }),
              let value = Double(digits), value.isFinite, value > 0 else { return nil }
        return value
    }
    static func plain(_ value: Double) -> String {
        let text = String(format: "%.6f", value)
        var trimmed = text
        while trimmed.hasSuffix("0") { trimmed.removeLast() }
        if trimmed.hasSuffix(".") { trimmed.removeLast() }
        return trimmed
    }
}

// MARK: - Market hours

enum Market: CaseIterable {
    case us, asx

    var label: String { self == .us ? "US" : "ASX" }
    var zone: TimeZone { TimeZone(identifier: self == .us ? "America/New_York" : "Australia/Sydney") ?? .current }
    private var openTime: (Int, Int) { self == .us ? (9, 30) : (10, 0) }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    /// Opening and closing time on the day that holds `date`, or nil on a weekend or holiday.
    func hours(on date: Date) -> ClosedRange<Double>? {
        let calendar = self.calendar
        let day = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
        guard let year = day.year, let month = day.month, let number = day.day, let weekday = day.weekday,
              weekday != 1, weekday != 7, !holidays(year).contains(month * 100 + number),
              let open = calendar.date(bySettingHour: openTime.0, minute: openTime.1, second: 0, of: date),
              let close = calendar.date(bySettingHour: 16, minute: 0, second: 0, of: date) else { return nil }
        return open.timeIntervalSince1970...close.timeIntervalSince1970
    }

    /// The market's own date, such as "2026-12-29".
    func day(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
    /// Whether today's change is real yet. Before the open, a feed can still be showing yesterday's.
    func hasOpenedToday(_ sessions: Sessions?, now: Date) -> Bool {
        let time = now.timeIntervalSince1970
        if let sessions = sessions {
            guard day(Date(timeIntervalSince1970: sessions.regular.lowerBound)) == day(now) else { return false }
            return time >= sessions.regular.lowerBound
        }
        guard let today = hours(on: now) else { return false }
        return time >= today.lowerBound
    }

    func nextOpen(after now: Date) -> Date? {
        for ahead in 0..<12 {
            guard let day = calendar.date(byAdding: .day, value: ahead, to: now) else { continue }
            if let hours = hours(on: day), hours.lowerBound > now.timeIntervalSince1970 {
                return Date(timeIntervalSince1970: hours.lowerBound)
            }
        }
        return nil
    }

    /// Whole-day closures, as month * 100 + day, worked out from the usual rules. One-off closures aren't known here.
    func holidays(_ year: Int) -> Set<Int> {
        let calendar = self.calendar
        func weekday(_ month: Int, _ day: Int) -> Int {
            calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)).map { calendar.component(.weekday, from: $0) } ?? 0
        }
        // 2 is Monday. The nth of that weekday in a month.
        func nth(_ n: Int, _ wanted: Int, _ month: Int) -> Int {
            month * 100 + 1 + (wanted - weekday(month, 1) + 7) % 7 + (n - 1) * 7
        }
        func easter(_ offset: Int) -> Int {
            let a = year % 19, b = year / 100, c = year % 100
            let h = (19 * a + b - b / 4 - (b - (b + 8) / 25 + 1) / 3 + 15) % 30
            let l = (32 + 2 * (b % 4) + 2 * (c / 4) - h - c % 4) % 7
            let m = (a + 11 * h + 22 * l) / 451
            let total = h + l - 7 * m + 114
            guard let sunday = calendar.date(from: DateComponents(year: year, month: total / 31, day: total % 31 + 1, hour: 12)),
                  let day = calendar.date(byAdding: .day, value: offset, to: sunday) else { return 0 }
            return calendar.component(.month, from: day) * 100 + calendar.component(.day, from: day)
        }
        switch self {
        case .us:
            // On a Saturday it moves to Friday, on a Sunday to Monday.
            func near(_ month: Int, _ day: Int) -> Int {
                let on = weekday(month, day)
                return month * 100 + day + (on == 7 ? -1 : (on == 1 ? 1 : 0))
            }
            let lastMonday = nth(5, 2, 5) <= 531 ? nth(5, 2, 5) : nth(4, 2, 5)
            // New Year's Day on a Saturday isn't moved into the old year.
            let newYear = weekday(1, 1) == 7 ? 101 : near(1, 1)
            return [newYear, nth(3, 2, 1), nth(3, 2, 2), easter(-2), lastMonday,
                    near(6, 19), near(7, 4), nth(1, 2, 9), nth(4, 5, 11), near(12, 25)]
        case .asx:
            func later(_ month: Int, _ day: Int) -> Int {
                let on = weekday(month, day)
                return month * 100 + day + (on == 7 ? 2 : (on == 1 ? 1 : 0))
            }
            // Christmas and Boxing Day take the next two weekdays when they land on a weekend.
            let christmas = weekday(12, 25)
            let end: [Int] = christmas == 7 ? [1227, 1228] : (christmas == 1 ? [1226, 1227] : (christmas == 6 ? [1225, 1228] : [1225, 1226]))
            return Set([later(1, 1), later(1, 26), easter(-2), easter(1), 425, nth(2, 2, 6)] + end)
        }
    }

    /// "8h 47m", "2d 3h" or "5m".
    static func span(_ seconds: Double) -> String {
        let minutes = max(1, Int((seconds / 60).rounded(.up)))
        if minutes >= 1440 { return "\(minutes / 1440)d \(minutes % 1440 / 60)h" }
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }

    /// The line at the top of the window. The price feed's own hours win when they are about today,
    /// because they know about early closes.
    func status(_ sessions: Sessions?, now: Date, clock: (Date) -> String) -> String {
        let time = now.timeIntervalSince1970
        let calendar = self.calendar
        let feed = sessions.flatMap { found -> Sessions? in
            let start = Date(timeIntervalSince1970: found.regular.lowerBound)
            return calendar.isDate(start, inSameDayAs: now) || start > now ? found : nil
        }
        if let feed = feed {
            switch feed.phase(at: time) {
            case .open: return open(until: feed.regular.upperBound, time, clock)
            case .pre: return "\(label) pre-market, " + opens(at: feed.regular.lowerBound, time, clock)
            case .post: return "\(label) after hours" + next(now, clock)
            case .closed:
                if time < feed.regular.lowerBound { return "\(label) " + opens(at: feed.regular.lowerBound, time, clock) }
                return "\(label) closed" + next(now, clock)
            }
        }
        if let today = hours(on: now), today.contains(time) { return open(until: today.upperBound, time, clock) }
        return "\(label) closed" + next(now, clock)
    }
    private func open(until end: Double, _ now: Double, _ clock: (Date) -> String) -> String {
        "\(label) open, closes in \(Market.span(end - now)) (\(clock(Date(timeIntervalSince1970: end))))"
    }
    private func opens(at start: Double, _ now: Double, _ clock: (Date) -> String) -> String {
        "opens in \(Market.span(start - now)) (\(clock(Date(timeIntervalSince1970: start))))"
    }
    private func next(_ now: Date, _ clock: (Date) -> String) -> String {
        guard let start = nextOpen(after: now) else { return "" }
        return ", " + opens(at: start.timeIntervalSince1970, now.timeIntervalSince1970, clock)
    }
}

struct Sessions {
    var pre: ClosedRange<Double>?
    var regular: ClosedRange<Double>
    var post: ClosedRange<Double>?

    enum Phase { case pre, open, post, closed }

    func phase(at now: Double) -> Phase {
        if regular.contains(now) { return .open }
        if let pre = pre, pre.contains(now) { return .pre }
        if let post = post, post.contains(now) { return .post }
        return .closed
    }
}

// MARK: - News

struct Headline: Identifiable, Equatable {
    let title: String
    let link: URL
    let date: Date?
    var id: String { link.absoluteString }

    /// "5m ago", "3h ago" or "2d ago".
    func age(at now: Date) -> String {
        guard let date = date else { return "" }
        let minutes = Int(now.timeIntervalSince(date) / 60)
        if minutes < 1 { return "just now" }
        if minutes < 60 { return "\(minutes)m ago" }
        return minutes < 1440 ? "\(minutes / 60)h ago" : "\(minutes / 1440)d ago"
    }

    /// Newest first, with the same story listed once.
    static func merge(_ lists: [[Headline]], most: Int) -> [Headline] {
        var seen = Set<String>()
        let all = lists.flatMap { $0 }.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        return Array(all.filter { seen.insert($0.id).inserted && seen.insert("title:" + $0.title.lowercased()).inserted }.prefix(most))
    }
}

/// Reads the titles, links and dates out of an RSS feed.
final class FeedReader: NSObject, XMLParserDelegate {
    private var found: [Headline] = []
    private var inItem = false
    private var element = ""
    private var title = "", link = "", date = ""

    static func read(_ data: Data) -> [Headline] {
        let reader = FeedReader()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        _ = parser.parse()
        return reader.found
    }

    private static let dates: [DateFormatter] = ["EEE, dd MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm:ss zzz", "yyyy-MM-dd'T'HH:mm:ssZ"].map { format in
        let reader = DateFormatter()
        reader.locale = Locale(identifier: "en_US_POSIX")
        reader.dateFormat = format
        return reader
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        if name == "item" { inItem = true; title = ""; link = ""; date = "" }
        element = name
    }
    func parser(_ parser: XMLParser, foundCharacters text: String) { add(text) }
    func parser(_ parser: XMLParser, foundCDATA data: Data) { add(String(data: data, encoding: .utf8) ?? "") }
    private func add(_ text: String) {
        guard inItem else { return }
        switch element {
        case "title": title += text
        case "link": link += text
        case "pubDate": date += text
        default: break
        }
    }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        element = ""
        guard name == "item" else { return }
        inItem = false
        let words = title.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let when = date.trimmingCharacters(in: .whitespacesAndNewlines)
        // Only ordinary secure web links are ever opened.
        guard !words.isEmpty, let url = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "https", url.host != nil else { return }
        found.append(Headline(title: words, link: url, date: FeedReader.dates.lazy.compactMap { $0.date(from: when) }.first))
    }
}

// MARK: - Bigger charts

enum ChartRange: String, CaseIterable {
    case day = "1D", week = "5D", month = "1M", half = "6M", year = "1Y", five = "5Y"

    var query: String {
        switch self {
        case .day: return "interval=5m&range=1d&includePrePost=true"
        case .week: return "interval=30m&range=5d"
        case .month: return "interval=1d&range=1mo"
        case .half: return "interval=1d&range=6mo"
        case .year: return "interval=1d&range=1y"
        case .five: return "interval=1wk&range=5y"
        }
    }
    var showsTime: Bool { self == .day || self == .week }
}

struct Point: Equatable {
    let time: Double
    let price: Double

    static func join(_ times: [Double], _ prices: [Double?]) -> [Point] {
        zip(times, prices).compactMap { time, price in
            guard let price = price, price.isFinite else { return nil }
            return Point(time: time, price: price)
        }
    }
}

/// Two shares as percentages from the same starting moment, so different prices can share a chart.
enum Compare {
    static func lines(_ a: [Point], _ b: [Point]) -> (a: [Point], b: [Point])? {
        guard let firstA = a.first, let firstB = b.first else { return nil }
        // Two markets never open at the same moment, so allow a few days of slack.
        let start = max(firstA.time, firstB.time)
        func rebase(_ points: [Point]) -> [Point]? {
            let kept = points.filter { $0.time >= start }
            let before = points.last { $0.time < start }
            guard let base = (before ?? kept.first)?.price, base > 0, kept.count > 1 else { return nil }
            return kept.map { Point(time: $0.time, price: ($0.price - base) / base * 100) }
        }
        guard let x = rebase(a), let y = rebase(b) else { return nil }
        return (x, y)
    }
    static func nearest(_ points: [Point], to time: Double) -> Point? {
        points.min { abs($0.time - time) < abs($1.time - time) }
    }
}

// MARK: - Skins

struct Shade: Equatable {
    let red, green, blue: Double
    init(_ red: Double, _ green: Double, _ blue: Double) { self.red = red; self.green = green; self.blue = blue }
    var luminance: Double {
        func line(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * line(red) + 0.7152 * line(green) + 0.0722 * line(blue)
    }
    func contrast(with other: Shade) -> Double {
        let high = max(luminance, other.luminance), low = min(luminance, other.luminance)
        return (high + 0.05) / (low + 0.05)
    }
}

enum Skin: String, CaseIterable {
    case plum = "Plum", black = "Black", mizzle = "Mizzle", sunset = "Sunset", neon = "Neon", ocean = "Ocean"

    static let rise = Shade(0.50, 0.88, 0.69)
    static let fall = Shade(1.00, 0.56, 0.64)

    var ground: Shade {
        switch self {
        case .plum: return Shade(0.10, 0.06, 0.12)
        case .black: return Shade(0, 0, 0)
        case .mizzle: return Shade(0.04, 0.05, 0.08)
        case .sunset: return Shade(0.17, 0.06, 0.09)
        case .neon: return Shade(0.09, 0.02, 0.18)
        case .ocean: return Shade(0.01, 0.10, 0.14)
        }
    }
    var box: Shade {
        switch self {
        case .plum: return Shade(0.16, 0.10, 0.19)
        case .black: return Shade(0.09, 0.09, 0.10)
        case .mizzle: return Shade(0.09, 0.11, 0.15)
        case .sunset: return Shade(0.26, 0.10, 0.13)
        case .neon: return Shade(0.16, 0.05, 0.28)
        case .ocean: return Shade(0.03, 0.17, 0.22)
        }
    }
    var edge: Shade {
        switch self {
        case .plum: return Shade(0.31, 0.23, 0.36)
        case .black: return Shade(0.27, 0.27, 0.29)
        case .mizzle: return Shade(0.22, 0.28, 0.38)
        case .sunset: return Shade(0.46, 0.24, 0.25)
        case .neon: return Shade(0.36, 0.19, 0.54)
        case .ocean: return Shade(0.13, 0.36, 0.42)
        }
    }
    var soft: Shade {
        switch self {
        case .plum: return Shade(0.73, 0.65, 0.80)
        case .black: return Shade(0.68, 0.68, 0.71)
        case .mizzle: return Shade(0.64, 0.71, 0.82)
        case .sunset: return Shade(0.87, 0.70, 0.68)
        case .neon: return Shade(0.76, 0.66, 0.92)
        case .ocean: return Shade(0.62, 0.79, 0.82)
        }
    }
    var accent: Shade {
        switch self {
        case .plum: return Shade(1.00, 0.56, 0.64)
        case .black: return Shade(0.95, 0.95, 0.97)
        case .mizzle: return Shade(0.24, 0.65, 1)
        case .sunset: return Shade(1, 0.58, 0.36)
        case .neon: return Shade(1, 0.38, 0.84)
        case .ocean: return Shade(0.28, 0.87, 0.80)
        }
    }
}
