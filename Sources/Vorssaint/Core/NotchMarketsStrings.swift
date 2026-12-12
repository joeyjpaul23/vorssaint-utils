// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Markets: a stock and crypto watchlist in the island, ported from
/// TickerNotch. Local build: every language reads the English copy.
struct NotchMarketsStrings {
    let title: String
    let description: String
    let setupHint: String
    let enable: String
    let inIsland: String
    let inIslandHint: String
    let rotation: String
    let rotationFormat: String
    let watchlist: String
    let news: String
    let showNews: String
    let feed: String
    let feedHint: String
    let feedPlaceholder: String
    let resetFeed: String
    let addPlaceholder: String
    let add: String
    let remove: String
    let moveUp: String
    let moveDown: String
    let refresh: String
    let updatedFormat: String
    let loading: String
    let emptyWatchlist: String
    let noHeadlines: String
    let invalidSymbol: String
    let duplicateFormat: String
    let notFound: String
    let unavailable: String
    let staleHint: String
    let invalidFeed: String
    let feedUnavailable: String
    let unreadableFeed: String
    let noChart: String
    let previousClose: String
    let open: String
    let high: String
    let low: String
    let close: String
    let sourceNote: String
}

extension FeatureStrings {
    static func notchMarkets(_ language: AppLanguage) -> NotchMarketsStrings {
        NotchMarketsStrings(
            title: "Markets",
            description: "Stock and crypto prices in the island, with intraday candles and headlines.",
            setupHint: "Add a ticker such as AAPL, NVDA, BTC-USD or ^GSPC to follow it here.",
            enable: "Markets",
            inIsland: "Show prices in the closed island",
            inIslandHint: "Tickers take turns beside the camera. A timer, music or another live activity comes first; hover the island to switch.",
            rotation: "Next ticker every",
            rotationFormat: "%d s",
            watchlist: "Watchlist",
            news: "News",
            showNews: "Headlines",
            feed: "News feed",
            feedHint: "Any HTTPS RSS or Atom feed. Refreshed every 10 minutes.",
            feedPlaceholder: "https://…",
            resetFeed: "Default",
            addPlaceholder: "Add ticker",
            add: "Add",
            remove: "Remove",
            moveUp: "Move Up",
            moveDown: "Move Down",
            refresh: "Refresh",
            updatedFormat: "Updated %@",
            loading: "Loading…",
            emptyWatchlist: "Your watchlist is empty. Add a ticker such as AAPL, NVDA or BTC-USD.",
            noHeadlines: "No headlines yet.",
            invalidSymbol: "Enter a ticker such as AAPL or BTC-USD.",
            duplicateFormat: "%@ is already in your watchlist.",
            notFound: "No quote found for that ticker.",
            unavailable: "Quotes are unavailable right now.",
            staleHint: "Showing the last price received.",
            invalidFeed: "Enter an HTTPS RSS or Atom feed address.",
            feedUnavailable: "The news feed is unavailable right now.",
            unreadableFeed: "This feed has no readable headlines.",
            noChart: "No intraday candles yet.",
            previousClose: "Prev close",
            open: "O",
            high: "H",
            low: "L",
            close: "C",
            sourceNote: "Prices come from Yahoo Finance’s public chart service and may be delayed. No account is used."
        )
    }
}
