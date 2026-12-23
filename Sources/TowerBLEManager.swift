import Foundation
import CoreBluetooth

// MARK: - 铁塔天邦达 V16 协议管理器
/// 依据《V16_铁塔天邦达协议_完整版》：
/// - 服务 0x8900；白名单 GZPH/SZHL/LKLK/LDTY/HBB1，RSSI>=-85
/// - 鉴权：向 0x8901 写 17 字节 0xFF；0x8901 Notify 回 "00" 或超时 1200ms
/// - 数据靠 Read 轮询 0x8902~0x8909（CCCD 有 bug，不用 Notify），每 500ms 一个特征
/// - 三类帧：0x0B 头=8909 容量帧(20B)；0x01 头=8902 状态帧(16B)；无头=电芯帧(20B=10串mV)
/// - 全大端，无 CRC；待机帧([2]==0x02 或全0)丢弃
@MainActor
final class TowerBLEManager: NSObject, ObservableObject {

    // MARK: 协议常量
    static let serviceUUID = CBUUID(string: "8900")
    static let authCharUUID = CBUUID(string: "8901")
    static let cmdCharUUID = CBUUID(string: "8910")
    static let whitelist = ["GZPH", "SZHL", "LKLK", "LDTY", "HBB1"]
    static let rssiThreshold = -85

    // MARK: 发布状态
    @Published private(set) var state: CBManagerState = .unknown
    @Published private(set) var isScanning = false
    @Published private(set) var discovered: [TowerDevice] = []
    @Published private(set) var connected: TowerDevice?
    /// 当前连接的实时蓝牙信号强度 (dBm)，用于顶部连接条显示
    @Published private(set) var rssi: Int = 0
    @Published private(set) var connState: TowerConnState = .disconnected
    @Published private(set) var data = TowerData()
    @Published private(set) var log: [String] = []
    @Published private(set) var authenticated = false
    @Published private(set) var pollCount = 0
    @Published private(set) var rawFrames: [String] = []
    /// 最近一次 8909 容量帧 [10:11] 原始寄存器值（诊断用，证明额定 Ah 来自帧而非写死）
    @Published private(set) var lastCapacityRaw: UInt16 = 0
    /// 额定容量：★ 绝不写死。只从 8909 帧 [10:11] 真实读取（20A板读到20、30A板读到30）。
    /// 读不到（待机帧全 0）时为 0，UI 显示"—"，用户可手动设置标称值并按设备名持久化。
    @Published private(set) var manualCapacity: Double = 0

    /// 有效额定容量：8909 帧真实读到的优先，否则用用户手动设置的标称值
    var effectiveFullCapacity: Double { data.fullCapacity > 0 ? data.fullCapacity : manualCapacity }
    /// 有效剩余容量：有 8909 帧时用其计算值，否则 手动额定容量 × 实时 SOC
    var effectiveRemainingCapacity: Double {
        data.fullCapacity > 0 ? data.remainingCapacity : manualCapacity * data.soc / 100.0
    }

    private func capacityKey(_ name: String) -> String { "tower_manual_cap_\(name)" }
    func loadManualCapacity() {
        guard let n = connected?.name else { manualCapacity = 0; return }
        // 仅读取用户手动设置过的标称值；没有就是 0（不伪造默认值）
        manualCapacity = UserDefaults.standard.double(forKey: capacityKey(n))
    }
    func setManualCapacity(_ ah: Double) {
        guard ah > 0, let n = connected?.name else { return }
        manualCapacity = ah
        UserDefaults.standard.set(ah, forKey: capacityKey(n))
    }
    func clearManualCapacity() {
        guard let n = connected?.name else { return }
        UserDefaults.standard.removeObject(forKey: capacityKey(n))
        manualCapacity = 0
    }

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    /// 可读特征轮询数组（0x8902~0x8909，按 handle 升序）
    private var readChars: [CBCharacteristic] = []
    private var authChar: CBCharacteristic?
    private var pollTimer: Timer?
    private var pollIndex = 0
    private var userDisconnect = false
    private var reconnectAttempts = 0

    enum TowerConnState: String {
        case disconnected = "未连接", scanning = "扫描中", connecting = "连接中"
        case discovering = "发现服务中", authenticating = "鉴权中"
        case polling = "读取中", failed = "失败"
    }

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    private func appendLog(_ s: String) {
        log.append(s)
        if log.count > 100 { log.removeFirst() }
    }

    // MARK: 扫描
    func startScan() {
        guard central.state == .poweredOn else { return }
        discovered = []
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        isScanning = true
        connState = .scanning
        appendLog("开始扫描铁塔设备 (白名单 \(Self.whitelist.joined(separator: "/")))")
    }

    func stopScan() {
        central.stopScan()
        isScanning = false
        if connState == .scanning { connState = .disconnected }
    }

    static func isTowerName(_ name: String) -> Bool {
        whitelist.contains { name.uppercased().contains($0) }
    }

    // MARK: 连接
    func connect(to device: TowerDevice) {
        stopScan()
        userDisconnect = false
        peripheral = device.peripheral
        connected = device
        rssi = device.rssi
        connState = .connecting
        appendLog("连接 \(device.name) …")
        central.connect(device.peripheral, options: nil)
    }

    func disconnect() {
        userDisconnect = true
        stopPolling()
        reconnectAttempts = 0
        if let p = peripheral { central.cancelPeripheralConnection(p) }
        reset()
    }

    private func reset() {
        stopPolling()
        readChars = []
        authChar = nil
        authenticated = false
        connState = .disconnected
        connected = nil
        rssi = 0
        peripheral = nil
        data = TowerData()
        pollCount = 0
        rawFrames = []
        lastCapacityRaw = 0
    }

    // MARK: 鉴权 + 轮询
    private func beginAuthAndPoll() {
        connState = .authenticating
        if let auth = authChar, let p = peripheral {
            let payload = Data(repeating: 0xFF, count: 17)
            let type: CBCharacteristicWriteType = auth.properties.contains(.write) ? .withResponse : .withoutResponse
            p.writeValue(payload, for: auth, type: type)
            appendLog("🔐 向 0x8901 写 17B FF 鉴权")
            // 1200ms 后无论回包与否都开始轮询（兼容老版板无鉴权）
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                self.startPolling()
            }
        } else {
            appendLog("ℹ️ 无 0x8901 鉴权特征（老版板），直接轮询")
            startPolling()
        }
    }

    private func startPolling() {
        guard !readChars.isEmpty else {
            appendLog("⚠️ 无可读特征，无法轮询")
            connState = .failed
            return
        }
        authenticated = true
        connState = .polling
        stopPolling()
        appendLog("🔄 开始 Read 轮询 \(readChars.count) 个特征 / 500ms")
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self = self, !self.readChars.isEmpty else { return }
                let ch = self.readChars[self.pollIndex % self.readChars.count]
                self.pollIndex += 1
                self.peripheral?.readValue(for: ch)
                self.pollCount += 1
                // 每 10 次轮询（5 秒）读一次实时蓝牙信号强度
                if self.pollCount % 10 == 1 { self.peripheral?.readRSSI() }
            }
        }
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    /// 识别读回的帧类型并合并数据
    /// 判据优先级（与协议文档第五章一致）：电芯帧 → 8909 容量帧 → 8902 状态帧
    private func ingest(_ bytes: [UInt8], from char: CBCharacteristic) {
        guard bytes.count >= 16 else { return }
        let head = bytes[0]

        // 1) 电芯帧：20B 且 10 个 uint16 全在 1000~5000mV —— 最先排除，避免误判
        if bytes.count == 20, looksLikeCells(bytes) {
            parseCells(bytes, from: char)
        }
        // 2) 8909 容量帧：帧头 0x0B，或镜像结构匹配（兼容 722/485 非标准帧头）
        //    —— 只有它能提供额定容量 Ah，必须尽量让这类板命中
        else if bytes.count >= 20, is8909Frame(bytes) {
            parse8909(bytes)
        }
        // 3) 8902 状态帧：不再依赖固定帧头 0x01（722/485 等板会发 0x00 头的状态帧，
        //    带真实电流的帧恰好是 0x00 头时被旧代码整帧丢弃 → 显示无电流）。
        //    改用帧结构特征识别，电压/电流/SOC/串数布局一致即采信。
        else if is8902Frame(bytes) {
            parse8902(bytes)
        }
        recordFrame(head, bytes)
    }

    /// 8902 状态帧结构识别（16~17B）：
    /// [1:2]总压 20~120V(2000~12000)、[3:4]电流补码、[5]SOC 0~100、
    /// [9:11]温度、[13]串数。排除全 0 / 全 FF 待机帧，兼容帧头 0x00/0x01 及任意值。
    private func is8902Frame(_ b: [UInt8]) -> Bool {
        guard b.count >= 16 && b.count <= 17 else { return false }
        let volt = be16(b, 1)
        let soc = Int(b[5])
        let cells = Int(b[13])
        let allSame = b.allSatisfy { $0 == b[0] }
        let voltOK = volt >= 2000 && volt <= 12000
        let socOK = soc <= 100
        let cellsOK = cells == 0 || (cells >= 4 && cells <= 40)
        return voltOK && socOK && cellsOK && !allSame
    }

    /// 8909 帧识别：标准帧头 0x0B；或用帧内镜像一致性识别非标准帧头
    /// 镜像结构：SOC[8:9] == SOC 镜像[14:15]/[16:17]，电压[6:7] ≈ 总压镜像[12:13]
    private func is8909Frame(_ b: [UInt8]) -> Bool {
        // ★ 容量帧首字节在各板并不统一：646=0x0A、722=0x0B、历史还见 0x0C。
        //   这三版首字节都是合法容量帧头，不能漏判（旧代码只认 0B/0C，646 靠镜像侥幸命中）。
        if b[0] == 0x0A || b[0] == 0x0B || b[0] == 0x0C { return true }
        let soc = be16(b, 8), socMir1 = be16(b, 14), socMir2 = be16(b, 16)
        let volt = be16(b, 6), voltMir = be16(b, 12)
        // SOC 在 0~100 且与镜像相等（至少一处），电压在 20~120V (be16 2000~12000) 且与镜像接近
        let socOK = soc <= 100 && (soc == socMir1 || soc == socMir2)
        let voltOK = volt >= 2000 && volt <= 12000 && abs(Int(volt) - Int(voltMir)) <= 5
        return socOK && voltOK
    }

    /// 记录最近原始帧供诊断（去重、限长）
    private func recordFrame(_ head: UInt8, _ bytes: [UInt8]) {
        let hex = bytes.map { String(format: "%02X", $0) }.joined()
        let line = "[\(String(format: "%02X", head))] \(hex)"
        if rawFrames.last != line {
            rawFrames.append(line)
            if rawFrames.count > 16 { rawFrames.removeFirst() }
        }
    }

    /// 电芯特征 UUID 末两位 → 起始串号（8903=1~10串, 8904=11~20串, 8907=21~30串）
    private func cellBase(for char: CBCharacteristic) -> Int? {
        let u = char.uuid.uuidString.replacingOccurrences(of: "-", with: "").uppercased()
        if u.contains("8903") { return 0 }
        if u.contains("8904") { return 10 }
        if u.contains("8907") { return 20 }
        return nil
    }

    private func be16(_ b: [UInt8], _ p: Int) -> UInt16 {
        guard p + 1 < b.count else { return 0 }
        return (UInt16(b[p]) << 8) | UInt16(b[p + 1])
    }

    private func parse8909(_ b: [UInt8]) {
        // ★ 额定容量是每块板不同的真实数据（20A板=20、30A板=30），只从 [10:11] 读取，
        //   绝不写死。不再用 `guard b[2]==0x03` 把待机帧一刀切——部分板 state 标 02
        //   但容量寄存器 [10:11] 仍有真实值；只要该字段非 0 就采信。
        //   8909 的电压/电流/SOC 是固件样例值（seq 变而数据恒定），一律不采信，
        //   电压/电流/SOC 由 parse8902 实时权威写入。
        // 记录原始寄存器值（含 0），供诊断确认"板子实际上报了什么"——这是非写死的铁证
        lastCapacityRaw = be16(b, 10)
        let capAh = Double(lastCapacityRaw) * 0.01
        var new = data
        if capAh > 0 { new.fullCapacity = capAh }
        if new.fullCapacity > 0 {
            let socForCap = new.soc > 0 ? new.soc : Double(be16(b, 8))
            new.remainingCapacity = new.fullCapacity * socForCap / 100.0
        }
        new.frame8909 += 1
        data = new
    }

    private func parse8902(_ b: [UInt8]) {
        // ★★ 8902 = 真机唯一实时权威源（2026-12-06 抓包证实）：
        //   646:  011A78FCE56164...→011A95FCE66164...  67.76→68.05V / -2.83A充电 / 97%
        //   722:  011B8300006464...  70.43V / 0A静置 / 100%
        //   485:  011A8F00006462...  68.15V / 0A静置 / 100%
        //   文档 4.2：[1:2]总压 ×0.01V、[3:4]电流补码 ×0.01A(负=充电)、[5]SOC、
        //   [9:11]温度、[13]串数。全部字段逐条在变 = 真数据，无条件采信。
        let voltageV = Double(be16(b, 1)) * 0.01
        let currentA = Double(Int16(bitPattern: be16(b, 3))) * 0.01
        let soc = Double(b[5])
        let cellCount = Int(b[13])
        // 全 0 待机帧丢弃
        guard voltageV > 0 || soc > 0 || cellCount > 0 else { return }

        var new = data
        if cellCount > 0 { new.cellCount = cellCount }
        // 温度 (有符号 °C)
        new.temperatures = [Int8(bitPattern: b[9]), Int8(bitPattern: b[10]), Int8(bitPattern: b[11])].map { Double($0) }
        new.temperature = new.temperatures.first ?? 0

        // 电压/电流/SOC：8902 是唯一权威，无条件写入，不做突变拦截
        // （旧版用 >3V 去抖反而把 646 充电瞬间的真实跳变当毛刺丢了）。
        if voltageV > 0 { new.packVoltage = voltageV }
        new.current = currentA
        if soc > 0 { new.soc = soc }

        new.frame8902 += 1
        data = new
    }

    private func looksLikeCells(_ b: [UInt8]) -> Bool {
        var nonzero = 0
        for i in stride(from: 0, to: 20, by: 2) {
            let v = be16(b, i)
            if v == 0 { continue }
            if v < 1000 || v > 5000 { return false }
            nonzero += 1
        }
        return nonzero >= 2
    }

    private func parseCells(_ b: [UInt8], from char: CBCharacteristic) {
        // ★ 用特征 UUID 末位定串段，不用轮询数组索引（索引含 8902/8905/8906 等，会把
        //   8904 误判成 11~20 之外的位置，导致 20 串被填到 21~30 → 显示 30 串）。
        guard let base = cellBase(for: char) else { return }
        let need = base + 10
        var cells = data.cellVoltages
        while cells.count < need { cells.append(0) }
        for i in stride(from: 0, to: 20, by: 2) {
            let v = Double(be16(b, i))
            let idx = base + i / 2
            if v >= 1000 && v <= 5000 { cells[idx] = v }
        }
        // 有效串数 = 末尾非零串的下标 +1；20 串板只填到 8904，不会凭空生成 30 串
        var last = 0
        for (idx, v) in cells.enumerated() where v > 0 { last = idx + 1 }
        var new = data
        new.cellVoltages = Array(cells.prefix(last))
        // 串数优先取 8902 帧报告值（更可靠），仅在无报告时用实际非零串数
        if new.cellCount <= 0 { new.cellCount = last }
        new.cellMaxmV = new.cellVoltages.max() ?? 0
        new.cellMinmV = new.cellVoltages.min() ?? 0
        new.frameCells += 1
        data = new
    }
}

// MARK: - CBCentralManagerDelegate
extension TowerBLEManager: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor in self.state = central.state }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        Task { @MainActor in
            let name = peripheral.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? ""
            let wl = ["GZPH", "SZHL", "LKLK", "LDTY", "HBB1"]
            let isTower = wl.contains { name.uppercased().contains($0) }
            guard isTower, RSSI.intValue >= -85 else { return }
            guard !self.discovered.contains(where: { $0.peripheral.identifier == peripheral.identifier }) else { return }
            self.discovered.append(TowerDevice(id: peripheral.identifier, name: name, rssi: RSSI.intValue, peripheral: peripheral))
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        Task { @MainActor in
            self.reconnectAttempts = 0
            self.loadManualCapacity()
            self.appendLog("🔗 已连接, 发现服务 0x8900…")
            self.connState = .discovering
            peripheral.delegate = self
            peripheral.readRSSI()
            peripheral.discoverServices([Self.serviceUUID])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        Task { @MainActor in
            self.connState = .failed
            self.appendLog("连接失败: \(error?.localizedDescription ?? "?")")
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        Task { @MainActor in
            self.stopPolling()
            self.appendLog("连接断开: \(error?.localizedDescription ?? "正常")")
            self.connState = .disconnected
            guard !self.userDisconnect, self.reconnectAttempts < 8 else { return }
            self.reconnectAttempts += 1
            let delay = min(1.0 + Double(self.reconnectAttempts) * 0.5, 4.0)
            self.appendLog("🔄 \(String(format: "%.1f", delay))s 后重连 (第 \(self.reconnectAttempts) 次)")
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !self.userDisconnect, self.connState == .disconnected else { return }
            self.central.connect(peripheral, options: nil)
        }
    }
}

// MARK: - CBPeripheralDelegate
extension TowerBLEManager: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        Task { @MainActor in
            guard let svc = peripheral.services?.first(where: { $0.uuid == Self.serviceUUID }) else {
                self.appendLog("❌ 未发现 0x8900 服务")
                self.connState = .failed
                return
            }
            peripheral.discoverCharacteristics(nil, for: svc)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        Task { @MainActor in
            guard let chars = service.characteristics else { return }
            self.appendLog("发现 \(chars.count) 个特征")
            for c in chars {
                let u = c.uuid.uuidString.replacingOccurrences(of: "-", with: "").uppercased()
                if u.contains("8901") || c.uuid == Self.authCharUUID { self.authChar = c }
                // 可读特征加入轮询 (排除 CCCD 2902)
                if c.properties.contains(.read) && !u.contains("2902") {
                    self.readChars.append(c)
                }
                // 订阅 CCCD（按协议要求，虽数据走 Read）
                if c.properties.contains(.notify) || c.properties.contains(.indicate) {
                    peripheral.setNotifyValue(true, for: c)
                }
            }
            let uuidStr: (CBUUID) -> String = { $0.uuidString.replacingOccurrences(of: "-", with: "").uppercased() }
            self.readChars.sort { uuidStr($0.uuid) < uuidStr($1.uuid) }
            self.appendLog("📋 轮询特征: \(self.readChars.map { uuidStr($0.uuid) }.joined(separator: ","))")
            self.beginAuthAndPoll()
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        Task { @MainActor in
            guard error == nil, let data = characteristic.value else { return }
            let bytes = [UInt8](data)
            // 鉴权回包 0x8901
            if characteristic.uuid == Self.authCharUUID || characteristic.uuid.uuidString.uppercased().contains("8901") {
                self.appendLog("🔐 鉴权回包: \(data.upperHexString)")
                return
            }
            self.ingest(bytes, from: characteristic)
        }
    }

    /// 实时蓝牙信号强度回调（iOS 8+）
    nonisolated func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        Task { @MainActor in
            guard error == nil else { return }
            let value = RSSI.intValue
            self.rssi = value
            if let dev = self.connected, dev.id == peripheral.identifier {
                self.connected = TowerDevice(
                    id: dev.id, name: dev.name, rssi: value, peripheral: peripheral
                )
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        Task { @MainActor in
            if let e = error { self.appendLog("⚠️ 写入失败: \(e.localizedDescription)") }
        }
    }
}

// MARK: - 数据模型
struct TowerDevice: Identifiable, Hashable {
    let id: UUID
    let name: String
    let rssi: Int
    let peripheral: CBPeripheral
    func hash(into h: inout Hasher) { h.combine(id) }
    static func == (l: TowerDevice, r: TowerDevice) -> Bool { l.id == r.id }
}

struct TowerData {
    var packVoltage: Double = 0
    var current: Double = 0
    var soc: Double = 0
    var fullCapacity: Double = 0
    var remainingCapacity: Double = 0
    var temperature: Double = 0
    var temperatures: [Double] = []
    var cellCount: Int = 0
    var cellVoltages: [Double] = []
    var cellMaxmV: Double = 0
    var cellMinmV: Double = 0
    var cellDelta: Double = 0
    var frame8909 = 0
    var frame8902 = 0
    var frameCells = 0

    var cellDeltaValue: Double {
        if !cellVoltages.isEmpty { return (cellVoltages.max() ?? 0) - (cellVoltages.min() ?? 0) }
        return cellMaxmV > 0 ? cellMaxmV - cellMinmV : 0
    }
}
