import SwiftUI

@main
struct MingTangBMSApp: App {
    @StateObject private var ble = BLEManager()
    @StateObject private var tower = TowerBLEManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(ble)
                .environmentObject(tower)
        }
    }
}
