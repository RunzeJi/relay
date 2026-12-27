import SwiftUI

// The first-launch splash. It only sets the mood. The tour teaches by doing, inside the real window.
struct Welcome: View {
    @EnvironmentObject var m: Library
    static let key = "RelayWelcomeSeen"
    static func due(_ defaults: UserDefaults) -> Bool { !defaults.bool(forKey: key) }

    var body: some View {
        VStack(spacing: 0) {
            HarnessWall().frame(width: 640, height: 312).clipped()
                .overlay(alignment: .bottom) {
                    LinearGradient(colors: [Color.panelSurface.opacity(0), Color.panelSurface], startPoint: .top, endPoint: .bottom).frame(height: 120)
                }.accessibilityHidden(true)
            VStack(spacing: 11) {
                Text(L("在你喜欢的工具之间自由切换")).font(.system(size: 28, weight: .bold)).accessibilityAddTraits(.isHeader)
                Text(L("换个地方，接着聊。你的 Skills 也能一起带走。"))
                    .font(.system(size: 15)).foregroundStyle(.secondary)
            }.multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 40)
            Spacer(minLength: 0)
            VStack(spacing: 13) {
                Button { m.startTour() } label: {
                    Text(L("带我走一遍")).font(.system(size: 15, weight: .semibold)).frame(width: 210, height: 26)
                }.buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction).disabled(m.tourStarting)
                Button(L("直接开始")) { m.guide = false }.buttonStyle(.plain).foregroundStyle(.secondary)
                    .keyboardShortcut(.cancelAction).disabled(m.tourStarting)
            }.padding(.bottom, 28)
        }.frame(width: 640, height: 530).background(Color.panelSurface)
    }
}

// Every client has the same tile. The camera drifts over a repeating wall, so the loop has no seam.
private struct HarnessWall: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var drift = false
    private static let step: CGFloat = 112
    private static let columns = Harness.all.count
    // Shifting each row by two makes the pattern repeat after three rows.
    private static let rows = 3

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<(Self.rows * 3), id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<(Self.columns * 3), id: \.self) { column in
                        let id = Harness.all[(column + row * 2) % Self.columns].id
                        AgentMark(id: id, size: 46).frame(width: 92, height: 92)
                            .background(Color.fileSurface, in: RoundedRectangle(cornerRadius: 23, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 23, style: .continuous).stroke(Color.gray.opacity(0.2)))
                            .shadow(color: .black.opacity(0.1), radius: 7, y: 3)
                            .frame(width: Self.step, height: Self.step)
                    }
                }
            }
        }.fixedSize()
            .drawingGroup()  // Flatten once. Only the finished picture moves.
            .offset(x: drift ? -Self.step * CGFloat(Self.columns) / 2 : Self.step * CGFloat(Self.columns) / 2,
                    y: drift ? -Self.step * CGFloat(Self.rows) / 2 : Self.step * CGFloat(Self.rows) / 2)
            .rotationEffect(.degrees(-9))
            .frame(width: 640, height: 312)
            .onAppear {
                guard !still else { return }
                withAnimation(.linear(duration: 75).repeatForever(autoreverses: false)) { drift = true }
            }
    }
}
