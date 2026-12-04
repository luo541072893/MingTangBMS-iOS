import SwiftUI

@main
struct MingTangBMSApp: App {
    @StateObject private var ble = BLEManager()
    @StateObject private var tower = TowerBLEManager()
    @StateObject private var gps = GPSSpeedManager()

    init() {
        // 全局深色导航栏：替换系统默认浅色，与深色科技风统一（含诊断弹窗）
        let nav = UINavigationBarAppearance()
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = UIColor(red: 0.039, green: 0.059, blue: 0.118, alpha: 1) // #0a0f1e
        nav.titleTextAttributes = [
            .foregroundColor: UIColor(red: 0.918, green: 0.941, blue: 1.0, alpha: 1),
            .font: UIFont.systemFont(ofSize: 16, weight: .bold)
        ]
        nav.largeTitleTextAttributes = [.foregroundColor: UIColor.white]
        nav.shadowColor = .clear // 去掉底部分隔线
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().tintColor = UIColor(red: 0.133, green: 0.902, blue: 1.0, alpha: 1) // 青色
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(ble)
                .environmentObject(tower)
                .environmentObject(gps)
        }
    }
}
