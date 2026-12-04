import Foundation
import CoreLocation

/// GPS 测速管理器
/// 原厂 App 的「GPS 速度」来自手机定位 (AMapLocation.getSpeed())，
/// 明唐 B321 的 BLE 帧只给定位状态/星数 (tag 0x36)，不返回速度值。
/// 本管理器用系统 CoreLocation 实时测速，手机装在车上即为车速。
@MainActor
final class GPSSpeedManager: NSObject, ObservableObject, CLLocationManagerDelegate {

    @Published private(set) var speedKmh: Double = 0          // 当前速度 km/h
    @Published private(set) var authorized = false
    @Published private(set) var lastUpdate: Date?

    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = 5
    }

    /// 请求定位授权并开始测速（在视图出现时调用）
    func start() {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            authorized = true
            manager.startUpdatingLocation()
        default:
            authorized = false
        }
    }

    func stop() {
        manager.stopUpdatingLocation()
    }

    // MARK: - CLLocationManagerDelegate
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            switch manager.authorizationStatus {
            case .authorizedWhenInUse, .authorizedAlways:
                self.authorized = true
                manager.startUpdatingLocation()
            default:
                self.authorized = false
                self.speedKmh = 0
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager,
                                     didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        Task { @MainActor in
            // speed 单位 m/s，负数或<0.3 视为静止；×3.6 → km/h
            let ms = max(0, loc.speed)
            self.speedKmh = ms < 0.3 ? 0 : ms * 3.6
            self.lastUpdate = Date()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            self.speedKmh = 0
        }
    }
}
