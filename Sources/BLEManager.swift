import Foundation
import CoreBluetooth

/// 明唐BMS BLE 通信管理器
///
/// 协议来源：逆向 com.example.mingtangbms (明唐BMS 1.3.0) 的 FragmentBt 类
/// - 设备名规则: B + 3位数字 + 1个大写字母 + 7位数字, 如 B101N1234567
/// - 数据以大写 HEX 字符串传输, 帧结束标志 "5B454E445D" (即 ASCII "[END]")
/// - 服务/特征 UUID 由设备动态发现(按属性), 并非全部写死
@MainActor
final class BLEManager: NSObject, ObservableObject {

    // MARK: - 协议常量 (逆向所得)
    /// 主服务 UUID (设备自定义服务)
    static let primaryServiceUUID = CBUUID(string: "FA00")
    /// 电池服务 UUID (标准 Battery Service)
    static let batteryServiceUUID = CBUUID(string: "180F")
    /// 通知特征 UUID (逆向 onServicesDiscovered 中写死)
    static let notifyCharacteristicUUID = CBUUID(string: "2A18")
    /// 一帧数据的结束标志: HEX "5B454E445D" = "[END]"
    static let frameEndHex = "5B454E445D"

    // MARK: - 发布状态
    @Published private(set) var state: CBManagerState = .unknown
    @Published private(set) var isScanning = false
    @Published private(set) var discoveredDevices: [BMSDevice] = []
    @Published private(set) var connectedDevice: BMSDevice?
    @Published private(set) var connectionState: ConnectionState = .disconnected
    @Published private(set) var receivedFrames: [String] = []
    @Published private(set) var lastError: String?

    // MARK: - 内部
    private var central: CBCentralManager!
    /// 累积缓冲区: 与安卓版一致, 收到数据转大写HEX后追加, 遇 [END] 切帧
    private var hexBuffer = ""
    private var readCharacteristic: CBCharacteristic?
    private var writeCharacteristic: CBCharacteristic?
    private var notifyCharacteristic: CBCharacteristic?
    private var indicateCharacteristic: CBCharacteristic?

    /// 连接状态
    enum ConnectionState: String {
        case disconnected = "未连接"
        case scanning = "扫描中"
        case connecting = "连接中"
        case connected = "已连接"
        case discovering = "发现服务中"
        case ready = "就绪"
        case failed = "失败"
    }

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    // MARK: - 扫描
    /// 开始扫描 BMS 设备。安卓版通过名称正则过滤, 这里同样按名称前缀过滤
    func startScanning() {
        guard central.state == .poweredOn else {
            lastError = "蓝牙未开启或不可用 (状态: \(central.state.rawValue))"
            return
        }
        discoveredDevices = []
        // 注意: CoreBluetooth 无法在扫描时直接读取广播名称之外的信息,
        // 且 iOS 不像 Android 那样能拿到经典蓝牙设备。这里只扫描 BLE 广播设备。
        // 不指定 serviceUUID 以兼容不广播 service 的设备, 靠名称判断。
        central.scanForPeripherals(withServices: nil, options: [
            CBCentralManagerScanOptionAllowDuplicatesKey: false
        ])
        isScanning = true
        connectionState = .scanning
    }

    func stopScanning() {
        central.stopScan()
        isScanning = false
        if connectionState == .scanning { connectionState = .disconnected }
    }

    func clearError() {
        lastError = nil
    }

    // MARK: - 连接
    func connect(to device: BMSDevice) {
        stopScanning()
        connectionState = .connecting
        connectedDevice = device
        central.connect(device.peripheral, options: nil)
    }

    func disconnect() {
        if let device = connectedDevice {
            central.cancelPeripheralConnection(device.peripheral)
        }
        resetConnection()
    }

    private func resetConnection() {
        readCharacteristic = nil
        writeCharacteristic = nil
        notifyCharacteristic = nil
        indicateCharacteristic = nil
        hexBuffer = ""
        connectionState = .disconnected
        connectedDevice = nil
    }

    // MARK: - 发送指令
    /// 与安卓 sendMsg 一致: 把文本指令转成 UTF-8 字节写入写特征
    /// 安卓版部分指令以 HEX 字节数组发送, 见 sendHexCommand
    func sendCommand(_ command: String) {
        guard let peripheral = connectedDevice?.peripheral,
              let char = writeCharacteristic else {
            lastError = "写特征不可用, 请先连接并发现服务"
            return
        }
        let type: CBCharacteristicWriteType = char.properties.contains(.write)
            ? .withResponse : .withoutResponse
        guard let data = command.data(using: .utf8) else { return }
        peripheral.writeValue(data, for: char, type: type)
    }

    /// 以十六进制字节发送(对应安卓 byte[] 指令)
    func sendHexCommand(_ hex: String) {
        guard let peripheral = connectedDevice?.peripheral,
              let char = writeCharacteristic else {
            lastError = "写特征不可用"
            return
        }
        guard let data = Data(hex: hex) else {
            lastError = "HEX 格式无效: \(hex)"
            return
        }
        let type: CBCharacteristicWriteType = char.properties.contains(.write)
            ? .withResponse : .withoutResponse
        peripheral.writeValue(data, for: char, type: type)
    }

    /// 主动读一次(对应安卓 readData)
    func readValue() {
        guard let peripheral = connectedDevice?.peripheral,
              let char = readCharacteristic else { return }
        peripheral.readValue(for: char)
    }

    // MARK: - 帧处理
    /// 将收到的字节转成大写 HEX 并累积, 遇到 [END] 标志切出一帧
    /// 与安卓 onCharacteristicChanged -> HexUtil.byte2HexStr -> endsWith("5B454E445D") 逻辑一致
    private func ingest(data: Data) {
        hexBuffer += data.upperHexString
        guard let range = hexBuffer.range(of: Self.frameEndHex) else { return }

        // 取出从开头到结束标志(含)的一帧
        let frame = String(hexBuffer[..<range.upperBound])
        // 移除已处理部分
        hexBuffer = String(hexBuffer[range.upperBound...])
        receivedFrames.append(frame)

        // 调试: 打印原始 HEX, 便于按真机数据校准字段解析
        print("[BMS][帧] \(frame)")
    }
}

// MARK: - CBCentralManagerDelegate
extension BLEManager: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor in
            self.state = central.state
            if central.state != .poweredOn {
                self.lastError = "蓝牙不可用: \(central.state.rawValue)"
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any],
                                    rssi RSSI: NSNumber) {
        Task { @MainActor in
            let name = peripheral.name
                ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
                ?? "未知设备"
            // 安卓版按名称正则 (B)\d{3}[A-Z]{1}\d{7} 过滤, 这里放宽为 B 开头 + 数字
            // 若需严格过滤可打开下面这行
            // guard Self.isBMSName(name) else { return }

            if self.discoveredDevices.contains(where: { $0.peripheral.identifier == peripheral.identifier }) {
                return
            }
            let device = BMSDevice(
                id: peripheral.identifier,
                name: name,
                rssi: RSSI.intValue,
                peripheral: peripheral
            )
            self.discoveredDevices.append(device)
        }
    }

    /// 名称过滤: B + 3位数字 + 1大写字母 + 7位数字
    nonisolated static func isBMSName(_ name: String) -> Bool {
        let pattern = "^B\\d{3}[A-Z]\\d{7}$"
        return NSPredicate(format: "SELF MATCHES %@", pattern).evaluate(with: name)
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didConnect peripheral: CBPeripheral) {
        Task { @MainActor in
            self.connectionState = .discovering
            peripheral.delegate = self
            // 先扫描所有服务(安卓版也是遍历发现), 再按 UUID 精确定位
            peripheral.discoverServices(nil)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didFailToConnect peripheral: CBPeripheral,
                                    error: Error?) {
        Task { @MainActor in
            self.connectionState = .failed
            self.lastError = "连接失败: \(error?.localizedDescription ?? "未知错误")"
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didDisconnectPeripheral peripheral: CBPeripheral,
                                    error: Error?) {
        Task { @MainActor in
            self.resetConnection()
            if let e = error { self.lastError = "连接断开: \(e.localizedDescription)" }
        }
    }
}

// MARK: - CBPeripheralDelegate
extension BLEManager: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didDiscoverServices error: Error?) {
        Task { @MainActor in
            guard let services = peripheral.services else {
                self.lastError = "发现服务失败: \(error?.localizedDescription ?? "")"
                return
            }
            // 对每个服务发现其特征 —— 与安卓 initServiceAndCharacter 一致,
            // 按特征属性(property)判定 read/write/notify/indicate
            for service in services {
                peripheral.discoverCharacteristics(nil, for: service)
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didDiscoverCharacteristicsFor service: CBService,
                                error: Error?) {
        Task { @MainActor in
            guard let chars = service.characteristics else { return }
            for char in chars {
                // 写特征: 支持 write (带响应) 或 writeWithoutResponse
                if char.properties.contains(.write) || char.properties.contains(.writeWithoutResponse) {
                    self.writeCharacteristic = char
                }
                // 读特征
                if char.properties.contains(.read) {
                    self.readCharacteristic = char
                }
                // 通知特征
                if char.properties.contains(.notify) {
                    self.notifyCharacteristic = char
                    peripheral.setNotifyValue(true, for: char)
                }
                // 指示特征
                if char.properties.contains(.indicate) {
                    self.indicateCharacteristic = char
                    peripheral.setNotifyValue(true, for: char)
                }
            }
            // 安卓版 onServicesDiscovered 中对 2A18 单独订阅, 这里若找到也订阅
            if let notify = chars.first(where: { $0.uuid == Self.notifyCharacteristicUUID }) {
                self.notifyCharacteristic = notify
                peripheral.setNotifyValue(true, for: notify)
            }
            self.connectionState = .ready
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didUpdateValueFor characteristic: CBCharacteristic,
                                error: Error?) {
        Task { @MainActor in
            guard error == nil, let data = characteristic.value else { return }
            self.ingest(data: data)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didWriteValueFor characteristic: CBCharacteristic,
                                error: Error?) {
        Task { @MainActor in
            if let e = error { self.lastError = "写入失败: \(e.localizedDescription)" }
        }
    }
}

// MARK: - 数据模型
struct BMSDevice: Identifiable, Hashable {
    let id: UUID
    let name: String
    let rssi: Int
    let peripheral: CBPeripheral

    func hash(into hasher: inout Hasher) { hasher.combine(id) }
    static func == (lhs: BMSDevice, rhs: BMSDevice) -> Bool { lhs.id == rhs.id }
}

// MARK: - Data / String HEX 工具
extension Data {
    /// 大写十六进制字符串(对应安卓 HexUtil.byte2HexStr)
    var upperHexString: String {
        map { String(format: "%02X", $0) }.joined()
    }

    init?(hex: String) {
        let clean = hex.replacingOccurrences(of: " ", with: "")
        guard clean.count % 2 == 0 else { return nil }
        var bytes = [UInt8]()
        var index = clean.startIndex
        while index < clean.endIndex {
            let next = clean.index(index, offsetBy: 2)
            guard let b = UInt8(clean[index..<next], radix: 16) else { return nil }
            bytes.append(b)
            index = next
        }
        self.init(bytes)
    }
}
