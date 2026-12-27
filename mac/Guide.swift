import SwiftUI

// The first-launch splash. It only sets the mood. The tour teaches by doing, inside the real window.
struct Welcome: View {
    @EnvironmentObject var m: Library
    static let key = "RelayWelcomeSeen"
    static func due(_ defaults: UserDefaults) -> Bool { !defaults.bool(forKey: key) }

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().interpolation(.high).scaledToFit()
                .frame(width: 196, height: 196).frame(width: 640, height: 312)
                .accessibilityHidden(true)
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
