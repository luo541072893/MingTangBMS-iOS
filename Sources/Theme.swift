import SwiftUI

// MARK: - 深海蓝紫科技风主题
enum Theme {
    static let bgTop = Color(red: 0.039, green: 0.059, blue: 0.118)      // #0a0f1e
    static let bgMid = Color(red: 0.027, green: 0.039, blue: 0.078)      // #070a14
    static let bgBot = Color(red: 0.020, green: 0.027, blue: 0.059)      // #05070f
    static let panel = Color(red: 0.071, green: 0.094, blue: 0.165)      // rgba(18,24,42)
    static let panel2 = Color(red: 0.094, green: 0.125, blue: 0.220)
    static let line = Color.white.opacity(0.10)
    static let txt = Color(red: 0.918, green: 0.941, blue: 1.0)
    static let sub = Color(red: 0.557, green: 0.627, blue: 0.769)        // #8ea0c4
    static let dim = Color(red: 0.365, green: 0.420, blue: 0.549)        // #5d6b8c

    static let cyan = Color(red: 0.133, green: 0.902, blue: 1.0)         // #22e6ff
    static let blue = Color(red: 0.294, green: 0.482, blue: 1.0)         // #4b7bff
    static let purple = Color(red: 0.647, green: 0.420, blue: 1.0)       // #a56bff
    static let green = Color(red: 0.133, green: 0.890, blue: 0.604)      // #22e39a
    static let amber = Color(red: 1.0, green: 0.690, blue: 0.188)        // #ffb020
    static let red = Color(red: 1.0, green: 0.329, blue: 0.439)          // #ff5470

    static let gradHero = LinearGradient(
        colors: [blue.opacity(0.35), purple.opacity(0.22), cyan.opacity(0.16)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
    static let gradCyanGreen = LinearGradient(colors: [cyan, green], startPoint: .leading, endPoint: .trailing)
    static let gradBluePurple = LinearGradient(colors: [blue, purple], startPoint: .leading, endPoint: .trailing)
    static let gradHeroText = LinearGradient(colors: [.white, Color(red: 0.561, green: 0.847, blue: 1.0)], startPoint: .leading, endPoint: .trailing)
    static let gradRing = LinearGradient(colors: [cyan, green], startPoint: .topLeading, endPoint: .bottomTrailing)

    static func bgGradient() -> LinearGradient {
        LinearGradient(colors: [bgTop, bgMid, bgBot], startPoint: .top, endPoint: .bottom)
    }
}

// MARK: - 面板卡片
struct GlassCard: ViewModifier {
    var tint: Color? = nil
    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 16)
                    .fill(Theme.panel.opacity(0.9))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke((tint ?? Theme.line).opacity(tint == nil ? 1 : 0.45), lineWidth: 1)
            )
    }
}

extension View {
    func glassCard(tint: Color? = nil) -> some View { modifier(GlassCard(tint: tint)) }
}

// MARK: - 分区标题
struct SectionTitle: View {
    let title: String
    var trailing: String? = nil
    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2)
                .fill(Theme.gradCyanGreen)
                .frame(width: 3, height: 14)
            Text(title).font(.system(size: 13, weight: .bold)).foregroundColor(Theme.txt)
            Spacer()
            if let t = trailing {
                Text(t).font(.system(size: 10)).foregroundColor(Theme.dim)
            }
        }
        .padding(.top, 6)
    }
}

// MARK: - 霓虹开关
struct NeonToggle: View {
    @Binding var on: Bool
    var body: some View {
        ZStack {
            Capsule()
                .fill(on ? Theme.gradCyanGreen : LinearGradient(colors: [Color(white: 0.25)], startPoint: .leading, endPoint: .trailing))
                .frame(width: 48, height: 28)
            Circle()
                .fill(Color.white)
                .frame(width: 22, height: 22)
                .shadow(radius: 2)
                .offset(x: on ? 11 : -11)
        }
        .animation(.easeInOut(duration: 0.2), value: on)
    }
}

// MARK: - SOC 环形仪表
struct SOCRing: View {
    let value: Double
    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.08), lineWidth: 9)
            Circle()
                .trim(from: 0, to: CGFloat(min(max(value, 0), 100)) / 100)
                .stroke(Theme.gradRing, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: Theme.green.opacity(0.5), radius: 6)
            VStack(spacing: 0) {
                Text("\(Int(value))%")
                    .font(.system(size: 26, weight: .heavy))
                    .overlay(Theme.gradRing.mask(Text("\(Int(value))%").font(.system(size: 26, weight: .heavy))))
                    .foregroundColor(.clear)
                Text("SOC").font(.system(size: 10)).foregroundColor(Theme.sub)
            }
        }
        .frame(width: 104, height: 104)
    }
}
