import SwiftUI

@main
struct JXCGuanJiaApp: App {
    @StateObject private var store = DataStore()
    @StateObject private var printer = NiimbotPrinter()

    init() {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = UIColor(red: 0.04, green: 0.07, blue: 0.14, alpha: 1)
        appearance.titleTextAttributes = [.foregroundColor: UIColor.white]
        appearance.largeTitleTextAttributes = [.foregroundColor: UIColor.white]
        UINavigationBar.appearance().standardAppearance = appearance
        UINavigationBar.appearance().scrollEdgeAppearance = appearance
        UINavigationBar.appearance().tintColor = UIColor(red: 0.2, green: 0.9, blue: 0.8, alpha: 1)
        UITabBar.appearance().barTintColor = UIColor(red: 0.05, green: 0.08, blue: 0.15, alpha: 1)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(printer)
                .preferredColorScheme(.dark)
        }
    }
}

enum Theme {
    static let bg = Color(red: 0.04, green: 0.07, blue: 0.14)
    static let card = Color(red: 0.08, green: 0.12, blue: 0.22)
    static let txt = Color.white
    static let sub = Color(white: 0.72)
    static let dim = Color(white: 0.45)
    static let cyan = Color(red: 0.15, green: 0.88, blue: 0.82)
    static let amber = Color(red: 1.0, green: 0.72, blue: 0.25)
    static let red = Color(red: 1.0, green: 0.35, blue: 0.42)
    static let green = Color(red: 0.25, green: 0.9, blue: 0.55)
    static let grad = LinearGradient(colors: [Color(red: 0.12, green: 0.85, blue: 0.78), Color(red: 0.2, green: 0.6, blue: 0.95)], startPoint: .leading, endPoint: .trailing)
}

extension View {
    func glassCard() -> some View {
        background(Theme.card)
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.08), lineWidth: 1))
            .cornerRadius(14)
    }

    /// 键盘工具栏「完成」按钮：输完文字一键收起键盘，不再挡视线
    func keyboardDone() -> some View {
        self.toolbar {
            ToolbarItem(placement: .keyboard) {
                HStack {
                    Spacer()
                    Button("完成") { hideKeyboard() }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Theme.cyan)
                        .padding(.horizontal, 4)
                }
            }
        }
    }

    /// 点击空白处收起键盘（不干扰滚动与按钮点击）
    func dismissKeyboardOnTap() -> some View {
        self.simultaneousGesture(TapGesture().onEnded { hideKeyboard() })
    }
}

func hideKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}
