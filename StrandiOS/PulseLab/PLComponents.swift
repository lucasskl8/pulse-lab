import StrandDesign
import SwiftUI
import UIKit

/// The lab-notebook background: near-black with a faint 22 pt grid.
struct PLGrid: View {
    var body: some View {
        Canvas { ctx, size in
            var path = Path()
            for x in stride(from: CGFloat(0), through: size.width, by: 22) { path.addRect(CGRect(x: x, y: 0, width: 1, height: size.height)) }
            for y in stride(from: CGFloat(0), through: size.height, by: 22) { path.addRect(CGRect(x: 0, y: y, width: size.width, height: 1)) }
            ctx.fill(path, with: .color(PL.grid))
        }
        .background(PL.bg)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// A Pulse Lab tab page: small line over a big title, an optional trailing control, then the cards.
struct PLPage<Trailing: View, Content: View>: View {
    let overline: String
    let title: String
    var refresh: (() async -> Void)?
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content
    @EnvironmentObject private var state: PLState

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: PL.gap) {
                    if !title.isEmpty { PLHeader(overline: overline, title: title) { trailing } }
                    content
                }
                .padding(.horizontal, PL.pagePadding)
                .padding(.top, 4)
                .padding(.bottom, 24)
                .id("top")
                #if DEBUG
                Color.clear.frame(height: 1).id("end")
                #endif
            }
            #if DEBUG
            // `--pl-end` shows the bottom of each page, for simulator screenshots.
            .task {
                guard CommandLine.arguments.contains("--pl-end") else { return }
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                proxy.scrollTo("end", anchor: .bottom)
            }
            #endif
            .scrollIndicators(.hidden)
            .refreshable { await refresh?() }
            .onChange(of: state.scrollTop) { _, _ in withAnimation { proxy.scrollTo("top", anchor: .top) } }
            .onChange(of: state.guide) { _, step in
                guard let step, PLGuide.steps.indices.contains(step) else { return }
                let id = PLGuide.steps[step].target
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { withAnimation { proxy.scrollTo(id, anchor: .center) } }
            }
        }
        .background(PLGrid())
        // Keeps scrolled cards from running through the clock and battery.
        .overlay(alignment: .top) { Color.clear.frame(height: 0).background(PL.bg.ignoresSafeArea(edges: .top)) }
        .toolbar(.hidden, for: .navigationBar)
    }
}

extension PLPage where Trailing == EmptyView {
    init(overline: String, title: String, refresh: (() async -> Void)? = nil, @ViewBuilder content: () -> Content) {
        self.init(overline: overline, title: title, refresh: refresh, trailing: { EmptyView() }, content: content)
    }
}

struct PLHeader<Trailing: View>: View {
    let overline: String
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: overline).font(PL.font(13)).foregroundStyle(PL.mute)
                Text(verbatim: title).font(PL.font(27, .bold)).tracking(-0.5).foregroundStyle(PL.ink)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 2)
        .padding(.top, 8)
        .padding(.bottom, 3)
    }
}

/// The two round chevrons that step through days.
struct PLStepper: View {
    let canGoBack: Bool
    let canGoForward: Bool
    let what: String
    let step: (Int) -> Void

    var body: some View {
        HStack(spacing: 6) {
            PLRoundButton(icon: "chevron.left", label: "Previous \(what)") { step(-1) }
                .disabled(!canGoBack).opacity(canGoBack ? 1 : 0.3)
            PLRoundButton(icon: "chevron.right", label: "Next \(what)") { step(1) }
                .disabled(!canGoForward).opacity(canGoForward ? 1 : 0.3)
        }
    }
}

struct PLRoundButton: View {
    let icon: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(PL.ink)
                .frame(width: 36, height: 36)
                .background(Circle().fill(PL.card))
                .overlay(Circle().strokeBorder(PL.line))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: label))
    }
}

/// The standard card, with an optional title row: muted title on the left, ink value on the right.
struct PLCard<Content: View>: View {
    var title: String = ""
    var value: String = ""
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !title.isEmpty { PLCardTitle(title: title, value: value) }
            content
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .plSurface()
    }
}

struct PLCardTitle: View {
    let title: String
    var value: String = ""

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: title).font(PL.font(13.5, .semibold)).foregroundStyle(PL.mute)
            Spacer(minLength: 4)
            if !value.isEmpty {
                Text(verbatim: value).font(PL.font(13.5, .semibold)).foregroundStyle(PL.ink)
                    .multilineTextAlignment(.trailing)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

extension View {
    func plSurface(_ fill: Color = PL.card, radius: CGFloat = PL.cardRadius, border: Color = PL.line) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(border))
    }

    /// The small muted explanation under a control.
    func plSmall() -> some View { font(PL.font(12.5)).foregroundStyle(PL.mute).fixedSize(horizontal: false, vertical: true) }

    /// Running text inside a card.
    func plNote() -> some View { font(PL.font(13.5)).foregroundStyle(PL.note).fixedSize(horizontal: false, vertical: true) }
}

/// The day's recovery as one large glowing ring. `note` marks the score as an estimate and says why.
struct PLRecoveryRing: View {
    let score: Double?
    var note: String?

    var body: some View {
        let value = score.map { $0.rounded() }
        let color = value.map(PL.recovery) ?? PL.mute
        let arc = Circle().trim(from: 0, to: min(1, max(0, (value ?? 0) / 100)))
        let fill = LinearGradient(colors: [color, PL.glowEnd(value ?? 0)], startPoint: .topTrailing, endPoint: .bottomLeading)
        VStack(spacing: 8) {
            ZStack {
                Circle().stroke(PL.track, lineWidth: 15)
                Group {
                    arc.stroke(fill, style: StrokeStyle(lineWidth: 15, lineCap: .round)).blur(radius: 13).opacity(0.65)
                    arc.stroke(fill, style: StrokeStyle(lineWidth: 15, lineCap: .round))
                }
                .rotationEffect(.degrees(-90))
                .opacity(value == nil ? 0 : 1)
                .animation(.easeOut(duration: 0.5), value: value)
                VStack(spacing: 0) {
                    Text(verbatim: value.map { "\(note == nil ? "" : "~")\(Int($0))%" } ?? "–")
                        .font(PL.fixed(46, .heavy)).tracking(-1).foregroundStyle(PL.ink)
                    Text(verbatim: "Recovery").font(PL.fixed(14, .medium)).foregroundStyle(PL.mute)
                    if note != nil { Text(verbatim: "Estimate").font(PL.fixed(12.5, .bold)).foregroundStyle(PL.warn).padding(.top, 3) }
                }
            }
            .frame(width: 184, height: 184)
            .padding(.vertical, 16)
            if let note {
                Text(verbatim: note).plSmall().multilineTextAlignment(.center).padding(.horizontal, 12)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Recovery " + (value.map { "\(Int($0))%" } ?? "not available") + (note.map { ", estimate. \($0)" } ?? "")))
    }
}

/// Card with one number over a progress bar.
struct PLBarCard: View {
    let title: String
    let value: String
    let fraction: Double
    let color: Color

    var body: some View {
        PLCard(title: title) {
            Text(verbatim: value).font(PL.font(24, .bold)).tracking(-0.4).foregroundStyle(PL.ink).lineLimit(1).minimumScaleFactor(0.6)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(PL.track)
                    Capsule().fill(color).frame(width: geo.size.width * min(1, max(0, fraction)))
                }
            }
            .frame(height: 6)
            .accessibilityHidden(true)
        }
    }
}

/// A dot that beats while live heart rate comes in. Holds still when motion is reduced.
struct PLPulseDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var motion = NoopMotionState.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let big = !motion.poseStill(reduceMotion) && Int(context.date.timeIntervalSinceReferenceDate * 2) % 2 == 0
            Circle().fill(PL.bad).frame(width: 9, height: 9)
                .scaleEffect(big ? 1.3 : 1)
                .animation(.easeInOut(duration: 0.4), value: big)
        }
        .frame(width: 14, height: 14)
        .accessibilityHidden(true)
    }
}

/// A row of equal inset tiles: big value over a small label.
struct PLTiles: View {
    struct Item: Identifiable {
        let value: String
        let label: String
        /// +1 draws an up mark, -1 a down mark.
        var trend: Int = 0
        var id: String { label }
        init(_ value: String, _ label: String, trend: Int = 0) { self.value = value; self.label = label; self.trend = trend }
    }
    let items: [Item]
    init(_ items: [Item]) { self.items = items }

    var body: some View {
        HStack(spacing: 8) {
            ForEach(items) { item in
                VStack(spacing: 2) {
                    HStack(spacing: 5) {
                        Text(verbatim: item.value).font(PL.font(19, .bold)).foregroundStyle(PL.ink).lineLimit(1).minimumScaleFactor(0.6)
                        if item.trend != 0 {
                            Text(verbatim: item.trend > 0 ? "▲" : "▼").font(PL.font(12)).foregroundStyle(item.trend > 0 ? PL.mint : PL.bad)
                        }
                    }
                    Text(verbatim: item.label).font(PL.font(11.5)).foregroundStyle(PL.mute).lineLimit(1).minimumScaleFactor(0.7)
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(PL.card2))
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// Card with one big number, for the two-up rows.
struct PLBigCard: View {
    let title: String
    let value: String
    var unit = ""
    var detail = ""
    var detailColor: Color = PL.mute

    var body: some View {
        PLCard(title: title) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(verbatim: value).font(PL.font(30, .bold)).tracking(-0.6).foregroundStyle(PL.ink).lineLimit(1).minimumScaleFactor(0.6)
                if !unit.isEmpty { Text(verbatim: unit).font(PL.font(14, .medium)).foregroundStyle(PL.mute) }
            }
            if !detail.isEmpty { Text(verbatim: detail).font(PL.font(12.5)).foregroundStyle(detailColor).lineLimit(1).minimumScaleFactor(0.8) }
            Spacer(minLength: 0)
        }
    }
}

struct PLButtonStyle: ButtonStyle {
    enum Kind { case mint, ghost, strava, stop }
    var kind: Kind = .mint
    var full = true
    var height: CGFloat = 46
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let fill: Color = switch kind { case .mint: PL.mint; case .ghost: PL.card2; case .strava: PL.strava; case .stop: PL.bad }
        let text: Color = switch kind { case .mint: PL.onMint; case .ghost: PL.ink; case .strava, .stop: .white }
        configuration.label
            .font(PL.font(height < 44 ? 13 : 15, .bold))
            .foregroundStyle(text)
            .multilineTextAlignment(.center)
            .padding(.horizontal, height < 44 ? 11 : 14)
            .frame(maxWidth: full ? .infinity : nil, minHeight: height)
            .background(shape.fill(fill))
            .overlay { if kind == .ghost { shape.strokeBorder(PL.lineStrong) } }
            .contentShape(shape)
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
    }
}

extension ButtonStyle where Self == PLButtonStyle {
    static var plMint: PLButtonStyle { PLButtonStyle() }
    static var plGhost: PLButtonStyle { PLButtonStyle(kind: .ghost) }
}

/// Segmented control in the Pulse Lab look.
struct PLSegment<Value: Hashable>: View {
    let options: [(value: Value, label: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { i in
                let on = options[i].value == selection
                Button { selection = options[i].value } label: {
                    Text(verbatim: options[i].label)
                        .font(PL.font(13)).foregroundStyle(on ? PL.ink : PL.mute)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(on ? PL.selected : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .plSurface(radius: 12)
    }
}

/// Colour key under a chart.
struct PLLegend: View {
    let items: [(color: Color, label: String)]

    var body: some View {
        PLFlow(spacing: 10) {
            ForEach(items.indices, id: \.self) { i in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 3).fill(items[i].color).frame(width: 9, height: 9)
                    Text(verbatim: items[i].label).font(PL.font(12)).foregroundStyle(PL.mute)
                }
            }
        }
    }
}

/// Labels spread along the bottom of a chart.
struct PLAxis: View {
    let labels: [String]

    var body: some View {
        HStack {
            ForEach(labels.indices, id: \.self) { i in
                if i > 0 { Spacer(minLength: 4) }
                Text(verbatim: labels[i]).font(PL.font(12)).foregroundStyle(PL.mute)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Wraps its children onto new lines, left to right.
struct PLFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = place(width: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: proposal.width ?? rows.width, height: rows.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = place(width: bounds.width, subviews: subviews)
        for (i, p) in result.points.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: .unspecified)
        }
    }

    private func place(width: CGFloat, subviews: Subviews) -> (points: [CGPoint], width: CGFloat, height: CGFloat) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += row + spacing; row = 0 }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return (points, widest, y + row)
    }
}

/// A line over time with optional shaded bands behind it. Breaks where samples are missing.
struct PLLineChart: View {
    struct Band { let from: Int; let to: Int; let color: Color; var opacity = 0.2 }
    /// Unix seconds and value, oldest first.
    let points: [(ts: Int, value: Double)]
    let range: ClosedRange<Int>
    var color: Color = PL.bad
    var bands: [Band] = []
    /// A gap longer than this many seconds breaks the line.
    var maxGap = 1800
    var height: CGFloat = 110
    var padding = 5.0

    var body: some View {
        if points.count < 2 {
            Text(verbatim: "No data for this period yet.").plSmall()
                .frame(maxWidth: .infinity, minHeight: height, alignment: .center)
        } else {
            Canvas { ctx, size in
                let lo = (points.map(\.value).min() ?? 0) - padding, hi = (points.map(\.value).max() ?? 1) + padding
                let span = Double(max(1, range.upperBound - range.lowerBound))
                func x(_ ts: Int) -> CGFloat { size.width * CGFloat(Double(ts - range.lowerBound) / span) }
                for b in bands {
                    let a = max(b.from, range.lowerBound), z = min(b.to, range.upperBound)
                    guard z > a else { continue }
                    ctx.fill(Path(CGRect(x: x(a), y: 0, width: max(1, x(z) - x(a)), height: size.height)), with: .color(b.color.opacity(b.opacity)))
                }
                var path = Path()
                var last: Int?
                for p in points {
                    let pt = CGPoint(x: x(p.ts), y: size.height * CGFloat(1 - (p.value - lo) / max(0.001, hi - lo)))
                    if let last, p.ts - last <= maxGap { path.addLine(to: pt) } else { path.move(to: pt) }
                    last = p.ts
                }
                ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            }
            .frame(height: height)
            .accessibilityHidden(true)
        }
    }
}

/// Inset row used for foods, plan lines and lists inside a card.
struct PLInset<Content: View>: View {
    var highlighted = false
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(.vertical, 9)
            .padding(.horizontal, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(PL.card2))
            .overlay { if highlighted { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(PL.mint) } }
    }
}

/// "−  value  +" row.
struct PLAdjust: View {
    let label: String
    let value: String
    var width: CGFloat = 44
    let change: (Int) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(verbatim: label).font(PL.font(15)).foregroundStyle(PL.ink)
            Spacer(minLength: 4)
            PLRoundButton(icon: "minus", label: "Less \(label)") { change(-1) }
            Text(verbatim: value).font(PL.mono(15)).foregroundStyle(PL.ink).frame(minWidth: width)
            PLRoundButton(icon: "plus", label: "More \(label)") { change(1) }
        }
    }
}

/// Bottom sheet frame: grab handle, title, scrolling content.
struct PLSheetPage<Content: View>: View {
    let title: String
    var subtitle = ""
    @ViewBuilder var content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: title).font(PL.font(18, .bold)).foregroundStyle(PL.ink).accessibilityAddTraits(.isHeader)
                    if !subtitle.isEmpty { Text(verbatim: subtitle).font(PL.font(15)).foregroundStyle(PL.mute).fixedSize(horizontal: false, vertical: true) }
                }
                content
                Button { dismiss() } label: { Text(verbatim: "Close") }.buttonStyle(.plGhost).padding(.top, 4)
            }
            .padding(.horizontal, 18)
            .padding(.top, 26)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(PL.sheet.ignoresSafeArea())
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(26)
        .preferredColorScheme(.dark)
    }
}

/// The app's own mark drawn as the tab icons are: 24-unit strokes.
struct PLIcon: Shape {
    let tab: PLTab

    func path(in rect: CGRect) -> Path {
        var p = Path()
        func m(_ x: Double, _ y: Double) { p.move(to: CGPoint(x: x, y: y)) }
        func l(_ x: Double, _ y: Double) { p.addLine(to: CGPoint(x: x, y: y)) }
        func arc(_ x: Double, _ y: Double, _ r: Double, _ a: Double, _ b: Double, _ clockwise: Bool) {
            p.addArc(center: CGPoint(x: x, y: y), radius: r, startAngle: .degrees(a), endAngle: .degrees(b), clockwise: clockwise)
        }
        switch tab {
        case .today: p.addEllipse(in: CGRect(x: 4, y: 4, width: 16, height: 16))
        case .sleep:
            // Two circles of radius 8: the bite, then the outer edge.
            m(20, 14.5); arc(16.856, 7.144, 8, 66.9, 203.1, false); arc(12.644, 11.356, 8, 246.9, 23.1, true)
            p.closeSubpath()
        case .food:
            m(4, 3); l(4, 11); arc(7, 11, 3, 180, 0, true); l(10, 3); m(7, 3); l(7, 21)
            m(17, 21); l(17, 3); p.addQuadCurve(to: CGPoint(x: 13.5, y: 10), control: CGPoint(x: 13.7, y: 5)); p.addQuadCurve(to: CGPoint(x: 17, y: 14), control: CGPoint(x: 13.6, y: 13.6))
        case .ski:
            m(3, 20); l(21, 14); p.addEllipse(in: CGRect(x: 11.5, y: 3, width: 3, height: 3)); m(8, 15); l(11, 10); l(15, 12); l(17, 8)
        case .gym:
            m(6, 7); l(6, 17); m(18, 7); l(18, 17); m(3, 10); l(3, 14); m(21, 10); l(21, 14); m(6, 12); l(18, 12)
        case .trends: m(3, 17); l(9, 11); l(13, 15); l(21, 7); m(15, 7); l(21, 7); l(21, 13)
        case .lab:
            m(9, 3); l(15, 3); m(10, 3); l(10, 9); l(4.5, 19); p.addQuadCurve(to: CGPoint(x: 5.8, y: 21), control: CGPoint(x: 4.2, y: 20.8)); l(18.2, 21)
            p.addQuadCurve(to: CGPoint(x: 19.5, y: 19), control: CGPoint(x: 19.8, y: 20.8)); l(14, 9); l(14, 3); m(7, 15); l(17, 15)
        }
        return p.applying(CGAffineTransform(scaleX: rect.width / 24, y: rect.height / 24))
    }
}

struct PLTabIcon: View {
    let tab: PLTab
    var size: CGFloat = 22

    var body: some View {
        PLIcon(tab: tab).stroke(style: StrokeStyle(lineWidth: 1.8 * size / 24, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
