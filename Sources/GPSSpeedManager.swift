import Foundation
import CoreLocation

/// GPS 测速管理器
/// 小程序/原厂 App 的速度与「电池在移动」来自电池内置的 北斗GPS+4G 模块经云端上报，
/// BLE 保护板帧（明唐 E1 tag 0x36 仅定位状态/星数、铁塔 8902/8909 无 GPS 字段）不含速度。
/// 本管理器用手机 CoreLocation 实时测速，手机随车携带时即为车速，并据此判定「移动中/静止」。
@MainActor
final class GPSSpeedManager: NSObject, ObservableObject, CLLocationManagerDelegate {

    @Published private(set) var speedKmh: Double = 0          // 当前速度 km/h
    @Published private(set) var authorized = false
    @Published private(set) var lastUpdate: Date?
    @Published private(set) var isMoving = false              // 移动中（去抖后）
    @Published private(set) var horizontalAccuracy: Double = -1  // 定位精度 m

    private let manager = CLLocationManager()
    private var movingVotes = 0                               // 连续确认，避免静止抖动误判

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
        // 停车后短时间内归零，避免离开页面时残留「移动中」
        speedKmh = 0
        isMoving = false
        movingVotes = 0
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
            let kmh = ms < 0.3 ? 0 : ms * 3.6
            // 精度太差（>100m）时速度不可信，按 0 处理
            let acc = loc.horizontalAccuracy
            self.horizontalAccuracy = acc
            let trusted = acc < 0 || acc <= 100
            self.speedKmh = trusted ? kmh : 0
            // 移动判定：≥3 km/h 连续 2 次确认；≤1 km/h 连续 2 次确认静止
            if trusted && kmh >= 3 {
                self.movingVotes = min(2, self.movingVotes + 1)
                if self.movingVotes >= 2 { self.isMoving = true }
            } else if kmh <= 1 {
                self.movingVotes = max(-2, self.movingVotes - 1)
                if self.movingVotes <= -2 { self.isMoving = false }
            }
            self.lastUpdate = Date()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            self.speedKmh = 0
            self.isMoving = false
        }
    }
}
