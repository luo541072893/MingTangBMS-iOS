import SwiftUI

@main
struct MingTangBMSApp: App {
    @StateObject private var ble = BLEManager()
    @StateObject private var tower = TowerBLEManager()
    @StateObject private var gps = GPSSpeedManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(ble)
                .environmentObject(tower)
                .environmentObject(gps)
        }
    }
}
