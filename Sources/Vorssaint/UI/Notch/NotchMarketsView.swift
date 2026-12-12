// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

enum NotchMarketsPalette {
    static let rise = Color(nsColor: .systemGreen)
    static let fall = Color(nsColor: .systemRed)
    static func tint(_ rising: Bool) -> Color { rising ? rise : fall }
}

// MARK: - Sparkline

/// The day's closes as one line, against the previous close drawn faintly.
struct NotchMarketsSparkline: View {
    let values: [Double]
    let baseline: Double?
    let rising: Bool
    var lineWidth: CGFloat = 1.4
    var showsBaseline = true

    var body: some View {
        Canvas { context, size in
            let all = values + (baseline.map { [$0] } ?? [])
            guard values.count > 1, let low = all.min(), let high = all.max() else { return }
            let span = max(high - low, high * 0.0001)
            func y(_ value: Double) -> CGFloat {
                size.height - CGFloat((value - low) / span) * (size.height - lineWidth) - lineWidth / 2
            }
            if showsBaseline, let baseline {
                var rule = Path()
                rule.move(to: CGPoint(x: 0, y: y(baseline)))
                rule.addLine(to: CGPoint(x: size.width, y: y(baseline)))
                context.stroke(rule, with: .color(.white.opacity(0.22)),
                               style: StrokeStyle(lineWidth: 0.75, dash: [2, 2]))
            }
            var line = Path()
            let step = size.width / CGFloat(values.count - 1)
            for (index, value) in values.enumerated() {
                let point = CGPoint(x: CGFloat(index) * step, y: y(value))
                index == 0 ? line.move(to: point) : line.addLine(to: point)
            }
            context.stroke(line, with: .color(NotchMarketsPalette.tint(rising)),
                           style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Closed island

/// The day's line at the left end and the ticker's reading at the right,
/// each anchored to its own edge, as a watch's eye and reading are.
struct NotchMarketsStrip: View {
    @ObservedObject var service: NotchService
    var displayGeometry: NotchGeometry? = nil
    @ObservedObject private var markets = NotchMarketsService.shared
    @ObservedObject private var l10n = L10n.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var geometry: NotchGeometry { displayGeometry ?? service.compactActivityGeometry }
    private var textSize: CGFloat { NotchMarketsSupport.stripTextSize(height: geometry.compactActivityContentHeight) }
    private var textInset: CGFloat { geometry.compactActivityEdgeInset(boxHeight: textSize * 0.72, radius: 0) }
    private var lineInset: CGFloat { geometry.compactActivityEdgeInset(boxHeight: textSize, radius: 0) }

    var body: some View {
        let quote = markets.stripQuote
        Button { service.openActivity(.markets) } label: {
            HStack(spacing: 0) {
                Group {
                    if let quote, geometry.compactActivityWingWidth >= 36 {
                        NotchMarketsSparkline(values: quote.closes, baseline: quote.previousClose, rising: quote.rising)
                            .frame(height: max(6, geometry.compactActivityContentHeight * 0.5))
                            .padding(.leading, lineInset)
                            .padding(.trailing, NotchTimerSupport.stripCameraGap + 4)
                            .id(quote.symbol)
                            .transition(.opacity)
                    }
                }
                .frame(width: geometry.compactActivityWingWidth, alignment: .leading)
                Color.clear.frame(width: geometry.compactActivityCameraGap)
                Group {
                    if let quote, geometry.compactActivityWingWidth >= 36 {
                        NotchMarketsReading(quote: quote, size: textSize,
                                            stale: markets.failures[quote.symbol] != nil)
                            .id(quote.symbol)
                            .transition(reduceMotion ? .opacity : .push(from: .bottom))
                    }
                }
                .padding(.leading, NotchTimerSupport.stripCameraGap)
                .padding(.trailing, textInset)
                .frame(width: geometry.compactActivityWingWidth, alignment: .trailing)
                .clipped()
            }
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : .smooth(duration: 0.45), value: quote?.symbol)
            .frame(height: geometry.compactActivityContentHeight)
            .padding(.horizontal, geometry.compactActivityHorizontalPadding)
            .padding(.top, geometry.compactActivityTopPadding)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(FeatureStrings.notchMarkets(l10n.language).title)
        .accessibilityValue(quote.map { "\($0.name), \(NotchMarketsSupport.stripText($0))" } ?? "")
        .accessibilityHint(FeatureStrings.notch(l10n.language).open)
    }
}

/// "AAPL 237.49 +1.2%": one run of text at one weight, as the island measures it.
struct NotchMarketsReading: View {
    let quote: MarketQuote
    let size: CGFloat
    var stale = false

    /// Where the room is short, as when menus crowd the island, the reading
    /// gives up its ticker, then its price, rather than run under the camera.
    var body: some View {
        let reading = NotchMarketsSupport.stripReading(quote)
        ViewThatFits(in: .horizontal) {
            line(symbol: reading.symbol, price: reading.price, change: reading.change)
            line(symbol: nil, price: reading.price, change: reading.change)
            line(symbol: reading.symbol, price: nil, change: reading.change)
            line(symbol: nil, price: nil, change: reading.change)
        }
    }

    private func line(symbol: String?, price: String?, change: String) -> some View {
        let symbolText = symbol.map { Text($0 + " ").foregroundColor(.white.opacity(0.6)) } ?? Text("")
        let priceText = price.map { Text($0 + " ").foregroundColor(.white.opacity(stale ? 0.55 : 1)) } ?? Text("")
        return (symbolText + priceText
            + Text(change).foregroundColor(NotchMarketsPalette.tint(quote.rising).opacity(stale ? 0.55 : 1)))
            .font(.system(size: size, weight: .medium)).monospacedDigit()
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }
}

// MARK: - Page

private enum MarketsTab: String { case watchlist, news }

struct NotchMarketsView: View {
    let size: CGSize
    @ObservedObject private var markets = NotchMarketsService.shared
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(DefaultsKey.notchMarketsShowsNews) private var showsNews = true
    @State private var tab = MarketsTab.watchlist
    private var text: NotchMarketsStrings { FeatureStrings.notchMarkets(l10n.language) }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .notchBand(leading: { tabs }, trailing: { refreshButton })
            .onAppear { markets.refreshIfStale() }
    }

    @ViewBuilder private var content: some View {
        if !NotchMarketsSupport.isEnabled() {
            NotchEmptyView(symbol: AppFeature.notchMarkets.symbolName, message: text.description)
        } else if tab == .news && showsNews {
            MarketsHeadlinesList()
        } else if markets.symbols.isEmpty {
            NotchEmptyView(symbol: AppFeature.notchMarkets.symbolName, message: text.emptyWatchlist) {
                MarketsAddField().frame(width: 200)
            }
        } else if size.width >= 440 {
            HStack(spacing: 10) {
                MarketsWatchlist().frame(width: min(240, max(190, size.width * 0.4)))
                MarketsChartPanel()
            }
        } else {
            VStack(spacing: 8) {
                MarketsChartPanel().frame(height: max(110, size.height * 0.48))
                MarketsWatchlist()
            }
        }
    }

    @ViewBuilder private var tabs: some View {
        if showsNews {
            HStack(spacing: 2) {
                tabButton(.watchlist, title: text.watchlist)
                tabButton(.news, title: text.news)
            }
        }
    }

    private func tabButton(_ value: MarketsTab, title: String) -> some View {
        Button { tab = value } label: {
            Text(title)
                .font(.system(size: 11, weight: tab == value ? .semibold : .medium))
                .foregroundStyle(.white.opacity(tab == value ? 1 : 0.55))
                .padding(.horizontal, 10).frame(height: 24)
                .background(.white.opacity(tab == value ? 0.12 : 0), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(NotchButtonStyle(cornerRadius: 12))
        .accessibilityAddTraits(tab == value ? .isSelected : [])
    }

    private var refreshButton: some View {
        HStack(spacing: 4) {
            if let updated = markets.updatedAt {
                Text(String(format: text.updatedFormat,
                            updated.formatted(Date.FormatStyle(date: .omitted, time: .shortened)
                                .locale(l10n.language.formattingLocale()))))
                    .font(.system(size: 10)).foregroundStyle(.white.opacity(0.4)).lineLimit(1)
            }
            NotchIconButton(symbol: "arrow.clockwise", title: text.refresh) {
                markets.refresh()
                if showsNews { markets.refreshNews() }
            }
            .opacity(markets.refreshing ? 0.4 : 1)
            .disabled(markets.refreshing)
        }
    }
}

// MARK: Watchlist

private struct MarketsWatchlist: View {
    @ObservedObject private var markets = NotchMarketsService.shared

    var body: some View {
        VStack(spacing: 6) {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 2) {
                    ForEach(markets.symbols, id: \.self) { symbol in
                        MarketsRow(symbol: symbol, selected: symbol == (markets.selectedSymbol ?? markets.orderedQuotes.first?.symbol))
                    }
                }
            }
            MarketsAddField()
        }
    }
}

private struct MarketsRow: View {
    let symbol: String
    let selected: Bool
    @ObservedObject private var markets = NotchMarketsService.shared
    @ObservedObject private var l10n = L10n.shared
    @State private var hovering = false
    private var text: NotchMarketsStrings { FeatureStrings.notchMarkets(l10n.language) }

    var body: some View {
        let quote = markets.quotes[symbol]
        let failed = markets.failures[symbol] != nil
        Button { markets.selectedSymbol = symbol } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(symbol).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        if failed {
                            Circle().fill(.orange).frame(width: 5, height: 5).help(text.staleHint)
                        }
                    }
                    Text(quote?.name ?? (failed ? text.notFound : text.loading))
                        .font(.system(size: 10)).foregroundStyle(.white.opacity(0.45)).lineLimit(1)
                }
                Spacer(minLength: 4)
                if let quote {
                    NotchMarketsSparkline(values: quote.closes, baseline: quote.previousClose,
                                          rising: quote.rising, lineWidth: 1.1)
                        .frame(width: 34, height: 16)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(NotchMarketsSupport.price(quote.price))
                            .font(.system(size: 12, weight: .medium)).monospacedDigit().lineLimit(1)
                            .contentTransition(.numericText(value: quote.price))
                        Text(NotchMarketsSupport.percent(quote.changePercent))
                            .font(.system(size: 10, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(NotchMarketsPalette.tint(quote.rising))
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(NotchMarketsPalette.tint(quote.rising).opacity(0.16), in: Capsule())
                    }
                    .opacity(failed ? 0.6 : 1)
                } else if !failed {
                    ProgressView().controlSize(.mini)
                }
                if hovering {
                    Button { markets.remove(symbol) } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white.opacity(0.5)).frame(width: 18, height: 18)
                            .contentShape(Circle())
                    }
                    .buttonStyle(NotchButtonStyle(cornerRadius: 9))
                    .help(text.remove)
                    .accessibilityLabel(text.remove)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(.white.opacity(selected ? 0.1 : hovering ? 0.05 : 0),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .contextMenu {
            Button(text.moveUp) { markets.move(symbol, by: -1) }
                .disabled(markets.symbols.first == symbol)
            Button(text.moveDown) { markets.move(symbol, by: 1) }
                .disabled(markets.symbols.last == symbol)
            Divider()
            Button(text.remove, role: .destructive) { markets.remove(symbol) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct MarketsAddField: View {
    @ObservedObject private var markets = NotchMarketsService.shared
    @ObservedObject private var l10n = L10n.shared
    @State private var entry = ""
    private var text: NotchMarketsStrings { FeatureStrings.notchMarkets(l10n.language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.45))
                TextField(text.addPlaceholder, text: $entry)
                    .textFieldStyle(.plain).font(.system(size: 12))
                    .onSubmit(submit)
                    .onChange(of: entry) { markets.clearAddError() }
                if markets.adding { ProgressView().controlSize(.mini) }
            }
            .padding(.horizontal, 9).frame(height: 26)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            if let error = markets.addError {
                Text(error).font(.system(size: 10)).foregroundStyle(.orange).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func submit() {
        let input = entry
        guard !input.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        Task { @MainActor in
            if await markets.add(input) { entry = "" }
        }
    }
}

// MARK: Chart

private struct MarketsChartPanel: View {
    @ObservedObject private var markets = NotchMarketsService.shared
    @ObservedObject private var l10n = L10n.shared
    @State private var hovered: MarketCandle?
    private var text: NotchMarketsStrings { FeatureStrings.notchMarkets(l10n.language) }

    var body: some View {
        if let quote = markets.selectedQuote {
            VStack(alignment: .leading, spacing: 6) {
                header(quote)
                if quote.candles.count > 1 {
                    NotchCandleChart(quote: quote, hovered: $hovered)
                } else {
                    Text(text.noChart).font(.system(size: 11)).foregroundStyle(.white.opacity(0.45))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .padding(10)
            .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .onChange(of: quote.symbol) { hovered = nil }
        } else {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func header(_ quote: MarketQuote) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(quote.symbol).font(.system(size: 13, weight: .semibold))
                Text(quote.name).font(.system(size: 10)).foregroundStyle(.white.opacity(0.45)).lineLimit(1)
            }
            Spacer(minLength: 6)
            if let candle = hovered {
                hoverReadout(candle, quote: quote)
            } else {
                VStack(alignment: .trailing, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(NotchMarketsSupport.price(quote.price))
                            .font(.system(size: 15, weight: .semibold)).monospacedDigit()
                            .contentTransition(.numericText(value: quote.price))
                        Text(quote.currency).font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.white.opacity(0.4))
                    }
                    Text(NotchMarketsSupport.signedPrice(quote.change) + "  " + NotchMarketsSupport.percent(quote.changePercent))
                        .font(.system(size: 10, weight: .medium)).monospacedDigit()
                        .foregroundStyle(NotchMarketsPalette.tint(quote.rising))
                }
            }
        }
        .foregroundStyle(.white)
    }

    private func hoverReadout(_ candle: MarketCandle, quote: MarketQuote) -> some View {
        var style = Date.FormatStyle(date: .omitted, time: .shortened).locale(l10n.language.formattingLocale())
        style.timeZone = quote.timeZone
        func pair(_ label: String, _ value: Double) -> Text {
            Text(label + " ").foregroundColor(.white.opacity(0.4))
                + Text(NotchMarketsSupport.price(value) + "  ").foregroundColor(.white.opacity(0.85))
        }
        return VStack(alignment: .trailing, spacing: 1) {
            Text(candle.time.formatted(style)).font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
            (pair(text.open, candle.open) + pair(text.high, candle.high) + pair(text.low, candle.low)
                + Text(text.close + " ").foregroundColor(.white.opacity(0.4))
                + Text(NotchMarketsSupport.price(candle.close)).foregroundColor(NotchMarketsPalette.tint(candle.rising)))
                .font(.system(size: 10, weight: .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}

/// Five-minute candles, the previous close as a dashed rule, and a
/// crosshair under the pointer that names the bar in the header.
struct NotchCandleChart: View {
    let quote: MarketQuote
    @Binding var hovered: MarketCandle?
    @State private var pointer: CGFloat?

    var body: some View {
        GeometryReader { proxy in
            let candles = quote.candles
            let width = proxy.size.width, height = proxy.size.height
            if let range = NotchMarketsSupport.chartRange(candles, previousClose: quote.previousClose) {
                let span = range.upperBound - range.lowerBound
                let y: (Double) -> CGFloat = { height - CGFloat(($0 - range.lowerBound) / span) * height }
                Canvas { context, _ in
                    let slot = width / CGFloat(candles.count)
                    let body = max(1, min(8, slot * 0.62))
                    // The previous close, the day's reference line.
                    var rule = Path()
                    rule.move(to: CGPoint(x: 0, y: y(quote.previousClose)))
                    rule.addLine(to: CGPoint(x: width, y: y(quote.previousClose)))
                    context.stroke(rule, with: .color(.white.opacity(0.25)), style: StrokeStyle(lineWidth: 0.75, dash: [3, 3]))
                    for (index, candle) in candles.enumerated() {
                        let x = (CGFloat(index) + 0.5) * slot
                        let color = NotchMarketsPalette.tint(candle.rising)
                        var wick = Path()
                        wick.move(to: CGPoint(x: x, y: y(candle.high)))
                        wick.addLine(to: CGPoint(x: x, y: y(candle.low)))
                        context.stroke(wick, with: .color(color.opacity(0.85)), lineWidth: 1)
                        let top = y(max(candle.open, candle.close)), bottom = y(min(candle.open, candle.close))
                        let rect = CGRect(x: x - body / 2, y: top, width: body, height: max(1, bottom - top))
                        context.fill(Path(roundedRect: rect, cornerRadius: min(1.5, body / 4)), with: .color(color))
                    }
                    if let pointer, let index = NotchMarketsSupport.candleIndex(at: pointer, width: width, count: candles.count) {
                        let x = (CGFloat(index) + 0.5) * slot
                        var cross = Path()
                        cross.move(to: CGPoint(x: x, y: 0))
                        cross.addLine(to: CGPoint(x: x, y: height))
                        context.stroke(cross, with: .color(.white.opacity(0.35)), lineWidth: 0.75)
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        pointer = location.x
                        let index = NotchMarketsSupport.candleIndex(at: location.x, width: width, count: candles.count)
                        let candle = index.map { candles[$0] }
                        if candle != hovered { hovered = candle }
                    case .ended:
                        pointer = nil; hovered = nil
                    }
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(quote.name)
        .accessibilityValue(NotchMarketsSupport.stripText(quote))
    }
}

// MARK: News

private struct MarketsHeadlinesList: View {
    @ObservedObject private var markets = NotchMarketsService.shared
    @ObservedObject private var l10n = L10n.shared
    private var text: NotchMarketsStrings { FeatureStrings.notchMarkets(l10n.language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let error = markets.newsError {
                Label(message(error), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 10)).foregroundStyle(.orange).lineLimit(1)
            }
            if markets.headlines.isEmpty {
                NotchEmptyView(symbol: "newspaper", message: markets.newsError == nil ? text.loading : text.noHeadlines)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(markets.headlines) { MarketsHeadlineRow(headline: $0) }
                    }
                }
            }
        }
    }

    private func message(_ error: MarketsFeedError) -> String {
        switch error {
        case .invalidAddress: return text.invalidFeed
        case .unavailable: return text.feedUnavailable
        case .unreadable: return text.unreadableFeed
        }
    }
}

private struct MarketsHeadlineRow: View {
    let headline: MarketHeadline
    @State private var hovering = false

    var body: some View {
        Button {
            if let url = headline.url { NSWorkspace.shared.open(url) }
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Circle().fill(.white.opacity(0.3)).frame(width: 4, height: 4).padding(.top, 6)
                Text(headline.title).font(.system(size: 12)).foregroundStyle(.white.opacity(0.88))
                    .lineLimit(2).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if hovering, headline.url != nil {
                    Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.5)).padding(.top, 3)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(.white.opacity(hovering ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(headline.url == nil)
        .onHover { hovering = $0 }
        .help(headline.url?.host ?? "")
    }
}

// MARK: - Settings

struct NotchMarketsSettingsControls: View {
    @ObservedObject private var markets = NotchMarketsService.shared
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(DefaultsKey.notchMarketsEnabled) private var enabled = true
    @AppStorage(DefaultsKey.notchMarketsInIsland) private var inIsland = true
    @AppStorage(DefaultsKey.notchMarketsRotation) private var rotation = NotchMarketsSupport.defaultRotation
    @AppStorage(DefaultsKey.notchMarketsShowsNews) private var showsNews = true
    @AppStorage(DefaultsKey.notchMarketsFeed) private var feed = ""
    @State private var feedDraft = ""
    @State private var entry = ""
    private var text: NotchMarketsStrings { FeatureStrings.notchMarkets(l10n.language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(text.enable, isOn: $enabled)
                .disabled(!AppFeature.notchMarkets.isAvailable)
            Text(text.description).font(.caption).foregroundStyle(.secondary)
            if enabled {
                Toggle(text.inIsland, isOn: $inIsland)
                Text(text.inIslandHint).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text(text.rotation)
                    Slider(value: $rotation, in: NotchMarketsSupport.rotationRange, step: 1)
                    Text(String(format: text.rotationFormat, Int(rotation))).monospacedDigit()
                        .foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
                }
                .disabled(!inIsland)
                watchlist
                Toggle(text.showNews, isOn: $showsNews)
                if showsNews { feedEditor }
                Text(text.sourceNote).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { feedDraft = feed.isEmpty ? NotchMarketsSupport.defaultFeed : feed }
        .onChange(of: enabled) { NotchService.shared.syncWithPreferences() }
        .onChange(of: inIsland) { NotchService.shared.syncWithPreferences() }
        .onChange(of: rotation) { NotchService.shared.syncWithPreferences() }
        .onChange(of: showsNews) { NotchService.shared.syncWithPreferences() }
        .onChange(of: feed) { NotchService.shared.syncWithPreferences() }
    }

    private var watchlist: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text.watchlist).font(.subheadline.weight(.medium))
            VStack(spacing: 0) {
                ForEach(Array(markets.symbols.enumerated()), id: \.element) { index, symbol in
                    HStack(spacing: 8) {
                        Text(symbol).font(.system(.body, design: .monospaced))
                        if let quote = markets.quotes[symbol] {
                            Text(quote.name).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Button { markets.move(symbol, by: -1) } label: { Image(systemName: "chevron.up") }
                            .buttonStyle(.borderless).disabled(index == 0).help(text.moveUp)
                        Button { markets.move(symbol, by: 1) } label: { Image(systemName: "chevron.down") }
                            .buttonStyle(.borderless).disabled(index == markets.symbols.count - 1).help(text.moveDown)
                        Button { markets.remove(symbol) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).help(text.remove)
                    }
                    .padding(.vertical, 4)
                    if index < markets.symbols.count - 1 { Divider() }
                }
            }
            HStack {
                TextField(text.addPlaceholder, text: $entry).textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                    .onChange(of: entry) { markets.clearAddError() }
                Button(text.add, action: add)
                    .disabled(entry.trimmingCharacters(in: .whitespaces).isEmpty || markets.adding)
                if markets.adding { ProgressView().controlSize(.small) }
            }
            .disabled(!NotchMarketsSupport.isEnabled())
            if let error = markets.addError {
                Text(error).font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private var feedEditor: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                TextField(text.feedPlaceholder, text: $feedDraft).textFieldStyle(.roundedBorder)
                    .onSubmit(commitFeed)
                Button(text.resetFeed) {
                    feedDraft = NotchMarketsSupport.defaultFeed; feed = ""
                }
                .disabled(feed.isEmpty)
            }
            Text(NotchMarketsSupport.validatedFeedURL(feedDraft) == nil ? text.invalidFeed : text.feedHint)
                .font(.caption)
                .foregroundStyle(NotchMarketsSupport.validatedFeedURL(feedDraft) == nil ? Color.orange : .secondary)
        }
    }

    private func add() {
        let input = entry
        Task { @MainActor in
            if await markets.add(input) { entry = "" }
        }
    }

    private func commitFeed() {
        let trimmed = feedDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard NotchMarketsSupport.validatedFeedURL(trimmed) != nil else { return }
        feed = trimmed == NotchMarketsSupport.defaultFeed ? "" : trimmed
    }
}
