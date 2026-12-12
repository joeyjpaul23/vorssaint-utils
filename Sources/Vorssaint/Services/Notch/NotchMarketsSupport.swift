// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// One five-minute bar. Invalid or partial bars are rejected rather than
/// drawn: close-only data never turns into invented candles.
struct MarketCandle: Equatable, Identifiable {
    var id: Date { time }
    let time: Date
    let open: Double
    let high: Double
    let low: Double
    let close: Double

    init?(timestamp: Double, open: Double, high: Double, low: Double, close: Double) {
        guard [timestamp, open, high, low, close].allSatisfy(\.isFinite),
              open > 0, low > 0, close > 0,
              high >= max(open, close), low <= min(open, close) else { return nil }
        time = Date(timeIntervalSince1970: timestamp)
        self.open = open; self.high = high; self.low = low; self.close = close
    }

    var rising: Bool { close >= open }
}

struct MarketQuote: Equatable, Identifiable {
    var id: String { symbol }
    let symbol: String
    let name: String
    let price: Double
    let previousClose: Double
    let currency: String
    /// When the source priced it, not when it was fetched.
    let time: Date
    let timeZone: TimeZone
    let candles: [MarketCandle]

    var change: Double { price - previousClose }
    var changePercent: Double { previousClose > 0 ? change / previousClose * 100 : 0 }
    var rising: Bool { change >= 0 }
    /// Closes for the sparkline: the candles' when there are any.
    var closes: [Double] { candles.map(\.close) }
}

struct MarketHeadline: Equatable, Identifiable {
    var id: String { title }
    let title: String
    let url: URL?
}

enum MarketsError: Error, Equatable {
    case invalidSymbol, notFound, unavailable
}

enum MarketsFeedError: Error, Equatable {
    case invalidAddress, unavailable, unreadable
}

enum NotchMarketsSupport {
    static let defaultSymbols = ["AAPL", "NVDA", "MSFT", "BTC-USD"]
    static let defaultFeed = "https://www.cnbc.com/id/100003114/device/rss/rss.html"
    static let rotationRange = 3.0...30.0
    /// Wider than a watch's: a ticker, a price and a change side by side.
    static let stripWingRange: ClosedRange<CGFloat> = 56...190

    /// Smaller than a timer's reading, so a whole quote fits beside the camera.
    static func stripTextSize(height: CGFloat) -> CGFloat { max(9, min(13, height - 8)) }
    static let defaultRotation = 6.0
    static let maximumSymbols = 24
    static let maximumHeadlines = 20
    static let maximumFeedBytes = 2_000_000
    /// While a market trades, once a minute; once every quote has gone quiet
    /// (nights, weekends), every five, so a closed market costs little.
    static let liveRefreshInterval: TimeInterval = 60
    static let quietRefreshInterval: TimeInterval = 300
    static let newsRefreshInterval: TimeInterval = 600
    /// A quote priced within this long counts as trading.
    static let liveWindow: TimeInterval = 20 * 60

    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        NotchSupport.isEnabled(in: defaults) && AppFeature.notchMarkets.isAvailable(in: defaults)
            && defaults.bool(forKey: DefaultsKey.notchMarketsEnabled)
            && NotchSupport.modules(in: defaults).contains(.markets)
    }

    static func showsActivity(in defaults: UserDefaults = .standard) -> Bool {
        isEnabled(in: defaults) && defaults.bool(forKey: DefaultsKey.notchMarketsInIsland)
    }

    static func showsNews(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: DefaultsKey.notchMarketsShowsNews)
    }

    static func rotation(in defaults: UserDefaults = .standard) -> TimeInterval {
        let stored = defaults.double(forKey: DefaultsKey.notchMarketsRotation)
        return stored > 0 ? min(max(stored, rotationRange.lowerBound), rotationRange.upperBound) : defaultRotation
    }

    static func feed(in defaults: UserDefaults = .standard) -> String {
        let stored = defaults.string(forKey: DefaultsKey.notchMarketsFeed)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return stored.isEmpty ? defaultFeed : stored
    }

    // MARK: Watchlist storage

    static func symbols(in defaults: UserDefaults = .standard) -> [String] {
        guard let stored = defaults.string(forKey: DefaultsKey.notchMarketsSymbols) else { return defaultSymbols }
        return parseSymbols(stored)
    }

    static func parseSymbols(_ stored: String) -> [String] {
        var seen = Set<String>()
        return stored.split(separator: ",").compactMap { normalize(String($0)) }
            .filter { seen.insert($0).inserted }
            .prefix(maximumSymbols).map { $0 }
    }

    static func joinSymbols(_ symbols: [String]) -> String { symbols.joined(separator: ",") }

    /// Upper-cased and checked, so nothing but a ticker reaches a URL path.
    static func normalize(_ input: String) -> String? {
        let symbol = input.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !symbol.isEmpty, symbol.count <= 20,
              symbol.range(of: #"^[A-Z0-9^][A-Z0-9.\-=^]*$"#, options: .regularExpression) != nil
        else { return nil }
        return symbol
    }

    // MARK: Quotes

    static func chartURL(for symbol: String) -> URL? {
        guard let symbol = normalize(symbol) else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "query1.finance.yahoo.com"
        components.path = "/v8/finance/chart/\(symbol)"
        components.queryItems = [URLQueryItem(name: "interval", value: "5m"),
                                 URLQueryItem(name: "range", value: "1d")]
        return components.url
    }

    static func decodeQuote(_ data: Data, symbol: String) throws -> MarketQuote {
        guard let envelope = try? JSONDecoder().decode(ChartEnvelope.self, from: data) else {
            throw MarketsError.unavailable
        }
        guard let result = envelope.chart.result?.first,
              let price = result.meta.regularMarketPrice, price.isFinite, price > 0
        else { throw MarketsError.notFound }
        let meta = result.meta
        let series = result.indicators.quote.first
        let candles: [MarketCandle] = (result.timestamp ?? []).enumerated().compactMap { index, timestamp in
            guard let timestamp, let series,
                  let open = series.open?.value(at: index), let high = series.high?.value(at: index),
                  let low = series.low?.value(at: index), let close = series.close?.value(at: index)
            else { return nil }
            return MarketCandle(timestamp: timestamp, open: open, high: high, low: low, close: close)
        }
        let previous = [meta.chartPreviousClose, meta.previousClose].compactMap { $0 }
            .first { $0.isFinite && $0 > 0 } ?? price
        let time = meta.regularMarketTime.flatMap { $0.isFinite ? Date(timeIntervalSince1970: $0) : nil }
            ?? candles.last?.time ?? Date()
        let name = [meta.shortName, meta.longName].compactMap { $0?.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? symbol
        return MarketQuote(symbol: symbol, name: name, price: price, previousClose: previous,
                           currency: meta.currency ?? "USD", time: time,
                           timeZone: meta.exchangeTimezoneName.flatMap(TimeZone.init(identifier:)) ?? .current,
                           candles: candles)
    }

    /// Every quote quiet for a while means the markets are closed.
    static func refreshInterval(quotes: [MarketQuote], now: Date) -> TimeInterval {
        guard !quotes.isEmpty else { return liveRefreshInterval }
        let live = quotes.contains { now.timeIntervalSince($0.time) < liveWindow }
        return live ? liveRefreshInterval : quietRefreshInterval
    }

    // MARK: Formatting

    /// Large prices drop their cents, sub-dollar prices keep four digits.
    static func price(_ value: Double, locale: Locale = .autoupdatingCurrent) -> String {
        let digits = value >= 10_000 ? 0 : value >= 1 ? 2 : 4
        return value.formatted(.number.locale(locale).precision(.fractionLength(digits)))
    }

    static func percent(_ value: Double, digits: Int = 2, locale: Locale = .autoupdatingCurrent) -> String {
        let magnitude = abs(value).formatted(.number.locale(locale).precision(.fractionLength(digits)))
        // Rounding to zero shows no sign at all.
        let rounded = (abs(value) * pow(10, Double(digits))).rounded() == 0
        return (rounded ? "" : value > 0 ? "+" : "\u{2212}") + magnitude + "%"
    }

    static func signedPrice(_ value: Double, locale: Locale = .autoupdatingCurrent) -> String {
        let magnitude = price(abs(value), locale: locale)
        return (value > 0 ? "+" : value < 0 ? "\u{2212}" : "") + magnitude
    }

    /// The closed island names coins without their quote currency.
    static func shortSymbol(_ symbol: String) -> String {
        for suffix in ["-USD", "-USDT", "-USDC"] where symbol.hasSuffix(suffix) && symbol.count > suffix.count {
            return String(symbol.dropLast(suffix.count))
        }
        return symbol
    }

    /// What the strip shows for one quote: ticker, price and day change.
    static func stripReading(_ quote: MarketQuote, locale: Locale = .autoupdatingCurrent)
        -> (symbol: String, price: String, change: String) {
        (shortSymbol(quote.symbol), price(quote.price, locale: locale),
         percent(quote.changePercent, digits: 1, locale: locale))
    }

    static func stripText(_ quote: MarketQuote, locale: Locale = .autoupdatingCurrent) -> String {
        let reading = stripReading(quote, locale: locale)
        return reading.symbol + " " + reading.price + " " + reading.change
    }

    /// The vertical extent a chart needs: every bar and the previous close,
    /// with a little room above and below.
    static func chartRange(_ candles: [MarketCandle], previousClose: Double?) -> ClosedRange<Double>? {
        let values = candles.flatMap { [$0.low, $0.high] } + (previousClose.map { [$0] } ?? [])
        guard let low = values.min(), let high = values.max(), low.isFinite, high.isFinite else { return nil }
        let pad = max((high - low) * 0.06, high * 0.0005)
        return (low - pad)...(high + pad)
    }

    /// The candle under a horizontal position across a chart `width` wide.
    static func candleIndex(at x: Double, width: Double, count: Int) -> Int? {
        guard count > 0, width > 0, x.isFinite else { return nil }
        return min(count - 1, max(0, Int(x / width * Double(count))))
    }

    // MARK: News

    static func validatedFeedURL(_ address: String) -> URL? {
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    static func parseFeed(_ data: Data) throws -> [MarketHeadline] {
        let reader = MarketsFeedReader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        parser.shouldResolveExternalEntities = false
        guard parser.parse() || !reader.items.isEmpty, !reader.items.isEmpty else {
            throw MarketsFeedError.unreadable
        }
        return Array(reader.items.prefix(maximumHeadlines))
    }

    // MARK: Yahoo chart shape

    private struct ChartEnvelope: Decodable {
        let chart: Chart
        struct Chart: Decodable { let result: [Result]? }
        struct Result: Decodable { let meta: Meta; let indicators: Indicators; let timestamp: [Double?]? }
        struct Meta: Decodable {
            let regularMarketPrice: Double?
            let chartPreviousClose: Double?
            let previousClose: Double?
            let currency: String?
            let shortName: String?
            let longName: String?
            let regularMarketTime: Double?
            let exchangeTimezoneName: String?
        }
        struct Indicators: Decodable {
            let quote: [Series]
            struct Series: Decodable {
                let open: [Double?]?
                let high: [Double?]?
                let low: [Double?]?
                let close: [Double?]?
            }
        }
    }
}

private extension Array where Element == Double? {
    func value(at index: Int) -> Double? { indices.contains(index) ? self[index] : nil }
}

/// RSS `item` and Atom `entry` titles with their links; nothing else is kept.
private final class MarketsFeedReader: NSObject, XMLParserDelegate {
    var items: [MarketHeadline] = []
    private var insideItem = false
    private var field = ""
    private var title = ""
    private var link = ""
    private var itemElement = ""

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        if name == "item" || name == "entry" {
            insideItem = true; itemElement = name; title = ""; link = ""
        }
        guard insideItem else { return }
        if name == "title" || name == "link" { field = name }
        if name == "link", let href = attributes["href"], attributes["rel"] == nil || attributes["rel"] == "alternate" {
            link = href
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard insideItem else { return }
        if field == "title" { title += string }
        if field == "link" { link += string }
    }

    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        self.parser(parser, foundCharacters: String(decoding: data, as: UTF8.self))
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == field { field = "" }
        guard insideItem, name == itemElement else { return }
        let clean = String(title.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(500))
        let url = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines))
            .flatMap { ["https", "http"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil }
        if !clean.isEmpty, !items.contains(where: { $0.title == clean }),
           items.count < NotchMarketsSupport.maximumHeadlines {
            items.append(MarketHeadline(title: clean, url: url))
        }
        insideItem = false; field = ""
    }
}
