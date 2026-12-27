import SwiftUI

// The stage follows what is on screen, so cancelling a sheet simply returns to the step before it.
enum TourStage: Int {
    case pick = 1, bring, confirm, resume, openSkills, check, copy, confirmCopy, copied, finish
    static let steps = 8

    @MainActor func text(_ m: Library) -> (title: String, body: String) {
        switch self {
        case .pick: return (L("选一段会话"), L("点一下就能预览。这些都是示例，放心点。"))
        case .bring: return (L("把它带过去"), L("内容就在这里。点按钮，准备在另一个工具里继续。会话目前支持 Codex 和 Claude Code。"))
        case .confirm: return (L("看一眼，再确认"), L("从哪里来、到哪里去、在哪个工程里继续，都写在上面。原来的会话不会改动。"))
        case .resume: return (L("接着聊"), L("复制这条命令，到终端里运行，就能继续刚才的对话。"))
        case .openSkills: return (L("Skills 也能带走"), L("切换到这一页看看。"))
        case .check: return (L("选几个 Skills"), L("可以一次选好几个。先勾两个试试。"))
        case .copy: return (L("一起复制"), L("顶部可以更换来源和目标。这次先用默认的。"))
        case .confirmCopy: return (L("看一眼，再确认"), L("要复制的都列在上面。已有的同名 Skill 不会被覆盖。"))
        case .copied: return (L("复制好了"), L("每一项的结果都在上面。"))
        case .finish: return (L("就是这么简单"), L("刚才用的都是示例，你自己的会话和 Skills 没有任何改动。"))
        }
    }
}

struct TourKey: PreferenceKey {
    static let defaultValue = [Anchor<CGRect>]()
    static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) { value += nextValue() }
}

extension View {
    // Marks a control as the target of the current step.
    func tourTarget(_ active: Bool) -> some View {
        transformAnchorPreference(key: TourKey.self, value: .bounds) { if active { $0.append($1) } }
    }
    func tourRing(_ active: Bool, radius: CGFloat = 8) -> some View {
        overlay { if active { TourRing(radius: radius).padding(-5) } }
    }
}

private struct TourRing: View {
    @Environment(\.accessibilityReduceMotion) private var still
    let radius: CGFloat
    @State private var pulse = false
    var body: some View {
        RoundedRectangle(cornerRadius: radius + 5, style: .continuous).stroke(Color.accent, lineWidth: 2.5)
            .shadow(color: Color.accent.opacity(0.8), radius: pulse ? 11 : 3)
            .opacity(pulse || still ? 1 : 0.6).allowsHitTesting(false).accessibilityHidden(true)
            .onAppear {
                guard !still else { return }
                withAnimation(.easeInOut(duration: 0.95).repeatForever(autoreverses: true)) { pulse = true }
            }
    }
}

private struct TourText: View {
    @EnvironmentObject var m: Library
    let stage: TourStage
    var body: some View {
        let text = stage.text(m)
        VStack(alignment: .leading, spacing: 5) {
            Text(text.title).font(.system(size: 16, weight: .bold)).accessibilityAddTraits(.isHeader)
            Text(text.body).font(.system(size: 13)).foregroundStyle(.secondary).lineSpacing(3)
        }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct TourProgress: View {
    @EnvironmentObject var m: Library
    let stage: TourStage
    var body: some View {
        HStack {
            Text(verbatim: "\(min(stage.rawValue, TourStage.steps)) / \(TourStage.steps)").monospacedDigit().foregroundStyle(.secondary)
            Spacer()
            Button(L("结束导览")) { m.endTour() }.buttonStyle(.plain).foregroundStyle(.secondary)
        }.font(.system(size: 12))
    }
}

// Sheets explain themselves in place, so nothing in the review is covered.
struct TourStrip: View {
    @EnvironmentObject var m: Library
    var body: some View {
        if let stage = m.tourStage {
            VStack(alignment: .leading, spacing: 10) {
                TourText(stage: stage)
                TourProgress(stage: stage)
            }.padding(14).background(Color.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.accent.opacity(0.4)))
        }
    }
}

private struct Hole: Shape {
    let rect: CGRect?
    func path(in bounds: CGRect) -> Path {
        var path = Path(bounds)
        if let rect { path.addRoundedRect(in: rect, cornerSize: CGSize(width: 12, height: 12), style: .continuous) }
        return path
    }
}

// Places the bubble beside the target, wherever it fits, and never on top of it.
private struct Beside: Layout {
    let target: CGRect?
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let bubble = subviews.first else { return }
        let size = bubble.sizeThatFits(.unspecified), gap: CGFloat = 18, edge: CGFloat = 14
        var origin = CGPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2)
        if let t = target {
            if t.maxX + gap + size.width + edge <= bounds.width {
                origin = CGPoint(x: t.maxX + gap, y: t.midY - size.height / 2)
            } else if t.maxY + gap + size.height + edge <= bounds.height {
                origin = CGPoint(x: t.midX - size.width / 2, y: t.maxY + gap)
            } else {
                origin = CGPoint(x: t.midX - size.width / 2, y: t.minY - gap - size.height)
            }
        }
        origin.x = min(max(origin.x, edge), bounds.width - size.width - edge)
        origin.y = min(max(origin.y, edge), bounds.height - size.height - edge)
        bubble.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: ProposedViewSize(size))
    }
}

struct TourOverlay: View {
    @EnvironmentObject var m: Library
    let anchors: [Anchor<CGRect>]

    var body: some View {
        if let stage = m.tourStage {
            GeometryReader { geo in
                let rects = anchors.map { geo[$0] }
                let target = rects.dropFirst().reduce(rects.first) { $0?.union($1) }?.insetBy(dx: -5, dy: -5)
                let hole = Hole(rect: target)
                ZStack {
                    // Only the highlighted control reacts. Everything else waits until the tour ends.
                    hole.fill(Color.black.opacity(0.52), style: FillStyle(eoFill: true))
                        .allowsHitTesting(false).accessibilityHidden(true)
                    // Four plain blocks around the target. A shape with a hole would still catch clicks inside it.
                    ForEach(Array(Self.around(target, in: geo.size).enumerated()), id: \.offset) { _, block in
                        Color.clear.contentShape(Rectangle()).onTapGesture {}
                            .frame(width: block.width, height: block.height).position(x: block.midX, y: block.midY)
                    }.accessibilityHidden(true)
                    if let target {
                        Color.clear.frame(width: target.width - 10, height: target.height - 10)
                            .tourRing(true).id(stage).position(x: target.midX, y: target.midY).allowsHitTesting(false)
                    }
                    // While a page loads its target does not exist yet. Wait instead of jumping around.
                    if stage != .confirm && stage != .confirmCopy && stage != .copied && (target != nil || !m.busy) {
                        Beside(target: target) { bubble(stage) }
                    }
                }.onChange(of: rects, initial: true) { _, now in m.tourTargets = now }
            }
        }
    }

    private static func around(_ target: CGRect?, in size: CGSize) -> [CGRect] {
        let all = CGRect(origin: .zero, size: size)
        guard let t = target?.intersection(all), !t.isNull else { return [all] }
        return [CGRect(x: 0, y: 0, width: size.width, height: t.minY), CGRect(x: 0, y: t.maxY, width: size.width, height: size.height - t.maxY),
                CGRect(x: 0, y: t.minY, width: t.minX, height: t.height), CGRect(x: t.maxX, y: t.minY, width: size.width - t.maxX, height: t.height)]
            .filter { $0.width > 0 && $0.height > 0 }
    }

    private func bubble(_ stage: TourStage) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            TourText(stage: stage)
            if stage == .finish {
                Button { m.endTour() } label: { Text(L("开始使用")).frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            } else { TourProgress(stage: stage) }
        }.padding(18).frame(width: 296)
            .background(Color.panelSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.gray.opacity(0.28)))
            .shadow(color: .black.opacity(0.35), radius: 20, y: 8)
    }
}
