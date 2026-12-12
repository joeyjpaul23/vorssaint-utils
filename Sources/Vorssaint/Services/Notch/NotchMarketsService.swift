// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Combine

/// The watchlist, its quotes and the headlines. Fetches only while Markets
/// is on; refreshes once a minute while a market trades and every five
/// minutes when every quote has gone quiet. No account, cookie or cache.
final class NotchMarketsService: ObservableObject {
    static let shared = NotchMarketsService()

    @Published private(set) var symbols: [String] = NotchMarketsSupport.symbols()
    @Published private(set) var quotes: [String: MarketQuote] = [:]
    @Published private(set) var failures: [String: MarketsError] = [:]
    @Published private(set) var updatedAt: Date?
    @Published private(set) var refreshing = false
    @Published private(set) var headlines: [MarketHeadline] = []
    @Published private(set) var newsError: MarketsFeedError?
    /// The quote the closed island shows now; it advances on its own.
    @Published private(set) var stripSymbol: String?
    /// The quote the page charts.
    @Published var selectedSymbol: String?
    @Published private(set) var adding = false
    @Published private(set) var addError: String?

    private(set) var running = false
    private var refreshTimer: Timer?
    private var rotationTimer: Timer?
    private var newsTimer: Timer?
    private var refreshTask: Task<Void, Never>?
    private var newsTask: Task<Void, Never>?
    private var generation = 0
    private var rotation: TimeInterval = NotchMarketsSupport.rotation()
    private var feed = NotchMarketsSupport.feed()
    private var showsNews = NotchMarketsSupport.showsNews()
    private var wakeObserver: NSObjectProtocol?

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpMaximumConnectionsPerHost = 2
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 20
        return URLSession(configuration: configuration)
    }()

    /// Quotes in watchlist order, only those received.
    var orderedQuotes: [MarketQuote] { symbols.compactMap { quotes[$0] } }

    var stripQuote: MarketQuote? {
        stripSymbol.flatMap { quotes[$0] } ?? orderedQuotes.first
    }

    var selectedQuote: MarketQuote? {
        selectedSymbol.flatMap { quotes[$0] } ?? orderedQuotes.first
    }

    // MARK: Lifecycle

    func syncWithPreferences() {
        guard NotchMarketsSupport.isEnabled() else { stop(); return }
        let symbols = NotchMarketsSupport.symbols()
        if symbols != self.symbols { applySymbols(symbols) }
        let rotation = NotchMarketsSupport.rotation()
        let feed = NotchMarketsSupport.feed()
        let showsNews = NotchMarketsSupport.showsNews()
        guard !running else {
            if rotation != self.rotation { self.rotation = rotation; scheduleRotation() }
            if feed != self.feed || showsNews != self.showsNews {
                if feed != self.feed { headlines = []; newsError = nil }
                self.feed = feed; self.showsNews = showsNews
                scheduleNews(refreshNow: showsNews)
            }
            return
        }
        running = true
        self.rotation = rotation; self.feed = feed; self.showsNews = showsNews
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // Hours may have passed: the shown prices are stale.
            self?.refresh()
            if self?.showsNews == true { self?.refreshNews() }
        }
        refresh()
        scheduleRotation()
        scheduleNews(refreshNow: showsNews)
    }

    func stop() {
        guard running else { return }
        running = false
        generation += 1
        refreshTask?.cancel(); refreshTask = nil
        newsTask?.cancel(); newsTask = nil
        [refreshTimer, rotationTimer, newsTimer].forEach { $0?.invalidate() }
        refreshTimer = nil; rotationTimer = nil; newsTimer = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
        refreshing = false
    }

    // MARK: Quotes

    /// Fetches every symbol at once; a failure keeps that symbol's last quote.
    func refresh() {
        guard running, refreshTask == nil else { return }
        let list = symbols
        let current = generation
        refreshing = true
        refreshTask = Task { @MainActor [weak self] in
            let results = await withTaskGroup(of: (String, Result<MarketQuote, MarketsError>).self) { group in
                for symbol in list {
                    group.addTask { (symbol, await Self.fetch(symbol)) }
                }
                var collected: [(String, Result<MarketQuote, MarketsError>)] = []
                for await result in group { collected.append(result) }
                return collected
            }
            guard let self, self.generation == current, !Task.isCancelled else { return }
            var quotes = self.quotes, failures = self.failures
            for (symbol, result) in results where self.symbols.contains(symbol) {
                switch result {
                case .success(let quote): quotes[symbol] = quote; failures[symbol] = nil
                case .failure(let error): failures[symbol] = error
                }
            }
            if quotes != self.quotes { self.quotes = quotes }
            if failures != self.failures { self.failures = failures }
            if results.contains(where: { if case .success = $0.1 { return true } else { return false } }) {
                self.updatedAt = Date()
            }
            if self.stripSymbol == nil || self.stripSymbol.flatMap({ quotes[$0] }) == nil {
                self.stripSymbol = self.orderedQuotes.first?.symbol
            }
            self.refreshing = false
            self.refreshTask = nil
            self.scheduleRefresh()
        }
    }

    private static func fetch(_ symbol: String) async -> Result<MarketQuote, MarketsError> {
        guard let url = NotchMarketsSupport.chartURL(for: symbol) else { return .failure(.invalidSymbol) }
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (Macintosh)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            // An unknown ticker answers 404 with an error body.
            guard status == 200 || status == 404 else { return .failure(.unavailable) }
            return .success(try NotchMarketsSupport.decodeQuote(data, symbol: symbol))
        } catch let error as MarketsError {
            return .failure(error)
        } catch {
            return .failure(.unavailable)
        }
    }

    private func scheduleRefresh() {
        refreshTimer?.invalidate()
        guard running else { return }
        let interval = NotchMarketsSupport.refreshInterval(quotes: orderedQuotes, now: Date())
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in self?.refresh() }
        timer.tolerance = interval * 0.15
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    /// Refreshes the page's data when it opens, unless it just did.
    func refreshIfStale() {
        guard running else { return }
        if updatedAt.map({ Date().timeIntervalSince($0) > 30 }) ?? true { refresh() }
        if showsNews, headlines.isEmpty || newsError != nil { refreshNews() }
    }

    // MARK: Rotation

    private func scheduleRotation() {
        rotationTimer?.invalidate()
        guard running else { return }
        let timer = Timer(timeInterval: rotation, repeats: true) { [weak self] _ in self?.advanceStrip() }
        timer.tolerance = min(1, rotation * 0.1)
        RunLoop.main.add(timer, forMode: .common)
        rotationTimer = timer
    }

    private func advanceStrip() {
        let available = orderedQuotes.map(\.symbol)
        guard available.count > 1 else {
            if stripSymbol != available.first { stripSymbol = available.first }
            return
        }
        let index = stripSymbol.flatMap(available.firstIndex(of:)) ?? -1
        stripSymbol = available[(index + 1) % available.count]
    }

    // MARK: Watchlist

    @MainActor
    func add(_ input: String) async -> Bool {
        guard !adding else { return false }
        let strings = FeatureStrings.notchMarkets(L10n.shared.language)
        guard let symbol = NotchMarketsSupport.normalize(input) else {
            addError = strings.invalidSymbol; return false
        }
        guard !symbols.contains(symbol) else {
            addError = String(format: strings.duplicateFormat, symbol); return false
        }
        adding = true; addError = nil
        defer { adding = false }
        switch await Self.fetch(symbol) {
        case .success(let quote):
            guard !symbols.contains(symbol) else { return true }
            quotes[symbol] = quote
            save(symbols + [symbol])
            selectedSymbol = symbol
            if stripSymbol == nil { stripSymbol = symbol }
            return true
        case .failure(let error):
            addError = error == .notFound ? strings.notFound : error == .invalidSymbol ? strings.invalidSymbol
                : strings.unavailable
            return false
        }
    }

    func clearAddError() { if addError != nil { addError = nil } }

    func remove(_ symbol: String) {
        save(symbols.filter { $0 != symbol })
    }

    func move(_ symbol: String, by offset: Int) {
        guard let index = symbols.firstIndex(of: symbol) else { return }
        let target = index + offset
        guard symbols.indices.contains(target) else { return }
        var list = symbols
        list.swapAt(index, target)
        save(list)
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        var list = symbols
        list.move(fromOffsets: source, toOffset: destination)
        save(list)
    }

    private func save(_ list: [String]) {
        UserDefaults.standard.set(NotchMarketsSupport.joinSymbols(list), forKey: DefaultsKey.notchMarketsSymbols)
        applySymbols(NotchMarketsSupport.symbols())
    }

    private func applySymbols(_ list: [String]) {
        let added = Set(list).subtracting(symbols)
        symbols = list
        quotes = quotes.filter { list.contains($0.key) }
        failures = failures.filter { list.contains($0.key) }
        if let selected = selectedSymbol, !list.contains(selected) { selectedSymbol = nil }
        if let shown = stripSymbol, !list.contains(shown) { stripSymbol = orderedQuotes.first?.symbol }
        if !added.subtracting(quotes.keys).isEmpty { refresh() }
    }

    // MARK: News

    private func scheduleNews(refreshNow: Bool) {
        newsTimer?.invalidate(); newsTimer = nil
        guard running, showsNews else { newsTask?.cancel(); newsTask = nil; return }
        if refreshNow { refreshNews() }
        let interval = NotchMarketsSupport.newsRefreshInterval
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.refreshNews() }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        newsTimer = timer
    }

    func refreshNews() {
        guard running, showsNews else { return }
        newsTask?.cancel()
        let address = feed
        newsTask = Task { @MainActor [weak self] in
            let result: Result<[MarketHeadline], MarketsFeedError>
            if let url = NotchMarketsSupport.validatedFeedURL(address) {
                result = await Self.fetchFeed(url)
            } else {
                result = .failure(.invalidAddress)
            }
            guard let self, !Task.isCancelled, self.feed == address else { return }
            switch result {
            case .success(let items):
                if items != self.headlines { self.headlines = items }
                self.newsError = nil
            case .failure(let error):
                // Earlier headlines stay, marked as out of date.
                self.newsError = error
            }
            self.newsTask = nil
        }
    }

    private static func fetchFeed(_ url: URL) async -> Result<[MarketHeadline], MarketsFeedError> {
        do {
            var request = URLRequest(url: url)
            // Some feeds refuse a request that names no client.
            request.setValue("Mozilla/5.0 (Macintosh)", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  data.count <= NotchMarketsSupport.maximumFeedBytes else { return .failure(.unavailable) }
            return .success(try NotchMarketsSupport.parseFeed(data))
        } catch let error as MarketsFeedError {
            return .failure(error)
        } catch {
            return .failure(.unavailable)
        }
    }
}
