//
//  UsageDetailView.swift
//  AgStatus
//
//  One agent's last 30 days. Local token counts and account-wide plan
//  usage get separate charts on the same UTC day grid.
//
//  The chart is drawn by hand in a Canvas: the Charts framework would raise
//  the deployment target for one screen.
//

import Accessibility
import SwiftUI

// MARK: - Route

/// Navigation value for this screen. Its own type keeps the destination
/// distinct from the board's plain-String session-id destination.
struct UsageDetailRoute: Hashable {
    let source: String
}

// MARK: - Screen

struct UsageDetailView: View {
    @Environment(SessionStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    let source: String

    @State private var detail = UsageDetailData(history: .empty, source: "")
    @State private var lastUpdated: Date?
    @State private var failure: String?
    @State private var loading = false

    private var name: String {
        UsageInfo.displayName(for: source)
    }

    var body: some View {
        Group {
            if lastUpdated != nil || failure != nil {
                content
            } else {
                loadingState
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("\(name) · last \(detail.days.count) days")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.background, for: .navigationBar)
        .task { await load() }
    }

    private var content: some View {
        ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let failure {
                        HistoryLoadNotice(message: failure, lastUpdated: lastUpdated,
                                          loading: loading, retry: load)
                    }
                    if lastUpdated != nil {
                        tokensCard
                        limitsCard
                        if detail.totalTokens > 0 {
                            projectsCard
                                .id(Section.projects)
                        }
                        note
                            .id(Section.note)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .refreshable { await load() }
            #if DEBUG
            .task {
                try? await Task.sleep(for: .milliseconds(300))
                scrollForScreenshots(scroller)
            }
            #endif
        }
    }

    private enum Section: String {
        case projects, note
    }

    #if DEBUG
    /// AGSTATUS_USAGE_SCROLL=projects|note scrolls to that part of the screen
    /// once it is laid out. At the accessibility sizes the chart alone fills a
    /// phone's first screen, and simctl cannot scroll.
    private func scrollForScreenshots(_ scroller: ScrollViewProxy) {
        guard let section = ProcessInfo.processInfo.environment["AGSTATUS_USAGE_SCROLL"]
            .flatMap(Section.init(rawValue:)) else { return }
        scroller.scrollTo(section, anchor: section == .note ? .bottom : .top)
    }
    #endif

    private var loadingState: some View {
        ProgressView()
            .controlSize(.large)
            .tint(Theme.textSecondary)
    }

    /// Replace readings, legend and timestamp together, only on success.
    /// Pull-to-refresh and Retry share the same request.
    private func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }

        let board = store.board
        let windows = store.usage.first { $0.source == source }?.windows ?? []
        do {
            let history: UsageHistory
            if store.isDemo {
                history = DemoData.usageHistory()
            } else if let board {
                history = try await AgStatusAPI.usageHistory(days: UsageHistory.defaultDays, for: board)
            } else {
                throw APIError.unreachable
            }
            guard !Task.isCancelled, board == store.board else { return }
            detail = UsageDetailData(history: history, source: source, windows: windows)
            lastUpdated = Date()
            failure = nil
        } catch {
            guard !Task.isCancelled, board == store.board else { return }
            switch error as? APIError {
            case .boardNotFound:
                failure = "Usage history is unavailable on this server."
            case .rateLimited:
                failure = "Too many requests. Try again in a minute."
            default:
                failure = lastUpdated == nil ? "Couldn’t load usage history." : "Couldn’t refresh usage history."
            }
        }
    }

    /// A card's title: small capitals over what it holds, and a heading for
    /// VoiceOver's rotor, as the board's heads and group labels are.
    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(.caption2, design: .rounded).weight(.bold))
            .kerning(0.6)
            .textCase(.uppercase)
            .foregroundStyle(Theme.textSecondary)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: Usage over time

    private var tokensCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if detail.projects.isEmpty {
                sectionTitle("Daily tokens")
                Text("No token data reported yet.")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
            } else {
                // Give the total its own line before either label truncates.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        sectionTitle("Daily tokens")
                        Spacer(minLength: 0)
                        tokensTotal
                    }
                    .lineLimit(1)
                    VStack(alignment: .leading, spacing: 2) {
                        sectionTitle("Daily tokens")
                        tokensTotal
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                if detail.totalTokens > 0 {
                    UsageChart(detail: detail, name: name, measure: .tokens)
                        .dynamicTypeSize(...UsageChart.largestTextSize)
                }
            }
        }
        .usageCard()
    }

    private var tokensTotal: some View {
        let total = UsageDetailData.fmtTokens(detail.totalTokens)
        return Text(total + " total")
            .font(.system(.subheadline, design: .rounded).weight(.semibold))
            .foregroundStyle(Theme.textPrimary)
            .accessibilityLabel(total + " tokens in total")
    }

    private var limitsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Account plan used")
            if detail.series.isEmpty {
                Text("No plan limits reported yet.")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
            } else {
                FlowRows(spacing: 12, rowSpacing: 6) {
                    ForEach(detail.series) { series in
                        HStack(spacing: 6) {
                            SeriesSwatch(index: series.colorIndex, singleReading: series.isSingleReading)
                            Text(series.label)
                                .font(.system(.caption2, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                // The chart's accessibility descriptor already names each window.
                .accessibilityHidden(true)

                UsageChart(detail: detail, name: name, measure: .limits)
                    .dynamicTypeSize(...UsageChart.largestTextSize)
            }
        }
        .usageCard()
    }

    // MARK: Where the tokens went

    private var projectsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Share of total tokens")
            ForEach(detail.projects) { project in
                projectRow(project)
            }
        }
        .usageCard()
    }

    private func projectRow(_ project: UsageDetailData.Project) -> some View {
        let share = detail.share(of: project)
        let percent = Int((share * 100).rounded())
        return VStack(alignment: .leading, spacing: 4) {
            if typeSize.isAccessibilitySize {
                // At AX3 the figures alone took 190pt of a 375pt phone and cut
                // the name to "inf…pts"; at AX5 in a 320pt window they ran past
                // the card. Where name and figures do not share a line, the
                // name takes its own, whole, and the figures go under it.
                ViewThatFits(in: .horizontal) {
                    projectLine(project, percent: percent)
                    VStack(alignment: .leading, spacing: 2) {
                        projectName(project)
                            .fixedSize(horizontal: false, vertical: true)
                        projectFigures(project, percent: percent)
                    }
                }
            } else {
                projectLine(project, percent: percent)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Theme.raised)
                    // Flat, not a gradient. A bar is a quantity; a gradient
                    // across it implies a second dimension that is not there.
                    // It takes the accent because token spend is not a status —
                    // this used to borrow `planning` blue, which made a chart of
                    // tokens look like a chart of planning.
                    Capsule()
                        .fill(Theme.accent)
                        .frame(width: geo.size.width * share)
                }
            }
            .frame(height: 6)
        }
        .padding(.top, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(project.name): \(UsageDetailData.fmtTokens(project.tokens)) tokens, \(percent) percent"
        )
    }

    /// Name and figures on one line, the name giving way in its middle.
    private func projectLine(_ project: UsageDetailData.Project, percent: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            projectName(project)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            projectFigures(project, percent: percent)
        }
    }

    private func projectName(_ project: UsageDetailData.Project) -> some View {
        Text(project.name)
            .font(.system(.subheadline, design: .rounded))
            .foregroundStyle(Theme.textPrimary)
    }

    /// The figures never give way: they are the numbers.
    private func projectFigures(_ project: UsageDetailData.Project, percent: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(UsageDetailData.fmtTokens(project.tokens))
                .font(.system(.caption, design: .rounded).weight(.bold))
                .monospacedDigit()
                .foregroundStyle(Theme.textPrimary)
            Text("\(percent)%")
                .font(.system(.caption, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Theme.textTertiary)
        }
        .fixedSize()
    }

    // MARK: Note

    private var note: some View {
        Text("Token counts come from local logs. Plan limits apply to the whole account.")
            .font(.footnote)
            .foregroundStyle(Theme.textSecondary)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
    }
}

// MARK: - Chart

/// Two plots with a common UTC day grid and left margin. The same date
/// always falls at the same horizontal position, regardless of the units.
private struct UsageChart: View {
    let detail: UsageDetailData
    let name: String
    let measure: UsageChartDescriptor.Measure

    /// Cap the axis text at AX2 to leave room for the plot. The legend
    /// and the titles keep growing, and VoiceOver has every value from the
    /// chart's own description at any size.
    static let largestTextSize = DynamicTypeSize.accessibility2

    /// How far caption2 has grown at the reader's text size, under that cap:
    /// 1 at the default size, 24/11 at the cap.
    @ScaledMetric(relativeTo: .caption2) private var textScale: CGFloat = 1

    private static let gridPercents = [0, 25, 50, 75, 100]

    /// How far the plot grows with its labels: at half their rate, so the
    /// lines gain room as the text does and the chart still fits a phone's
    /// screen at the cap. A single reading's mark grows with it, so a reader
    /// who enlarges the text can still tell its shape.
    static func growth(textScale: CGFloat) -> CGFloat { 1 + (textScale - 1) / 2 }

    private var plotHeight: CGFloat { 105 * Self.growth(textScale: textScale) }

    /// caption2's line height, 13pt at the default size.
    private var labelLine: CGFloat { 13 * textScale }

    var body: some View {
        Canvas { context, size in
            draw(&context, size: size)
        }
        // The plot; half a label above it, for "100%"; and under it half a
        // label for "0%", a gap, and the dates. `draw` measures the labels and
        // places them to the same sum.
        .frame(height: plotHeight + 2 * labelLine + 5)
        .accessibilityRepresentation { accessibleChart }
    }

    private func draw(_ context: inout GraphicsContext, size: CGSize) {
        let count = detail.days.count
        guard count > 0 else { return }

        // Every label is measured before anything is placed: the insets are
        // whatever the reader's text size makes them.
        let unbounded = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        func width(_ label: GraphicsContext.ResolvedText) -> CGFloat {
            label.measure(in: unbounded).width
        }
        let percentLabels = Self.gridPercents.map { context.resolve(axisText("\($0)%")) }
        let topTokens = context.resolve(axisText(UsageDetailData.fmtTokens(detail.maxTokens)))
        let zeroTokens = context.resolve(axisText("0"))
        let dayLabels = detail.days.map { context.resolve(axisText(UsageDetailData.dayLabel($0))) }
        let lineHeight = zeroTokens.measure(in: unbounded).height
        let widestDay = dayLabels.map(width).max() ?? 0

        // Reserve the wider of both axes on both plots. Allow half a date
        // beyond each edge, and room for a single-reading marker's outline.
        let gap = 8 * Self.growth(textScale: textScale)
        let axisWidth = max(width(topTokens), width(zeroTokens), percentLabels.map(width).max() ?? 0)
        let leading = max(axisWidth + gap, widestDay / 2)
        let trailing = max(gap, widestDay / 2)
        let top = lineHeight / 2 + 1
        let plotWidth = size.width - leading - trailing
        let plotHeight = size.height - top - (lineHeight / 2 + 3 + lineHeight + 1)
        guard plotWidth > 1, plotHeight > 1 else { return }

        let bottom = top + plotHeight
        let last = count - 1
        // A day is a bar's width, at most 24pt however few the days, and the
        // first and last days sit half a bar in from the plot's edges. Centred
        // on the edges, as they were, half a bar ran under the axis labels
        // beside them: into "100%" on a sideways 6.9" phone, and past "53.4M"
        // as well on an iPad, where a bar is 18pt.
        let barWidth = min(24, max(2, (plotWidth / CGFloat(count)) * 0.62))
        let dayStep = last > 0 ? (plotWidth - barWidth) / CGFloat(last) : 0
        func x(_ index: Int) -> CGFloat {
            last == 0 ? leading + plotWidth / 2 : leading + barWidth / 2 + dayStep * CGFloat(index)
        }
        func y(percent: Double) -> CGFloat {
            bottom - plotHeight * min(max(percent, 0), 100) / 100
        }

        // Grid. Only the limit chart has a percentage axis.
        for (percent, label) in zip(Self.gridPercents, percentLabels) {
            let lineY = y(percent: Double(percent))
            var line = Path()
            line.move(to: CGPoint(x: leading, y: lineY))
            line.addLine(to: CGPoint(x: size.width - trailing, y: lineY))
            context.stroke(line, with: .color(Theme.cardBorder), lineWidth: 1)
            if measure == .limits {
                context.draw(label, at: CGPoint(x: leading - gap, y: lineY), anchor: .trailing)
            }
        }

        switch measure {
        case .tokens:
            // Left-hand token axis: the busiest day at the top, zero at the bottom.
            context.draw(topTokens, at: CGPoint(x: leading - gap, y: top), anchor: .trailing)
            context.draw(zeroTokens, at: CGPoint(x: leading - gap, y: bottom), anchor: .trailing)

            // Bars: tokens for the day, scaled to the busiest one.
            let barColor = Theme.accent.opacity(0.85)
            for (index, reading) in detail.tokensPerDay.enumerated() {
                // Missing days stay blank. An explicitly reported zero gets a hairline.
                guard let tokens = reading else { continue }
                let height = max(1, plotHeight * CGFloat(tokens / detail.maxTokens))
                let rect = CGRect(x: x(index) - barWidth / 2,
                                  y: bottom - height,
                                  width: barWidth,
                                  height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(barColor))
            }

        case .limits:
            // Case each line in the card's colour where the lines cross.
            for series in detail.series {
                let color = Theme.seriesColor(series.colorIndex)
                var path = Path()
                var drawn = 0
                var lastPoint = CGPoint.zero
                for (index, value) in series.values.enumerated() {
                    guard let value else { continue }
                    let point = CGPoint(x: x(index), y: y(percent: value))
                    if drawn == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    drawn += 1
                    lastPoint = point
                }
                if drawn == 1 {
                    // A board that only just started recording a window has a
                    // single reading, and a one-point path draws nothing: mark it
                    // with the window's shape (Theme.seriesMarker), cased as a
                    // line is, in its own outline 1.25pt out in the card's colour.
                    let mark = Theme.seriesMarker(series.colorIndex)
                        .path(centredOn: lastPoint, scale: Self.growth(textScale: textScale))
                    context.stroke(mark, with: .color(Theme.card), style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
                    context.fill(mark, with: .color(color))
                } else if drawn > 1 {
                    let style = Theme.seriesStroke(series.colorIndex)
                    context.stroke(path,
                                   with: .color(Theme.card),
                                   style: StrokeStyle(lineWidth: style.lineWidth + 2.5,
                                                      lineCap: .round, lineJoin: .round))
                    context.stroke(path, with: .color(color), style: style)
                }
            }
        }

        // Dates every seventh day — every fourteenth or more once the labels
        // outgrow a week's room — plus the last day when its date clears the
        // one before it.
        let room = widestDay + 10
        let step = dayStep > 0 ? 7 * max(1, Int((room / (7 * dayStep)).rounded(.up))) : 1
        var ticks = Array(stride(from: 0, through: last, by: step))
        if let final = ticks.last, final != last, CGFloat(last - final) * dayStep >= room {
            ticks.append(last)
        }
        let dateY = size.height - 1 - lineHeight / 2
        for index in ticks {
            context.draw(dayLabels[index], at: CGPoint(x: x(index), y: dateY), anchor: .center)
        }
    }

    private func axisText(_ string: String) -> Text {
        Text(string)
            .font(.system(.caption2, design: .rounded))
            .foregroundStyle(Theme.textTertiary)
    }

    // MARK: VoiceOver

    private var accessibleChart: some View {
        let summary = measure == .tokens ? tokensSummary : limitsSummary
        let title = measure == .tokens ? "\(name) tokens per day" : "\(name) plan limit"
        return Text(summary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityChartDescriptor(
                UsageChartDescriptor(measure: measure, detail: detail, title: title, summary: summary)
            )
    }

    private var tokensSummary: String {
        let days = detail.days.count
        guard detail.totalTokens > 0,
              let busiest = detail.tokensPerDay.firstIndex(of: detail.maxTokens)
        else {
            return "\(name) tokens per day over the last \(days) days: none reported."
        }
        return "\(name) tokens per day over the last \(days) days. "
            + "\(UsageDetailData.fmtTokens(detail.totalTokens)) tokens in total; "
            + "the busiest day, \(UsageDetailData.dayLabel(detail.days[busiest])), "
            + "\(UsageDetailData.fmtTokens(detail.maxTokens))."
    }

    /// Each window's latest reading and its highest day, and since when the
    /// board has been recording it where that is inside the range: the lines
    /// start partway because a board only knows the limits it has seen.
    private var limitsSummary: String {
        var parts = ["\(name) plan limit used, by day, over the last \(detail.days.count) days."]
        for series in detail.series {
            let readings = series.values.compactMap { $0 }
            guard let latest = readings.last, let highest = readings.max(),
                  let first = series.values.firstIndex(where: { $0 != nil }) else { continue }
            let since = first > 0 ? ", since \(UsageDetailData.dayLabel(detail.days[first]))" : ""
            parts.append("\(series.label)\(since): "
                         + "\(Int(latest.rounded())) percent at the latest reading, "
                         + "\(Int(highest.rounded())) percent on the highest day.")
        }
        return parts.joined(separator: " ")
    }
}

/// One of the chart's two measures as data, for VoiceOver's Audio Graphs:
/// the tokens as a bar a day, or the limit windows as a line each.
private struct UsageChartDescriptor: AXChartDescriptorRepresentable {
    enum Measure { case tokens, limits }

    let measure: Measure
    let detail: UsageDetailData
    let title: String
    let summary: String

    func makeChartDescriptor() -> AXChartDescriptor {
        let days = detail.days.map(UsageDetailData.dayLabel)
        let xAxis = AXCategoricalDataAxisDescriptor(title: "Day", categoryOrder: days)
        switch measure {
        case .tokens:
            let tokens = AXDataSeriesDescriptor(
                name: "Tokens",
                isContinuous: false,
                dataPoints: zip(days, detail.tokensPerDay).compactMap { day, tokens in
                    tokens.map { AXDataPoint(x: day, y: $0) }
                }
            )
            let yAxis = AXNumericDataAxisDescriptor(title: "Tokens",
                                                    range: 0...detail.maxTokens,
                                                    gridlinePositions: []) {
                UsageDetailData.fmtTokens($0) + " tokens"
            }
            return AXChartDescriptor(title: title, summary: summary, xAxis: xAxis, yAxis: yAxis,
                                     additionalAxes: [], series: [tokens])
        case .limits:
            let lines = detail.series.map { series in
                AXDataSeriesDescriptor(
                    name: series.label,
                    isContinuous: true,
                    dataPoints: zip(days, series.values).compactMap { day, value in
                        value.map { AXDataPoint(x: day, y: $0) }
                    }
                )
            }
            let yAxis = AXNumericDataAxisDescriptor(title: "Plan limit used",
                                                    range: 0...100,
                                                    gridlinePositions: [0, 25, 50, 75, 100]) {
                "\(Int($0.rounded())) percent"
            }
            return AXChartDescriptor(title: title, summary: summary, xAxis: xAxis, yAxis: yAxis,
                                     additionalAxes: [], series: lines)
        }
    }

    /// A refresh brings new days and readings: take them all.
    func updateChartDescriptor(_ descriptor: AXChartDescriptor) {
        let fresh = makeChartDescriptor()
        descriptor.title = fresh.title
        descriptor.summary = fresh.summary
        descriptor.xAxis = fresh.xAxis
        descriptor.yAxis = fresh.yAxis
        descriptor.series = fresh.series
    }
}

/// A limit line's key: a sample of the line drawn exactly as the chart draws
/// it — colour, width and pattern — so key and line match by shape as well
/// as by hue. While the window has a single reading the chart marks it
/// rather than drawing a line, and the key is that mark, without the casing,
/// which on the card it sits on draws nothing.
private struct SeriesSwatch: View {
    let index: Int
    let singleReading: Bool

    var body: some View {
        if singleReading {
            // Capped where the chart's labels are, as its marks are.
            MarkKey(index: index)
                .dynamicTypeSize(...UsageChart.largestTextSize)
        } else {
            Canvas { context, size in
                let style = Theme.seriesStroke(index)
                let length = Self.sampleLength(style, within: size.width)
                let start = (size.width - length) / 2 + style.lineWidth / 2
                var line = Path()
                line.move(to: CGPoint(x: start, y: size.height / 2))
                line.addLine(to: CGPoint(x: start + length - style.lineWidth, y: size.height / 2))
                context.stroke(line, with: .color(Theme.seriesColor(index)), style: style)
            }
            .frame(width: 26, height: 6)
        }
    }

    /// How long a sample reads, caps included: as many whole marks of the
    /// pattern as fit, so no key ends in a stub that reads as another
    /// pattern — a long dash cut short is a dash.
    static func sampleLength(_ style: StrokeStyle, within width: CGFloat) -> CGFloat {
        guard !style.dash.isEmpty else { return width }
        var along: CGFloat = 0
        var length: CGFloat = style.lineWidth
        for step in 0..<64 {
            let segment = style.dash[step % style.dash.count]
            if step.isMultiple(of: 2) {
                guard along + segment + style.lineWidth <= width else { break }
                length = along + segment + style.lineWidth
            }
            along += segment
        }
        return length
    }
}

/// A single reading's key: 12pt at the default text size, growing as the
/// chart's marks do, so key and mark stay one size.
private struct MarkKey: View {
    let index: Int

    @ScaledMetric(relativeTo: .caption2) private var textScale: CGFloat = 1

    var body: some View {
        let scale = UsageChart.growth(textScale: textScale)
        Canvas { context, size in
            let marker = Theme.seriesMarker(index)
            let centre = CGPoint(x: size.width / 2, y: size.height / 2 + marker.centreBelowMiddle * scale)
            context.fill(marker.path(centredOn: centre, scale: scale), with: .color(Theme.seriesColor(index)))
        }
        .frame(width: 12 * scale, height: 12 * scale)
    }
}

/// Its children in rows, left to right, starting a row wherever the next
/// would not fit. Each is offered its own width, or the row's whole width
/// where its own is more, so long model names can wrap at larger sizes.
private struct FlowRows: Layout {
    let spacing: CGFloat
    let rowSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = arrange(width: bounds.width, subviews: subviews).frames
        for (subview, frame) in zip(subviews, frames) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(width: CGFloat?, subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        let limit = width ?? .infinity
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let ideal = subview.sizeThatFits(.unspecified)
            let size = ideal.width <= limit
                ? ideal
                : subview.sizeThatFits(ProposedViewSize(width: limit, height: nil))
            if x > 0, x + size.width > limit {
                x = 0
                y += rowHeight + rowSpacing
                rowHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            widest = max(widest, x + size.width)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return (CGSize(width: widest, height: y + rowHeight), frames)
    }
}

// MARK: - Derived data

/// Everything the screen draws, worked out once per load: the day grid, the
/// tokens on each of those days, each limit window sampled onto the same grid,
/// and the per-project totals beside it.
struct UsageDetailData {

    struct Series: Identifiable {
        let windowId: String
        let label: String
        /// One value per day; nil for days before the series started.
        let values: [Double?]
        let colorIndex: Int

        var id: String { "\(colorIndex)/\(windowId)" }

        /// A single day's reading, on the first day the board recorded the
        /// window: the chart marks it rather than drawing a line.
        var isSingleReading: Bool { values.lazy.filter { $0 != nil }.count == 1 }
    }

    struct Project: Identifiable {
        let name: String
        let tokens: Double

        var id: String { name }
    }

    /// UTC days, oldest first, "YYYY-MM-DD".
    let days: [String]
    /// A day with no report is different from an explicit zero.
    let tokensPerDay: [Double?]
    let series: [Series]
    let projects: [Project]
    /// Never zero, so bar heights are always divisible.
    let maxTokens: Double
    let totalTokens: Double

    func share(of project: Project) -> Double {
        guard totalTokens > 0 else { return 0 }
        return min(1, project.tokens / totalTokens)
    }

    init(history: UsageHistory, source: String, windows: [UsageWindow] = []) {
        let days = UsageHistory.dayRange(history.days)
        var indexOfDay: [String: Int] = [:]
        for (index, day) in days.enumerated() { indexOfDay[day] = index }

        var tokensPerDay = [Double?](repeating: nil, count: days.count)
        var totalsByProject: [String: Double] = [:]
        var projectOrder: [String] = []
        for row in history.projects where row.source == source {
            // The server's rolling interval can include the day just before
            // this grid. A project's numerator must cover the same days as
            // the overall denominator and the bars.
            guard let index = indexOfDay[row.day] else { continue }
            tokensPerDay[index] = (tokensPerDay[index] ?? 0) + row.tokens
            if totalsByProject[row.project] == nil { projectOrder.append(row.project) }
            totalsByProject[row.project, default: 0] += row.tokens
        }

        let ranks = Dictionary(uniqueKeysWithValues: projectOrder.enumerated().map { ($1, $0) })
        let projects = totalsByProject
            .map { Project(name: $0.key, tokens: $0.value) }
            // Biggest spender first; first seen wins a tie, so the order is
            // stable across refreshes (Swift's sort is not).
            .sorted { ($0.tokens, ranks[$1.name] ?? 0) > ($1.tokens, ranks[$0.name] ?? 0) }

        self.days = days
        self.tokensPerDay = tokensPerDay
        self.series = history.history
            .filter { $0.source == source }
            .enumerated()
            .compactMap { index, series in
                let values = UsageHistory.sampleSeries(series.points, onto: days)
                guard values.contains(where: { $0 != nil }) else { return nil }
                let label = windows.first { $0.id == series.windowId }?.label
                return Series(windowId: series.windowId,
                              label: Self.windowLabel(id: series.windowId, reported: label),
                              values: values, colorIndex: index)
            }
        self.projects = projects
        let reported = tokensPerDay.compactMap { $0 }
        self.maxTokens = max(1, reported.max() ?? 0)
        self.totalTokens = reported.reduce(0, +)
    }

    /// The board's label is authoritative. Historical windows can outlive
    /// their current usage report, leaving only an id such as "week_fable".
    static func windowLabel(id: String, reported: String?) -> String {
        if let label = reported?.trimmingCharacters(in: .whitespacesAndNewlines),
           !label.isEmpty, label != id { return label }
        let words = id.split(separator: "_")
        guard let first = words.first else { return "Plan limit" }
        let period: String
        switch first {
        case "session": period = "Session"
        case "week": period = "Weekly"
        default: return words.joined(separator: " ").capitalized
        }
        let model = words.dropFirst().map { $0 == "gpt" ? "GPT" : $0.capitalized }.joined(separator: " ")
        return model.isEmpty ? period : "\(period) (\(model))"
    }

    /// "1.2B", "3.4M", "12K", "907" — the web dashboard's fmtTokens.
    static func fmtTokens(_ tokens: Double) -> String {
        guard tokens.isFinite else { return "0" }
        if tokens >= 1e9 { return String(format: "%.1fB", tokens / 1e9) }
        if tokens >= 1e6 { return String(format: "%.1fM", tokens / 1e6) }
        if tokens >= 1e3 { return "\(Int((tokens / 1e3).rounded()))K" }
        return "\(Int(tokens.rounded()))"
    }

    /// "9 Aug" — a UTC day in the reader's own short date order, mirroring the
    /// web's toLocaleDateString(undefined, { month: 'short', day: 'numeric' }).
    static func dayLabel(_ day: String) -> String {
        let millis = UsageHistory.dayStartMillis(day)
        guard millis > 0 else { return day }
        return dayLabelFormatter.string(from: Date(timeIntervalSince1970: Double(millis) / 1000))
    }

    private static let dayLabelFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.setLocalizedDateFormatFromTemplate("d MMM")
        return formatter
    }()
}

// MARK: - History recovery

/// Shared by the usage and session timelines. On a refresh failure, the
/// timestamp belongs to the last successful reading still on the screen.
struct HistoryLoadNotice: View {
    let message: String
    let lastUpdated: Date?
    let loading: Bool
    let retry: () async -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.headline)
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let lastUpdated {
                Text("Last updated \(lastUpdated.formatted(date: .abbreviated, time: .shortened))")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
            }
            Button {
                Task { await retry() }
            } label: {
                Text(loading ? "Retrying…" : "Retry")
                    .frame(minHeight: 44)
                    .font(.headline)
            }
            .buttonStyle(.borderless)
            .tint(Theme.accent)
            .disabled(loading)
        }
        .usageCard()
    }
}

// MARK: - Card chrome

private extension View {
    /// The board's card treatment, so this screen matches the usage block it
    /// was opened from.
    func usageCard() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Theme.cardBorder)
            )
    }
}
