import Foundation
import CoreBluetooth

/// 明唐BMS BLE 通信管理器
///
/// 协议来源：逆向安卓 APK + 真机 nRF 抓包校准
/// - 设备名规则: B + 3位数字 + 1个大写字母 + 7位数字, 如 B321B2821179
/// - 数据走 2A19 特征的 Indication, 设备连接后周期性主动推送(约1.5秒一轮)
/// - 帧格式: 帧头 "E1"(设备信息) 或 "E2"(实时数据), 帧尾 "5B454E445D" (即 "[END]")
/// - 一帧被拆成多个 20 字节分包, 中间可能夹全 00 分包, 需按帧头/帧尾重组
/// - 关键: 设备首次连接常不推数据, 需断开重连后才开始(对应安卓 startBleTimer 重连机制)
@MainActor
final class BLEManager: NSObject, ObservableObject {

    // MARK: - 协议常量
    static let batteryServiceUUID = CBUUID(string: "180F")
    /// BMS 数据特征 (真机抓包: 2A19, 属性 Indicate/Notify/Read/Write)
    static let dataCharacteristicUUID = CBUUID(string: "2A19")
    /// 帧头标记 (ASCII "E1" / "E2")
    static let frameHeaderE1 = "E1"
    static let frameHeaderE2 = "E2"
    /// 帧尾: HEX "5B454E445D" = "[END]"
    static let frameEndHex = "5B454E445D"

    // MARK: - 发布状态
    @Published private(set) var state: CBManagerState = .unknown
    @Published private(set) var isScanning = false
    @Published private(set) var discoveredDevices: [BMSDevice] = []
    @Published private(set) var connectedDevice: BMSDevice?
    @Published private(set) var connectionState: ConnectionState = .disconnected
    @Published private(set) var receivedFrames: [String] = []
    @Published private(set) var lastError: String?
    /// 解析出的最新实时数据 (E2 帧)
    @Published private(set) var latestState = BMSState()

    // MARK: - 诊断信息
    @Published private(set) var rawChunks: [String] = []
    @Published private(set) var diagnosticLog: [String] = []
    var pendingBuffer: String { byteBuffer.map { String(format: "%02X", $0) }.joined() }
    @Published private(set) var notifySubscribed = false
    /// 累计收到的有效帧数 (用于判断是否需要重连)
    @Published private(set) var validFrameCount = 0

    // MARK: - 内部
    private var central: CBCentralManager!
    /// 字节累积缓冲: 按帧头/帧尾重组分包
    private var byteBuffer = [UInt8]()
    private var writeCharacteristic: CBCharacteristic?
    private var notifyCharacteristic: CBCharacteristic?
    /// 当前已连接的外设(用于重连)
    private var currentPeripheral: CBPeripheral?
    /// 自动重连定时器
    private var reconnectTimer: Timer?
    /// 连续无数据重连次数
    private var reconnectAttempts = 0

    enum ConnectionState: String {
        case disconnected = "未连接"
        case scanning = "扫描中"
        case connecting = "连接中"
        case connected = "已连接"
        case discovering = "发现服务中"
        case ready = "就绪"
        case waitingData = "等待数据…"
        case failed = "失败"
    }

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    // MARK: - 扫描
    func startScanning() {
        guard central.state == .poweredOn else {
            lastError = "蓝牙未开启或不可用 (状态: \(central.state.rawValue))"
            return
        }
        discoveredDevices = []
        central.scanForPeripherals(withServices: nil, options: [
            CBCentralManagerScanOptionAllowDuplicatesKey: false
        ])
        isScanning = true
        connectionState = .scanning
        appendLog("开始扫描 BLE 设备")
    }

    func stopScanning() {
        central.stopScan()
        isScanning = false
        if connectionState == .scanning { connectionState = .disconnected }
    }

    func clearError() { lastError = nil }

    /// 手动触发重连(设备首次连接常不推数据)
    func reconnectNow() {
        guard let p = currentPeripheral else { return }
        validFrameCount = 0
        appendLog("🔄 手动重连")
        cancelReconnectTimer()
        central.cancelPeripheralConnection(p)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            self.clearConnectionRefs()
            self.doConnect(p)
        }
    }

    private func appendLog(_ s: String) {
        diagnosticLog.append(s)
        if diagnosticLog.count > 60 { diagnosticLog.removeFirst() }
    }

    // MARK: - 连接 / 重连
    func connect(to device: BMSDevice) {
        stopScanning()
        currentPeripheral = device.peripheral
        reconnectAttempts = 0
        doConnect(device.peripheral)
    }

    private func doConnect(_ peripheral: CBPeripheral) {
        connectionState = .connecting
        connectedDevice = BMSDevice(
            id: peripheral.identifier,
            name: peripheral.name ?? connectedDevice?.name ?? "BMS设备",
            rssi: connectedDevice?.rssi ?? 0,
            peripheral: peripheral
        )
        central.connect(peripheral, options: nil)
    }

    /// 断开重连(设备首次连接常不推数据, 需重连触发)
    private func scheduleReconnect() {
        cancelReconnectTimer()
        reconnectAttempts += 1
        if reconnectAttempts > 8 {
            appendLog("⚠️ 已重连 \(reconnectAttempts-1) 次仍无数据, 停止自动重连")
            connectionState = .waitingData
            return
        }
        appendLog("🔄 无数据, 3 秒后重连 (第 \(reconnectAttempts) 次)")
        connectionState = .waitingData
        reconnectTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self = self, let p = self.currentPeripheral else { return }
                self.central.cancelPeripheralConnection(p)
                // 延迟一点再连, 让系统完成断开
                try? await Task.sleep(nanoseconds: 500_000_000)
                self.clearConnectionRefs()
                self.doConnect(p)
            }
        }
    }

    private func cancelReconnectTimer() {
        reconnectTimer?.invalidate()
        reconnectTimer = nil
    }

    /// 收到有效帧后取消重连
    private func onDataArrived() {
        cancelReconnectTimer()
        reconnectAttempts = 0
    }

    func disconnect() {
        cancelReconnectTimer()
        if let p = currentPeripheral { central.cancelPeripheralConnection(p) }
        resetConnection()
    }

    private func clearConnectionRefs() {
        writeCharacteristic = nil
        notifyCharacteristic = nil
        notifySubscribed = false
        byteBuffer = []
    }

    private func resetConnection() {
        clearConnectionRefs()
        connectionState = .disconnected
        connectedDevice = nil
        currentPeripheral = nil
        rawChunks = []
        receivedFrames = []
        validFrameCount = 0
        diagnosticLog = []
        latestState = BMSState()
    }

    // MARK: - 发送指令 (保留调试能力)
    func sendCommand(_ command: String) {
        guard let peripheral = currentPeripheral, let char = writeCharacteristic else {
            lastError = "写特征不可用, 请先连接并发现服务"
            return
        }
        let type: CBCharacteristicWriteType = char.properties.contains(.write)
            ? .withResponse : .withoutResponse
        guard let data = command.data(using: .utf8) else { return }
        peripheral.writeValue(data, for: char, type: type)
        appendLog("发送文本: \(command)")
    }

    func sendHexCommand(_ hex: String) {
        guard let peripheral = currentPeripheral, let char = writeCharacteristic else {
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
        appendLog("发送HEX: \(hex)")
    }

    // MARK: - 帧重组 (核心)
    /// 收到字节后累积, 按 E1/E2 帧头 + [END] 帧尾切出完整帧
    private func ingest(data: Data) {
        let chunk = [UInt8](data)
        byteBuffer.append(contentsOf: chunk)
        rawChunks.append(data.upperHexString)
        if rawChunks.count > 60 { rawChunks.removeFirst() }

        // 循环切出所有完整帧
        while true {
            // 找帧头 E1 (0x45 0x31) 或 E2 (0x45 0x32)
            var headerIdx: Int? = nil
            var i = 0
            while i + 1 < byteBuffer.count {
                if byteBuffer[i] == 0x45 && (byteBuffer[i+1] == 0x31 || byteBuffer[i+1] == 0x32) {
                    headerIdx = i
                    break
                }
                i += 1
            }
            guard let h = headerIdx else {
                // 没找到帧头: 只保留最后1字节(可能是半截帧头), 其余丢弃
                if byteBuffer.count > 1 { byteBuffer = Array(byteBuffer.suffix(1)) }
                break
            }
            // 丢弃帧头之前的垃圾数据
            if h > 0 { byteBuffer.removeFirst(h) }

            // 找帧尾 [END] = 5B 45 4E 44 5D
            let endBytes: [UInt8] = [0x5B, 0x45, 0x4E, 0x44, 0x5D]
            var endIdx: Int? = nil
            i = 0
            while i + endBytes.count <= byteBuffer.count {
                if Array(byteBuffer[i..<(i+endBytes.count)]) == endBytes {
                    endIdx = i + endBytes.count
                    break
                }
                i += 1
            }
            guard let e = endIdx else { break }  // 帧未收全, 等下个分包

            let frameBytes = Array(byteBuffer[..<e])
            byteBuffer.removeFirst(e)
            processFrame(frameBytes)
        }
    }

    /// 处理一帧完整数据
    private func processFrame(_ bytes: [UInt8]) {
        guard bytes.count >= 6 else { return }
        let hex = bytes.map { String(format: "%02X", $0) }.joined()
        let type = bytes[1] == 0x32 ? "E2(实时)" : "E1(信息)"
        validFrameCount += 1
        onDataArrived()
        receivedFrames.append(hex)
        if receivedFrames.count > 20 { receivedFrames.removeFirst() }
        appendLog("✅ 收到 \(type) 帧 (\(bytes.count) 字节)")
        print("[BMS][帧] \(type) \(hex)")

        // E2 = 实时数据帧, 解析字段
        if bytes[1] == 0x32 {
            latestState = BMSParser.parseE2(bytes)
        } else {
            // E1 = 设备信息帧, 提取序列号/版本/电芯数
            BMSParser.parseE1Info(bytes, into: &latestState)
        }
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
            if self.discoveredDevices.contains(where: { $0.peripheral.identifier == peripheral.identifier }) {
                return
            }
            let device = BMSDevice(id: peripheral.identifier, name: name,
                                   rssi: RSSI.intValue, peripheral: peripheral)
            self.discoveredDevices.append(device)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didConnect peripheral: CBPeripheral) {
        Task { @MainActor in
            self.appendLog("🔗 已连接, 发现服务…")
            self.connectionState = .discovering
            peripheral.delegate = self
            peripheral.discoverServices(nil)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didFailToConnect peripheral: CBPeripheral,
                                    error: Error?) {
        Task { @MainActor in
            self.connectionState = .failed
            self.lastError = "连接失败: \(error?.localizedDescription ?? "未知错误")"
            self.scheduleReconnect()
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didDisconnectPeripheral peripheral: CBPeripheral,
                                    error: Error?) {
        Task { @MainActor in
            self.clearConnectionRefs()
            // 若是用户主动断开则不重连, 否则检查是否需要重连
            if self.connectionState != .disconnected && self.reconnectTimer == nil {
                if self.validFrameCount == 0 {
                    self.scheduleReconnect()
                }
            }
            if let e = error { self.appendLog("连接断开: \(e.localizedDescription)") }
        }
    }
}

// MARK: - CBPeripheralDelegate
extension BLEManager: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didDiscoverServices error: Error?) {
        Task { @MainActor in
            guard let services = peripheral.services, !services.isEmpty else {
                self.appendLog("❌ 未发现服务: \(error?.localizedDescription ?? "空")")
                self.scheduleReconnect()
                return
            }
            self.appendLog("发现 \(services.count) 个服务")
            for service in services {
                self.appendLog("  服务 \(service.uuid.uuidString)")
                peripheral.discoverCharacteristics(nil, for: service)
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didDiscoverCharacteristicsFor service: CBService,
                                error: Error?) {
        Task { @MainActor in
            guard let chars = service.characteristics else { return }
            self.appendLog("  服务 \(service.uuid.uuidString) → \(chars.count) 特征")
            for char in chars {
                let props = Self.propDesc(char.properties)
                self.appendLog("    特征 \(char.uuid.uuidString) [\(props)]")
                if char.properties.contains(.write) || char.properties.contains(.writeWithoutResponse) {
                    self.writeCharacteristic = char
                }
                // 订阅所有 notify/indicate 特征 (真机数据走 2A19 的 indicate)
                if char.properties.contains(.notify) || char.properties.contains(.indicate) {
                    self.notifyCharacteristic = char
                    peripheral.setNotifyValue(true, for: char)
                    self.notifySubscribed = true
                    self.appendLog("      → 订阅通知")
                }
            }
            self.connectionState = .ready
            // 关键: 订阅后若 4 秒内无数据, 自动断开重连 (设备首次连接常不推)
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if self.validFrameCount == 0 && self.connectionState == .ready {
                    self.appendLog("⏱ 4秒无数据, 触发重连")
                    self.scheduleReconnect()
                }
            }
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

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didUpdateNotificationStateFor characteristic: CBCharacteristic,
                                error: Error?) {
        Task { @MainActor in
            if let e = error {
                self.appendLog("⚠️ 订阅失败: \(e.localizedDescription)")
            } else {
                self.appendLog("📢 \(characteristic.uuid.uuidString) 通知: \(characteristic.isNotifying ? "已开启" : "未开启")")
            }
        }
    }

    nonisolated static func propDesc(_ p: CBCharacteristicProperties) -> String {
        var parts: [String] = []
        if p.contains(.read) { parts.append("read") }
        if p.contains(.write) { parts.append("write") }
        if p.contains(.writeWithoutResponse) { parts.append("writeNoRsp") }
        if p.contains(.notify) { parts.append("notify") }
        if p.contains(.indicate) { parts.append("indicate") }
        return parts.isEmpty ? "无" : parts.joined(separator: ",")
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

/// BMS 实时状态 (字段含义由真机抓包 + 逆向推断)
struct BMSState {
    var serial: String = ""          // 序列号
    var firmware: String = ""        // 固件版本
    var cellCount: Int = 0           // 电芯串数
    var packVoltage: Double = 0      // 总电压 V
    var current: Double = 0          // 电流 A
    var soc: Double = 0              // 电量百分比
    var temperature: Double = 0      // 温度 ℃
    var rawFields: [(id: UInt8, value: UInt64)] = []
}

// MARK: - 帧解析
struct BMSParser {
    /// 解析 E2 实时数据帧: 帧头6字节后为 [00][ID][00...] 变长结构
    /// 真机样本: E2 11 00 02 00 E4 | 01 01 00 | 02 01 14 | 03 02 10 68 | 05 02 0A BE ...
    static func parseE2(_ bytes: [UInt8]) -> BMSState {
        var st = BMSState()
        // 从偏移6开始扫描 [ID][Len][Data] 模式, Len<=4 视为有效字段
        var i = 6
        while i + 2 < bytes.count {
            let id = bytes[i]
            let len = Int(bytes[i+1])
            // 合理长度过滤
            if len == 0 || len > 4 || i + 2 + len > bytes.count { i += 1; continue }
            let data = Array(bytes[(i+2)..<(i+2+len)])
            var val: UInt64 = 0
            for b in data { val = (val << 8) | UInt64(b) }
            st.rawFields.append((id, val))

            // 已知字段映射 (基于抓包中数值大小推断)
            switch (id, len) {
            case (0x02, 1): st.cellCount = Int(val)              // 0x14 = 20 串
            case (0x03, 2): st.packVoltage = Double(val) / 100.0 // 0x1068=4200 -> 42.00V
            case (0x04, 2): st.packVoltage = Double(val) / 100.0
            case (0x05, 2): st.packVoltage = Double(val) / 100.0 // 0x0ABE=2750 -> 27.50V
            case (0x06, 2): st.current = Double(val) / 100.0
            case (0x0A, 2): st.soc = Double(val) / 100.0
            case (0x12, 2): st.temperature = Double(val) / 10.0  // 0x003C=60 -> 6.0? 待校准
            default: break
            }
            i += 2 + len
        }
        return st
    }

    /// 从 E1 信息帧提取 ASCII 字符串 (序列号/固件版本)
    static func parseE1Info(_ bytes: [UInt8], into state: inout BMSState) {
        // 提取所有可打印 ASCII 串
        var strings: [String] = []
        var cur = ""
        for b in bytes {
            if b >= 0x20 && b < 0x7F {
                cur.append(Character(UnicodeScalar(b)))
            } else {
                if cur.count >= 4 { strings.append(cur) }
                cur = ""
            }
        }
        if cur.count >= 4 { strings.append(cur) }
        // 序列号: 纯数字且较长
        if let serial = strings.first(where: { $0.allSatisfy({ $0.isNumber }) && $0.count >= 10 }) {
            state.serial = serial
        }
        // 固件版本: 含 V 和 BM 的长串
        if let fw = strings.first(where: { $0.contains("BM") && $0.contains("_V") }) {
            state.firmware = fw
        }
        // 电芯数: 串 "20S" 之类
        for s in strings {
            if let range = s.range(of: #"(\d+)S"#, options: .regularExpression) {
                let num = s[range].dropLast()
                if let n = Int(num), n > 0 && n < 40 { state.cellCount = n }
            }
        }
    }
}

// MARK: - Data / String HEX 工具
extension Data {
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
