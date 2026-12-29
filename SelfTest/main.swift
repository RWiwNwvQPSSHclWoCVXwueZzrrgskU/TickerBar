import Foundation

var passed = 0
func check(_ ok: Bool, _ name: String) {
    if !ok { print("FAIL  \(name)"); exit(1) }
    passed += 1
}
func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.0001 }

// Holdings
let held = Holding(shares: 10, paid: 100)
check(held.value(at: 120) == 1200 && held.gain(at: 120) == 200 && near(held.gainPercent(at: 120), 20), "Gain")
check(held.gain(at: 90) == -100 && near(held.gainPercent(at: 90), -10), "Loss")
var total = Total()
total.add(held, price: 120, change: 2)
total.add(Holding(shares: 5, paid: 50), price: 40, change: -1)
check(total.value == 1400 && total.cost == 1250 && total.gain == 150 && total.gainPercent == 12 && total.today == 15, "Totals")
check(near(total.todayPercent, 15.0 / 1385 * 100) && Total().gainPercent == 0 && Total().todayPercent == 0, "Today's percentage")

// Typing
check(Typed.positive("1,200") == 1200 && Typed.positive(" $12.50 ") == 12.5 && Typed.positive(".5") == 0.5, "Read numbers")
for bad in ["", "0", "-5", "abc", "1.2.3", "nan", "inf", "1e9", "."] { check(Typed.positive(bad) == nil, "Refuse \(bad)") }
check(Typed.plain(10) == "10" && Typed.plain(12.5) == "12.5" && Typed.plain(0.125) == "0.125" && Typed.plain(100) == "100", "Show numbers")

// Alerts
let up = PriceAlert.make(level: 200, price: 150), down = PriceAlert.make(level: 100, price: 150)
check(up?.above == true && down?.above == false && PriceAlert.make(level: 150, price: 150) == nil && PriceAlert.make(level: 0, price: 1) == nil, "Side is worked out")
if let up = up, let down = down {
    check(!up.reached(by: 199.99) && up.reached(by: 200) && up.reached(by: 210), "Rises to")
    check(!down.reached(by: 100.01) && down.reached(by: 100) && down.reached(by: 90), "Falls to")
    let result = PriceAlert.split([up, down], price: 205)
    check(result.reached == [up] && result.waiting == [down], "Only the reached alert goes off")
}

// Saved by 1.3 and 1.4
let old3 = Data(#"[{"id":3,"symbol":"BHP.AX","name":"BHP","pinned":true}]"#.utf8)
let old4 = Data(#"[{"id":1,"symbol":"NVDA","name":"NVIDIA","pinned":false,"holding":{"shares":10,"paid":100},"alerts":[{"level":200,"above":true}]}]"#.utf8)
let three3 = (try? JSONDecoder().decode([Slot].self, from: old3))?.first
check(three3?.symbol == "BHP.AX" && three3?.holding == nil && three3?.purchases.isEmpty == true, "Watchlists from 1.3 still open")
var four = (try? JSONDecoder().decode([Slot].self, from: old4))?.first ?? Slot(id: 0)
check(four.holding == held && four.purchases == [held] && four.alerts?.count == 1, "Holdings and alerts from 1.4 still open")

// Several purchases
four.own(four.purchases + [Holding(shares: 30, paid: 200)])
check(four.holding == Holding(shares: 40, paid: 175) && four.lots?.count == 2, "Average price")
four.own([])
check(four.holding == nil && four.lots == nil && Holding.combine([]) == nil, "Nothing owned")

// Moving boxes
var boxes = (0..<4).map { Slot(id: $0) }
boxes[0].symbol = "A"; boxes[1].symbol = "B"; boxes[1].note = "hello"
let moved = Slot.swap(boxes, 1, 0)
check(moved.map { $0.symbol } == ["B", "A", "", ""] && moved.map { $0.id } == [0, 1, 2, 3] && moved[0].note == "hello", "Swap two boxes")
check(Slot.swap(boxes, 1, 3).map { $0.symbol } == ["A", "", "", "B"] && Slot.swap(boxes, 1, 9) == boxes && Slot.swap(boxes, 2, 2) == boxes, "Move to an empty box")

// One total
var rates = Rates(home: "AUD", table: ["USD": 0.5, "GBP": 0.4])
var us = Total(); us.add(held, price: 120, change: 2)
let both: [(currency: String, total: Total)] = [("AUD", us), ("USD", us)]
check(rates.add(both)?.value == 3600 && rates.add(both)?.gain == 600 && rates.add(both)?.today == 60, "Convert and add")
check(near(rates.toHome("GBp") ?? 0, 0.025) && near(rates.toHome("GBP") ?? 0, 2.5) && rates.toHome("AUD") == 1, "Pence and pounds")
rates.table = [:]
check(rates.add(both) == nil && rates.add([("AUD", us)])?.value == 1200, "No total when a rate is missing")

// Big moves
var moves = MoveWatch()
check(!moves.due("A", change: 50, day: "2026-12-29"), "Off to begin with")
moves.percent = 5
check(!moves.due("A", change: 4.99, day: "2026-12-29") && moves.due("A", change: 5, day: "2026-12-29") && !moves.due("A", change: 8, day: "2026-12-29"), "Once a day")
check(moves.due("A", change: -6, day: "2026-12-29") && moves.due("B", change: -6, day: "2026-12-29") && moves.due("A", change: 7, day: "2026-12-30"), "Other way, other share, next day")

// 52 weeks
check(YearRange.place(15, low: 10, high: 20) == 0.5 && YearRange.place(25, low: 10, high: 20) == 1 && YearRange.place(5, low: 10, high: 20) == 0 && YearRange.place(5, low: 5, high: 5) == nil, "Place in the year")

// Comparing
let left = (0..<5).map { Point(time: Double($0) * 10, price: 100 + Double($0) * 10) }
let right = (1..<5).map { Point(time: Double($0) * 10 + 5, price: 50) }
if let pair = Compare.lines(left, right) {
    check(pair.b.allSatisfy { $0.price == 0 } && pair.a.count == 3 && near(pair.a[0].price, 10.0 / 110 * 1000 / 10), "Both start from the same moment")
    check(Compare.nearest(pair.a, to: 29)?.time == 30, "Nearest point")
} else { check(false, "Lines can be compared") }
check(Compare.lines(left, []) == nil && Compare.lines(left, [Point(time: 900, price: 5), Point(time: 901, price: 6)]) == nil, "Nothing in common")

// Market hours
func moment(_ text: String, _ zone: String) -> Date {
    let reader = DateFormatter()
    reader.locale = Locale(identifier: "en_US_POSIX")
    reader.timeZone = TimeZone(identifier: zone)
    reader.dateFormat = "yyyy-MM-dd HH:mm"
    guard let date = reader.date(from: text) else { fatalError(text) }
    return date
}
let ny = "America/New_York", sydney = "Australia/Sydney", melbourne = "Australia/Melbourne"
let clock: (Date) -> String = { date in
    let writer = DateFormatter()
    writer.locale = Locale(identifier: "en_US_POSIX")
    writer.timeZone = TimeZone(identifier: melbourne)
    writer.dateFormat = "EEE HH:mm"
    return writer.string(from: date)
}
check(Market.us.status(nil, now: moment("2026-12-29 14:46", melbourne), clock: clock) == "US closed, opens in 10h 44m (Wed 01:30)", "US opening from Melbourne")
check(Market.asx.status(nil, now: moment("2026-12-29 14:46", melbourne), clock: clock) == "ASX open, closes in 1h 14m (Tue 16:00)", "ASX open")
check(Market.us.status(nil, now: moment("2026-12-31 17:00", ny), clock: clock).contains("opens in 3d 16h"), "Over New Year and a weekend")
check(Market.asx.status(nil, now: moment("2026-12-31 17:00", sydney), clock: clock).contains("(Mon 10:00)"), "ASX over New Year")
check(Market.us.nextOpen(after: moment("2027-03-12 17:00", ny)) == moment("2027-03-15 09:30", ny), "Over the US clock change")
check(Market.us.holidays(2026) == [101, 119, 216, 403, 525, 619, 703, 907, 1126, 1225], "US holidays 2026")
check(Market.us.holidays(2027) == [101, 118, 215, 326, 531, 618, 705, 906, 1125, 1224], "US holidays 2027")
check(Market.us.holidays(2028).contains(101) && !Market.us.holidays(2027).contains(1231), "New Year on a Saturday isn't moved back")
check(Market.asx.holidays(2026) == [101, 126, 403, 406, 425, 608, 1225, 1228], "ASX holidays 2026")
check(Market.asx.holidays(2027).isSuperset(of: [101, 126, 326, 329, 614, 1227, 1228]), "ASX holidays 2027")
// The feed's hours win when they're about today, such as an early close.
func hours(_ from: String, _ to: String) -> ClosedRange<Double> { moment(from, ny).timeIntervalSince1970...moment(to, ny).timeIntervalSince1970 }
let early = Sessions(pre: hours("2026-12-24 04:00", "2026-12-24 09:30"), regular: hours("2026-12-24 09:30", "2026-12-24 13:00"), post: hours("2026-12-24 13:00", "2026-12-24 17:00"))
check(Market.us.status(early, now: moment("2026-12-24 12:00", ny), clock: clock).hasPrefix("US open, closes in 1h 0m"), "Early close")
check(Market.us.status(early, now: moment("2026-12-24 08:45", ny), clock: clock).hasPrefix("US pre-market, opens in 45m"), "Pre-market")
check(Market.us.status(early, now: moment("2026-12-24 14:00", ny), clock: clock).hasPrefix("US after hours, opens in 3d"), "After hours")
check(Market.us.status(early, now: moment("2026-12-28 10:00", ny), clock: clock).hasPrefix("US open"), "Last week's hours are ignored")
check(!Market.us.hasOpenedToday(early, now: moment("2026-12-24 08:45", ny)) && Market.us.hasOpenedToday(early, now: moment("2026-12-24 15:00", ny)) && !Market.us.hasOpenedToday(early, now: moment("2026-12-28 10:00", ny)), "Only today's moves count")
check(Market.us.day(moment("2026-12-30 08:00", melbourne)) == "2026-12-29", "The market's own date")
check(Market.span(30) == "1m" && Market.span(3600) == "1h 0m" && Market.span(90000) == "1d 1h", "Time spans")

// News
let feed = """
<?xml version="1.0" encoding="UTF-8"?><rss version="2.0"><channel><title>Yahoo! Finance: NVDA News</title><link>https://finance.yahoo.com</link>
<item><title>Nvidia and Micron hold the S&amp;P 500's fate</title><link>https://finance.yahoo.com/a?x=1&amp;y=2</link><pubDate>Tue, 29 Dec 2026 01:00:00 +0000</pubDate><description>Body</description></item>
<item><title><![CDATA[Chips   at a
crossroads]]></title><link>https://finance.yahoo.com/b</link><pubDate>Tue, 29 Dec 2026 02:30:00 GMT</pubDate></item>
<item><title>Not a web page</title><link>file:///etc/hosts</link></item>
<item><title>Not secure</title><link>http://example.com/x</link></item>
<item><title></title><link>https://finance.yahoo.com/c</link></item></channel></rss>
"""
let stories = FeedReader.read(Data(feed.utf8))
check(stories.count == 2 && stories[0].title == "Nvidia and Micron hold the S&P 500's fate" && stories[0].link.absoluteString == "https://finance.yahoo.com/a?x=1&y=2", "Read headlines, and only secure web links")
check(stories[1].title == "Chips at a crossroads" && stories[1].date != nil, "Tidy titles and read dates")
let three = moment("2026-12-29 03:00", "UTC")
check(stories[0].age(at: three) == "2h ago" && stories[1].age(at: three) == "30m ago" && stories[0].age(at: three + 200000) == "2d ago", "Ages")
check(Headline.merge([stories, stories], most: 10).map { $0.title } == [stories[1].title, stories[0].title] && Headline.merge([stories], most: 1).count == 1, "Newest first, once each")
check(FeedReader.read(Data("not a feed".utf8)).isEmpty && FeedReader.read(Data()).isEmpty, "Survive a broken feed")

// Charts and skins
check(Point.join([1, 2, 3], [5, nil, 7]) == [Point(time: 1, price: 5), Point(time: 3, price: 7)], "Skip gaps in a chart")
let white = Shade(1, 1, 1)
for skin in Skin.allCases {
    check(white.contrast(with: skin.box) > 9 && skin.soft.contrast(with: skin.box) > 4.5 && skin.accent.contrast(with: skin.box) > 4.5
          && Skin.rise.contrast(with: skin.box) > 4.5 && Skin.fall.contrast(with: skin.box) > 4.5, "\(skin.rawValue) is easy to read")
}
print("All \(passed) checks passed.")
