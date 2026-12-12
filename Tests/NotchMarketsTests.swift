// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

enum NotchMarketsTests {
    static func run(_ suite: TestSuite) {
        symbols(suite)
        quotes(suite)
        formatting(suite)
        feeds(suite)
        pacing(suite)
        activities(suite)
    }

    private static func symbols(_ suite: TestSuite) {
        suite.expect(NotchMarketsSupport.normalize(" aapl ") == "AAPL", "tickers are trimmed and upper-cased")
        suite.expect(NotchMarketsSupport.normalize("btc-usd") == "BTC-USD", "crypto pairs keep their dash")
        suite.expect(NotchMarketsSupport.normalize("^gspc") == "^GSPC" && NotchMarketsSupport.normalize("gc=f") == "GC=F",
                     "indices and futures are accepted")
        for bad in ["", "AA PL", "../etc", "A/B", "AAPL?x=1", String(repeating: "A", count: 21), "-AAPL"] {
            suite.expect(NotchMarketsSupport.normalize(bad) == nil, "rejects \(bad.debugDescription)")
        }
        suite.expect(NotchMarketsSupport.parseSymbols("aapl,,AAPL, nvda,bad symbol,btc-usd") == ["AAPL", "NVDA", "BTC-USD"],
                     "stored watchlists drop duplicates and invalid entries")
        let many = (0..<40).map { "T\($0)" }.joined(separator: ",")
        suite.expect(NotchMarketsSupport.parseSymbols(many).count == NotchMarketsSupport.maximumSymbols,
                     "the watchlist is bounded")
        suite.expect(NotchMarketsSupport.chartURL(for: "^GSPC")?.absoluteString
                        == "https://query1.finance.yahoo.com/v8/finance/chart/%5EGSPC?interval=5m&range=1d",
                     "a caret is escaped in the chart path")
        suite.expect(NotchMarketsSupport.chartURL(for: "../x") == nil, "nothing but a ticker reaches the path")
    }

    private static func quotes(_ suite: TestSuite) {
        let json = """
        {"chart":{"result":[{"meta":{"regularMarketPrice":101.5,"chartPreviousClose":100,"currency":"USD",
        "shortName":"Example Corp","regularMarketTime":1700000300,"exchangeTimezoneName":"America/New_York"},
        "timestamp":[1700000000,1700000300,1700000600,null],
        "indicators":{"quote":[{"open":[100,101,null,1],"high":[101.2,102,103,1],"low":[99.5,100.8,100,1],
        "close":[101,101.5,102,1]}]}}]}}
        """
        guard let quote = try? NotchMarketsSupport.decodeQuote(Data(json.utf8), symbol: "EX") else {
            suite.expect(false, "a chart response decodes"); return
        }
        suite.expect(quote.name == "Example Corp" && quote.price == 101.5 && quote.previousClose == 100,
                     "price, name and previous close come from the chart's meta")
        suite.expect(quote.candles.count == 2, "partial and timestamp-less bars are skipped, not invented")
        suite.expect(abs(quote.changePercent - 1.5) < 0.0001 && quote.rising, "the day change is against the previous close")
        suite.expect(quote.timeZone.identifier == "America/New_York", "times read in the exchange's zone")
        suite.expect(quote.time == Date(timeIntervalSince1970: 1700000300), "the quote time is the source's")

        let missing = #"{"chart":{"result":null,"error":{"code":"Not Found"}}}"#
        suite.expect((try? NotchMarketsSupport.decodeQuote(Data(missing.utf8), symbol: "ZZZZ")) == nil,
                     "an unknown ticker fails")
        do {
            _ = try NotchMarketsSupport.decodeQuote(Data(missing.utf8), symbol: "ZZZZ")
        } catch let error as MarketsError {
            suite.expect(error == .notFound, "an unknown ticker is reported as not found")
        } catch { suite.expect(false, "unexpected error type") }
        do {
            _ = try NotchMarketsSupport.decodeQuote(Data("<html>".utf8), symbol: "X")
        } catch let error as MarketsError {
            suite.expect(error == .unavailable, "an unreadable reply is reported as unavailable")
        } catch { suite.expect(false, "unexpected error type") }

        suite.expect(MarketCandle(timestamp: 1, open: 10, high: 9, low: 8, close: 9.5) == nil,
                     "a bar whose high is below its open is rejected")
        suite.expect(MarketCandle(timestamp: 1, open: 10, high: 11, low: 9, close: .nan) == nil,
                     "non-finite bars are rejected")
        suite.expect(MarketCandle(timestamp: 1, open: 10, high: 11, low: 9, close: 9.5)?.rising == false,
                     "a bar closing below its open falls")
    }

    private static func formatting(_ suite: TestSuite) {
        let us = Locale(identifier: "en_US")
        suite.expect(NotchMarketsSupport.price(97432.1, locale: us) == "97,432", "large prices drop their cents")
        suite.expect(NotchMarketsSupport.price(237.494, locale: us) == "237.49", "ordinary prices keep cents")
        suite.expect(NotchMarketsSupport.price(0.08213, locale: us) == "0.0821", "sub-dollar prices keep four digits")
        suite.expect(NotchMarketsSupport.percent(1.284, locale: us) == "+1.28%", "rises carry a plus")
        suite.expect(NotchMarketsSupport.percent(-0.42, digits: 1, locale: us) == "\u{2212}0.4%", "falls carry a minus sign")
        suite.expect(NotchMarketsSupport.percent(-0.001, locale: us) == "0.00%", "a change rounding to zero has no sign")
        suite.expect(NotchMarketsSupport.shortSymbol("BTC-USD") == "BTC" && NotchMarketsSupport.shortSymbol("AAPL") == "AAPL"
                        && NotchMarketsSupport.shortSymbol("-USD") == "-USD",
                     "coins are named without their quote currency")
        let quote = MarketQuote(symbol: "ETH-USD", name: "Ethereum", price: 3120.5, previousClose: 3200, currency: "USD",
                                time: Date(), timeZone: .current, candles: [])
        suite.expect(NotchMarketsSupport.stripText(quote, locale: us) == "ETH 3,120.50 \u{2212}2.5%",
                     "the strip reads ticker, price and change")

        let bars = [MarketCandle(timestamp: 1, open: 10, high: 12, low: 9, close: 11)!]
        let range = NotchMarketsSupport.chartRange(bars, previousClose: 8)
        suite.expect(range.map { $0.lowerBound < 8 && $0.upperBound > 12 } == true,
                     "the chart's range holds every bar and the previous close")
        suite.expect(NotchMarketsSupport.candleIndex(at: 0, width: 100, count: 10) == 0
                        && NotchMarketsSupport.candleIndex(at: 99.9, width: 100, count: 10) == 9
                        && NotchMarketsSupport.candleIndex(at: 250, width: 100, count: 10) == 9
                        && NotchMarketsSupport.candleIndex(at: 5, width: 100, count: 0) == nil,
                     "the pointer maps to a bar and clamps at the ends")
    }

    private static func feeds(_ suite: TestSuite) {
        let rss = """
        <?xml version="1.0"?><rss><channel><title>Channel</title>
        <item><title>  Stocks   rally </title><link>https://example.com/a</link></item>
        <item><title><![CDATA[Fed holds rates]]></title><link>javascript:alert(1)</link></item>
        <item><title>Stocks rally</title><link>https://example.com/dup</link></item>
        </channel></rss>
        """
        let items = (try? NotchMarketsSupport.parseFeed(Data(rss.utf8))) ?? []
        suite.expect(items.map(\.title) == ["Stocks rally", "Fed holds rates"],
                     "RSS titles are cleaned, CDATA read and duplicates dropped; the channel title is not a headline")
        suite.expect(items.first?.url?.absoluteString == "https://example.com/a" && items.last?.url == nil,
                     "only web links are kept")
        let atom = """
        <feed xmlns="http://www.w3.org/2005/Atom"><entry><title>Earnings beat</title>
        <link rel="alternate" href="https://example.com/e"/></entry></feed>
        """
        suite.expect((try? NotchMarketsSupport.parseFeed(Data(atom.utf8)))?.first?.url?.host == "example.com",
                     "Atom entries read their alternate link")
        suite.expect((try? NotchMarketsSupport.parseFeed(Data("<html></html>".utf8))) == nil,
                     "a page with no items is not a feed")
        suite.expect(NotchMarketsSupport.validatedFeedURL("http://example.com/rss") == nil
                        && NotchMarketsSupport.validatedFeedURL(" https://example.com/rss ") != nil,
                     "feeds must be HTTPS")
    }

    private static func pacing(_ suite: TestSuite) {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func quote(_ age: TimeInterval) -> MarketQuote {
            MarketQuote(symbol: "X", name: "X", price: 1, previousClose: 1, currency: "USD",
                        time: now.addingTimeInterval(-age), timeZone: .current, candles: [])
        }
        suite.expect(NotchMarketsSupport.refreshInterval(quotes: [], now: now) == NotchMarketsSupport.liveRefreshInterval,
                     "with nothing yet, fetch at the live pace")
        suite.expect(NotchMarketsSupport.refreshInterval(quotes: [quote(3600), quote(60)], now: now)
                        == NotchMarketsSupport.liveRefreshInterval,
                     "one trading quote keeps the live pace")
        suite.expect(NotchMarketsSupport.refreshInterval(quotes: [quote(3600), quote(7200)], now: now)
                        == NotchMarketsSupport.quietRefreshInterval,
                     "closed markets are fetched less often")
    }

    private static func activities(_ suite: TestSuite) {
        suite.expect(NotchSupport.compactActivities(timer: false, downloads: false, agents: false, calendar: false,
                                                    music: true, markets: true) == [.music, .markets],
                     "music takes the island before prices")
        suite.expect(NotchSupport.compactActivities(timer: false, downloads: false, agents: false, calendar: false,
                                                    music: false, keepAwake: true, markets: true).last == .markets,
                     "prices come last of all")
        suite.expect(NotchCompactActivity.markets.module == .markets && NotchModule.markets.shortcutKey == "k",
                     "the strip opens its own page")
        suite.expect(NotchMarketsSupport.stripTextSize(height: 30) == 13 && NotchMarketsSupport.stripTextSize(height: 14) == 9,
                     "the strip's text stays small enough for a whole quote beside the camera")
        suite.expect(NotchMarketsSupport.stripWingRange.upperBound > NotchWatchSupport.stripWingRange.upperBound,
                     "a quote gets a wider wing than a watched reading")
        let keys = NotchModule.allCases.map(\.shortcutKey)
        suite.expect(Set(keys).count == keys.count, "every page keeps its own shortcut key")
    }
}
