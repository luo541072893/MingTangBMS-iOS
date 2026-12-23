import Foundation
import CoreBluetooth

/// 明唐 B321 保护板 BLE 通信管理器
///
/// 协议依据：官方实证文档《明唐B321_保护板BLE协议_完整版》+ 厂家 App 反编译 + nRF 真机抓包
/// 关键点（此前版本的根本错误已修正）：
/// - 设备【不会主动推数据】：连上并订阅后，主机必须写 ASCII 命令 "stateread" 才回 E1 帧
/// - E1(stateread) = 实时数据（电压/电流/SOC/温度/各串电压）；E2(settingread) = 阈值参数
/// - 回包是 Notification(0x1B)，以 [END] (5B454E445D) 结尾，一帧拆成多片需重组
/// - TLV 格式: [00][Tag][Len][Value]，大端；每字段前有一个 0x00 前导字节
@MainActor
final class BLEManager: NSObject, ObservableObject {

    // MARK: - 协议常量
    static let batteryServiceUUID = CBUUID(string: "180F")
    static let dataCharacteristicUUID = CBUUID(string: "2A19")
    /// 触发实时数据的明文 ASCII 命令 —— 必须主动写
    static let cmdStateRead = "stateread"
    static let cmdSettingRead = "settingread"
    /// 帧尾 [END]
    static let frameEndBytes: [UInt8] = [0x5B, 0x45, 0x4E, 0x44, 0x5D]
    /// 明唐板白名单：用型号前 4 位（官方 twoGPro 全部型号的前缀 + 用户补充 B563）。
    /// 逐个枚举完整型号永远会漏（官方 App 就没有 B563），改为前 4 位前缀一网打尽。
    static let bmsPrefixes = [
        "B101", "B104", "B105", "B108", "B109", "B121", "B128",
        "B201", "B202", "B203", "B205", "B301", "B302", "B303",
        "B312", "B321", "B501", "B506", "B507", "B508", "B516",
        "B518", "B526", "B528", "B529", "B530", "B534", "B536",
        "B556", "B558", "B563"
    ]
    /// 白名单匹配：广播名包含任一前 4 位型号前缀即命中（与官方 contains 语义一致）。
    /// 兼容 B321N250101、B321B2821170、B563... 等所有带后缀的广播命名。
    static func isBMSName(_ name: String) -> Bool {
        let u = name.uppercased()
        return bmsPrefixes.contains { u.contains($0) }
    }

    // MARK: - 发布状态
    @Published private(set) var state: CBManagerState = .unknown
    @Published private(set) var isScanning = false
    @Published private(set) var discoveredDevices: [BMSDevice] = []
    @Published private(set) var connectedDevice: BMSDevice?
    /// 当前连接的实时蓝牙信号强度 (dBm)，用于顶部连接条显示
    @Published private(set) var rssi: Int = 0
    @Published private(set) var connectionState: ConnectionState = .disconnected
    @Published private(set) var receivedFrames: [String] = []
    @Published private(set) var lastError: String?
    /// 解析出的最新实时数据 (E1 帧)
    @Published private(set) var latestState = BMSState()

    // MARK: - 诊断信息
    @Published private(set) var rawChunks: [String] = []
    @Published private(set) var diagnosticLog: [String] = []
    var pendingBuffer: String { byteBuffer.map { String(format: "%02X", $0) }.joined() }
    @Published private(set) var notifySubscribed = false
    @Published private(set) var lastCommand = ""
    @Published private(set) var validFrameCount = 0

    // MARK: - 内部
    private var central: CBCentralManager!
    private var byteBuffer = [UInt8]()
    private var writeCharacteristic: CBCharacteristic?
    private var currentPeripheral: CBPeripheral?
    /// 周期刷新定时器 (重写 stateread)
    private var refreshTimer: Timer?
    /// 命令是否已发出
    private var commandSent = false
    /// 是否为用户主动断开（主动断开不自动重连）
    private var userInitiatedDisconnect = false
    /// 断线后自动重连尝试次数
    private var reconnectAttempts = 0
    /// 命令循环是否已初始化（避免每个服务发现回调重复写命令）
    private var commandsInitialized = false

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

    private func appendLog(_ s: String) {
        diagnosticLog.append(s)
        if diagnosticLog.count > 80 { diagnosticLog.removeFirst() }
    }

    // MARK: - 连接
    func connect(to device: BMSDevice) {
        stopScanning()
        rssi = device.rssi
        currentPeripheral = device.peripheral
        doConnect(device.peripheral)
    }

    private func doConnect(_ peripheral: CBPeripheral) {
        userInitiatedDisconnect = false
        connectionState = .connecting
        commandSent = false
        connectedDevice = BMSDevice(
            id: peripheral.identifier,
            name: peripheral.name ?? connectedDevice?.name ?? "BMS设备",
            rssi: rssi,
            peripheral: peripheral
        )
        central.connect(peripheral, options: nil)
        peripheral.readRSSI()
    }

    /// 手动重新触发数据读取（不重连，直接重写命令）
    func reconnectNow() {
        appendLog("🔄 手动重新读取: 写 stateread")
        requestStateData()
    }

    func disconnect() {
        userInitiatedDisconnect = true
        reconnectAttempts = 0
        stopRefreshTimer()
        if let p = currentPeripheral { central.cancelPeripheralConnection(p) }
        resetConnection()
    }

    private func clearConnectionRefs() {
        writeCharacteristic = nil
        notifySubscribed = false
        byteBuffer = []
        commandSent = false
        commandsInitialized = false
    }

    private func resetConnection() {
        stopRefreshTimer()
        clearConnectionRefs()
        connectionState = .disconnected
        connectedDevice = nil
        rssi = 0
        currentPeripheral = nil
        rawChunks = []
        receivedFrames = []
        validFrameCount = 0
        diagnosticLog = []
        latestState = BMSState()
        lastCommand = ""
    }

    // MARK: - 命令发送
    /// 关键：主动写 stateread 触发设备回 E1 实时数据帧
    func requestStateData() {
        writeASCII(Self.cmdStateRead)
    }

    func requestSettingData() {
        writeASCII(Self.cmdSettingRead)
    }

    private func writeASCII(_ command: String) {
        guard let peripheral = currentPeripheral, let char = writeCharacteristic else {
            lastError = "写特征未就绪，请稍候重试"
            appendLog("⚠️ 写命令失败: 特征未就绪")
            return
        }
        let type: CBCharacteristicWriteType = char.properties.contains(.write)
            ? .withResponse : .withoutResponse
        guard let data = command.data(using: .utf8) else { return }
        peripheral.writeValue(data, for: char, type: type)
        lastCommand = command
        commandSent = true
        appendLog("→ 写命令: \(command) → 特征 \(char.uuid.uuidString) (\(type == .withResponse ? "withResponse" : "noRsp"))")
    }

    func sendCommand(_ command: String) {
        writeASCII(command)
    }

    // MARK: - 控制命令（厂家 App 反编译实证格式）
    /// 充电 MOS 开关: settingset00160101(开)/00160100(关)
    func setCharge(_ on: Bool) {
        writeASCII("settingset0016010\(on ? 1 : 0)")
        appendLog("⚙️ 充电开关 → \(on ? "开" : "关")，等待板子回读确认")
        scheduleSwitchReadback()
    }
    /// 放电 MOS 开关: settingset00170101(开)/00170100(关)
    func setDischarge(_ on: Bool) {
        writeASCII("settingset0017010\(on ? 1 : 0)")
        appendLog("⚙️ 放电开关 → \(on ? "开" : "关")，等待板子回读确认")
        scheduleSwitchReadback()
    }
    /// ★ 开关命令下发后主动读 E2 回确认：以板子返回的 tag16/17 为准刷新开关，
    ///   而不是靠 App 本地猜测（点了就翻转）。板子可能拒绝命令，UI 必须反映真实状态。
    private func scheduleSwitchReadback() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 700_000_000)
            self.requestSettingData()
        }
    }
    /// 标称容量 mAh: settingset001104 + 8位HEX
    func setCapacity(mah: Int) {
        let hex = String(format: "%08X", mah)
        writeASCII("settingset001104\(hex)")
        appendLog("⚙️ 标称容量 → \(mah) mAh")
    }
    /// 设置 APN
    func setAPN(_ apn: String) {
        writeASCII("setapn\(apn)")
        appendLog("⚙️ APN → \(apn)")
    }
    /// 软重启 / 硬重启 / 恢复出厂
    func softRestart()  { writeASCII("restart"); appendLog("⚙️ 软重启") }
    func hardRestart()  { writeASCII("mreboot"); appendLog("⚙️ 硬重启") }
    func resetFactory() { writeASCII("reset");   appendLog("⚙️ 恢复出厂") }
    /// 定位 / 网络 / 对时
    func locate()   { writeASCII("locate"); appendLog("⚙️ 定位") }
    func timeSync() { writeASCII("settingtime07EA0C01052928"); appendLog("⚙️ 对时") }

    func sendHexCommand(_ hex: String) {
        guard let peripheral = currentPeripheral, let char = writeCharacteristic else {
            lastError = "写特征未就绪"
            return
        }
        guard let data = Data(hex: hex) else {
            lastError = "HEX 格式无效: \(hex)"
            return
        }
        let type: CBCharacteristicWriteType = char.properties.contains(.write)
            ? .withResponse : .withoutResponse
        peripheral.writeValue(data, for: char, type: type)
        lastCommand = hex
        appendLog("→ 写HEX: \(hex)")
    }

    // MARK: - 数据触发与刷新
    /// 订阅成功后发送首条命令并启动周期刷新
    private func onReadyToCommand() {
        guard connectionState != .disconnected else { return }
        guard let writeChar = writeCharacteristic else {
            appendLog("⚠️ 未找到数据通道(可写+可通知特征)，不发命令")
            return
        }
        guard !commandsInitialized else { return }  // 两个服务各回调一次，只初始化一次
        commandsInitialized = true
        connectionState = .ready
        appendLog("📡 命令通道: \(writeChar.uuid.uuidString)")
        // 延迟一点确保 CCCD 订阅完成
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            self.requestStateData()
            // ★ 首次也读 E2 参数帧，否则充放电开关一直停留在默认"开"
            try? await Task.sleep(nanoseconds: 350_000_000)
            self.requestSettingData()
            self.startRefreshTimer()
        }
    }

    private func startRefreshTimer() {
        stopRefreshTimer()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 6.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self = self else { return }
                self.currentPeripheral?.readRSSI()
                self.requestStateData()
                // ★ E1(实时) 与 E2(参数) 交替读：E2 携带充放电 MOS 开关状态
                try? await Task.sleep(nanoseconds: 350_000_000)
                self.requestSettingData()
            }
        }
        appendLog("⏱ 已启动 6 秒周期刷新（E1实时 + E2开关）")
    }

    private func stopRefreshTimer() {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    // MARK: - 帧重组 (核心)
    /// 按 [END] 帧尾切出完整帧；一帧会被拆成多个 Notification 分片
    private func ingest(data: Data) {
        let chunk = [UInt8](data)
        byteBuffer.append(contentsOf: chunk)
        rawChunks.append(data.upperHexString)
        if rawChunks.count > 60 { rawChunks.removeFirst() }

        let end = Self.frameEndBytes
        while true {
            // 找帧尾 [END]
            var endIdx: Int? = nil
            var i = 0
            while i + end.count <= byteBuffer.count {
                if Array(byteBuffer[i..<(i + end.count)]) == end {
                    endIdx = i
                    break
                }
                i += 1
            }
            guard let e = endIdx else { break }

            var frame = Array(byteBuffer[..<e])
            byteBuffer.removeFirst(e + end.count)

            // ★ 用 4 字节帧头签名定位，而不是单字节 0xE1/E2：
            //   续包/buffer 残留里可能碰巧出现 0xE1，单字节判断会误起帧 → 残缺帧。
            //   完整帧头固定为 E1 11 00 02 …（实时）或 E2 11 00 02 …（参数）。
            let e1Sig: [UInt8] = [0xE1, 0x11, 0x00, 0x02]
            let e2Sig: [UInt8] = [0xE2, 0x11, 0x00, 0x02]
            var headIdx: Int? = nil
            var j = 0
            while j + 4 <= frame.count {
                let sig = Array(frame[j..<(j + 4)])
                if sig == e1Sig || sig == e2Sig { headIdx = j; break }
                j += 1
            }
            guard let h = headIdx else {
                appendLog("⚠️ 丢弃无完整帧头的数据段(\(frame.count)B)")
                continue
            }
            frame = Array(frame[h...])
            guard frame.count >= 6 else { continue }
            processFrame(frame)
        }

        // 防止缓冲无限增长（无帧尾时保留最近 1024 字节）
        if byteBuffer.count > 1024 { byteBuffer = Array(byteBuffer.suffix(1024)) }
    }

    /// 处理一帧完整数据
    private func processFrame(_ bytes: [UInt8]) {
        // ★ 帧头首字节: 0xE1=E1实时帧, 0xE2=E2参数帧（不是 ASCII '1'=0x31）
        let isE1 = bytes.first == 0xE1
        let type = isE1 ? "E1(实时)" : "E2(参数)"
        validFrameCount += 1
        let hex = bytes.map { String(format: "%02X", $0) }.joined()
        receivedFrames.append(hex)
        if receivedFrames.count > 20 { receivedFrames.removeFirst() }
        appendLog("✅ 收到 \(type) 帧 (\(bytes.count) 字节)")

        if isE1 {
            let parsed = BMSParser.parseE1(bytes)
            // ★ 关键修复（根治"有数据一下又没了"）：
            //   日志里 E1 帧长忽大忽小（394/526/197B）= BLE 分包偶发丢失的残缺帧。
            //   旧代码用「整体替换 latestState = parsed」，残缺帧缺了后半段字段
            //   （电流/SOC/容量），一替换就把它们抹成 0，界面随即清空。
            //   现在一律走字段级合并：每个字段按「本帧是否解析到该 tag」决定是否覆盖——
            //   · 完整帧所有 tag 都在 → 正常刷新（含合法归零，如电流静置=0、SOC 变化）
            //   · 残缺帧缺的 tag → 保留上一次的值，绝不清空
            let tagCount = parsed.rawFields.count
            mergeE1Fields(parsed)
            if tagCount >= 12 {
                appendLog("📊 完整帧应用: \(String(format:"%.2f", parsed.packVoltage))V / \(String(format:"%.0f", parsed.soc))% (\(tagCount)字段)")
            } else {
                appendLog("⚠️ 残缺帧(\(bytes.count)B,\(tagCount)字段) 仅合并有效字段，保留上次数据")
            }
        } else {
            // ★ E2 参数帧：读取充放电 MOS 开关真实状态 + 固件等辅助信息
            BMSParser.parseE2Info(bytes, into: &latestState)
            appendLog("🔌 E2回读: 充电开关=\(latestState.chargeSwitch ? "开" : "关") 放电开关=\(latestState.dischargeSwitch ? "开" : "关")")
        }
    }

    /// 残缺 E1 帧的字段级合并：只覆盖"本帧确实解析到的 tag"，按 rawFields 的 tag 存在性判断，
    /// 而不是按值 >0 —— 因为电流=0（静置）、SOC=0 都是合法值，不能被误当成"字段缺失"。
    private func mergeE1Fields(_ p: BMSState) {
        var s = latestState
        let tags = Set(p.rawFields.map { $0.id })
        func has(_ tag: UInt8) -> Bool { tags.contains(tag) }
        if has(0x03) { s.cellCount = p.cellCount }
        if has(0x04) { s.cellVoltages = p.cellVoltages }
        if has(0x05) { s.cellMaxmV = p.cellMaxmV }
        if has(0x06) { s.cellMinmV = p.cellMinmV }
        if has(0x0A) { s.packVoltage = p.packVoltage }
        // 电流：tag 存在即覆盖（0A 静置是合法值）。0D=充电、0F=放电，二者取其一有值即更新方向
        if has(0x0D) || has(0x0F) {
            s.chargeCurrent = p.chargeCurrent
            s.dischargeCurrent = p.dischargeCurrent
            s.current = p.current
        }
        if has(0x1B) { s.temperature = p.temperature }
        if !p.temperatures.isEmpty { s.temperatures = p.temperatures }
        if has(0x24) { s.fullCapacity = p.fullCapacity }
        if has(0x25) { s.remainingCapacity = p.remainingCapacity }
        if has(0x26) { s.soc = p.soc }
        if has(0x31) { s.serial = p.serial; s.imei = p.imei }
        if has(0x37) { s.firmware = p.firmware }
        if has(0x3A) { s.deviceId = p.deviceId }
        if has(0x28) { s.modelCode = p.modelCode }
        if has(0x33) { s.simState = p.simState }
        if has(0x34) { s.gsmSignal = p.gsmSignal }
        if has(0x35) { s.netState = p.netState }
        if has(0x36) { s.gpsFixed = p.gpsFixed; s.gpsCount = p.gpsCount; s.epoState = p.epoState }
        if !p.faultCounters.isEmpty { s.faultCounters = p.faultCounters }
        latestState = s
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
            // ★ 白名单：型号前 4 位前缀（含 B563），过滤周围其它 BLE 设备
            guard Self.isBMSName(name) else { return }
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
            self.reconnectAttempts = 0  // 连接成功，重置重连计数
            self.appendLog("🔗 已连接, 发现服务…")
            self.connectionState = .discovering
            peripheral.delegate = self
            peripheral.readRSSI()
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
            self.stopRefreshTimer()
            self.clearConnectionRefs()
            if self.connectionState != .disconnected {
                self.connectionState = .disconnected
                self.appendLog("连接断开: \(error?.localizedDescription ?? "正常")")
            }
            // 非用户主动断开 → 自动重连（设备偶发超时，重连后数据通道会重建）
            guard !self.userInitiatedDisconnect else { return }
            guard self.reconnectAttempts < 8 else {
                self.appendLog("⏹ 已达最大重连次数，停止自动重连")
                return
            }
            self.reconnectAttempts += 1
            let delay = min(1.0 + Double(self.reconnectAttempts) * 0.5, 4.0)
            self.appendLog("🔄 \(String(format: "%.1f", delay))秒后自动重连 (第 \(self.reconnectAttempts) 次)")
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !self.userInitiatedDisconnect, self.connectionState == .disconnected else { return }
            self.appendLog("🔄 正在重连…")
            self.central.connect(peripheral, options: nil)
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
                self.connectionState = .failed
                return
            }
            self.appendLog("发现 \(services.count) 个服务")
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
            self.appendLog("  服务 \(service.uuid.uuidString) → \(chars.count) 特征")
            for char in chars {
                let props = Self.propDesc(char.properties)
                self.appendLog("    特征 \(char.uuid.uuidString) [\(props)]")
                let notifiable = char.properties.contains(.notify) || char.properties.contains(.indicate)
                let writable = char.properties.contains(.write) || char.properties.contains(.writeWithoutResponse)
                // ★ 数据/命令通道 = 同时【可写 + 可通知/指示】的特征（实证 2A19）。
                //   2B12 只有 writeNoRsp、无 notify，是 OTA 通道，命令写过去设备不会回。
                //   协议：命令写它，回包也来自它 —— 必须选同一个特征。
                if writable && notifiable && char.uuid != CBUUID(string: "2902") {
                    // 优先选 Battery Service 的 2A19；否则取第一个符合的
                    if self.writeCharacteristic == nil || char.uuid.uuidString.uppercased() == "2A19" {
                        self.writeCharacteristic = char
                        self.appendLog("✅ 数据通道选定: \(char.uuid.uuidString)")
                    }
                }
                // 订阅通知/指示特征（数据回包走这里）
                if notifiable {
                    peripheral.setNotifyValue(true, for: char)
                }
            }
            self.onReadyToCommand()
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

    /// 实时蓝牙信号强度回调（iOS 8+）
    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didReadRSSI RSSI: NSNumber,
                                error: Error?) {
        Task { @MainActor in
            guard error == nil else { return }
            let value = RSSI.intValue
            self.rssi = value
            if let dev = self.connectedDevice, dev.id == peripheral.identifier {
                self.connectedDevice = BMSDevice(
                    id: dev.id, name: dev.name, rssi: value, peripheral: peripheral
                )
            }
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
                self.notifySubscribed = characteristic.isNotifying || self.notifySubscribed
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

/// B321 实时状态
struct BMSState {
    var serial: String = ""
    var firmware: String = ""
    var deviceId: String = ""           // 设备 ID (tag 0x3A)
    var imei: String = ""               // 序列号即 IMEI
    var modelCode: String = ""          // 型号串 (tag 0x28)
    var cellCount: Int = 0             // 电芯串数
    var cellVoltages: [Double] = []    // 各串电压 mV
    var packVoltage: Double = 0        // 总电压 V
    var current: Double = 0            // 电流 A (放电为正/充电为负)
    var soc: Double = 0                // SOC %
    var temperature: Double = 0        // 板温 ℃ (tag 1B)
    var temperatures: [Double] = []    // 多路温度 ℃ (tag 1B~1D)
    var cellMaxmV: Double = 0          // 最高单体 mV (tag 05)
    var cellMinmV: Double = 0          // 最低单体 mV (tag 06)
    var fullCapacity: Double = 0       // 满容量 Ah
    var remainingCapacity: Double = 0  // 剩余容量 Ah
    var cycleCount: Int = 0            // 循环次数
    var chargeCurrent: Double = 0      // 充电电流 A
    var dischargeCurrent: Double = 0   // 放电电流 A
    var chargeSwitch: Bool = true      // 充电 MOS 开关
    var dischargeSwitch: Bool = true   // 放电 MOS 开关
    var rawFields: [(id: UInt8, value: UInt64)] = []
    /// 故障/保护计数 (tag -> 次数)
    var faultCounters: [(id: UInt8, value: UInt64)] = []
    var updateTime: String = ""

    // MARK: GPS / 网络状态（APK tag 0x33~0x36，实证）
    var simState: Int = 0          // tag 0x33: SIM 状态
    var gsmSignal: Int = 0         // tag 0x34: GSM 信号强度
    var netState: Int = 0          // tag 0x35: 网络状态
    var gpsFixed: Bool = false     // tag 0x36 byte0: 是否已定位
    var gpsCount: Int = 0          // tag 0x36 byte1: 定位卫星数
    var epoState: Int = 0          // tag 0x36 byte2: EPO 状态

    /// GPS 状态描述（对应原 App「已定位,6颗星 / EPO已下载」）
    var gpsStatusText: String {
        if gpsFixed {
            return "已定位, \(gpsCount)颗星"
        } else if epoState > 0 {
            return "定位中, \(gpsCount)颗星"
        }
        return gpsCount > 0 ? "\(gpsCount)颗星" : "未定位"
    }

    /// 压差 mV
    var cellDelta: Double {
        guard !cellVoltages.isEmpty else {
            return cellMaxmV > 0 ? cellMaxmV - cellMinmV : 0
        }
        return (cellVoltages.max() ?? 0) - (cellVoltages.min() ?? 0)
    }
}

// MARK: - 帧解析
struct BMSParser {

    /// 解析 E1 实时数据帧（stateread 触发）
    /// 帧头 6 字节: E1 11 00 02 02 1E；之后为若干 [00][Tag][Len][Value]
    static func parseE1(_ bytes: [UInt8]) -> BMSState {
        var st = BMSState()
        guard bytes.count >= 6 else { return st }
        var i = 6
        while i + 3 <= bytes.count {
            // 前导 0x00
            if bytes[i] != 0x00 { i += 1; continue }
            let tag = bytes[i + 1]
            let len = Int(bytes[i + 2])
            let valStart = i + 3
            guard len > 0, valStart + len <= bytes.count else { i += 1; continue }
            let val = Array(bytes[valStart..<(valStart + len)])

            switch tag {
            case 0x03: // 电芯串数
                st.cellCount = Int(val[0])
            case 0x04: // 各串电压 be16 数组 (mV)
                var cells: [Double] = []
                var p = 0
                while p + 2 <= val.count {
                    cells.append(Double(beU16(val, p)))
                    p += 2
                }
                st.cellVoltages = cells
            case 0x05: // 最高单体 mV
                st.cellMaxmV = Double(beU16(val, 0))
            case 0x06: // 最低单体 mV
                st.cellMinmV = Double(beU16(val, 0))
            case 0x0A: // 总电压 be16 /100 -> V
                st.packVoltage = Double(beU16(val, 0)) / 100.0
            case 0x0D: // ★ 充电电流 chCur (APK case13=signed be32, mA)
                let a = Double(Int32(bitPattern: beU32(val, 0))) / 1000.0
                if a > 0 { st.chargeCurrent = a; st.current = -a }
            case 0x0F: // ★ 放电电流 dChCur (APK case15=signed be32, mA)
                let a = Double(Int32(bitPattern: beU32(val, 0))) / 1000.0
                if a > 0 { st.dischargeCurrent = a; st.current = a }
            case 0x1B, 0x1C, 0x1D: // 温度 1/2/3 i16 be /100 -> ℃ (忽略 -27300 占位)
                let t = Double(Int16(bitPattern: beU16(val, 0))) / 100.0
                if t > -100 {
                    st.temperatures.append(t)
                    if tag == 0x1B { st.temperature = t }
                }
            case 0x24: // 满容量 be32 /1000 -> Ah
                st.fullCapacity = Double(beU32(val, 0)) / 1000.0
            case 0x25: // 剩余容量 be32 /1000 -> Ah
                st.remainingCapacity = Double(beU32(val, 0)) / 1000.0
            case 0x26: // SOC u8
                st.soc = Double(val[0])
            case 0x31: // 序列号 ASCII (IMEI)
                st.serial = ascii(val)
                st.imei = st.serial
            case 0x37: // 固件版本 ASCII
                st.firmware = ascii(val)
            case 0x38, 0x32: // 服务器地址（跳过，避免写入设备ID）
                break
            case 0x3A: // 设备 ID ASCII
                st.deviceId = ascii(val)
            case 0x28: // 型号串 ASCII
                st.modelCode = ascii(val)
            case 0x27: // 生产日期 ASCII
                break
            case 0x33: // SIM 状态
                st.simState = Int(val[0])
            case 0x34: // GSM 信号
                st.gsmSignal = Int(val[0])
            case 0x35: // 网络状态
                st.netState = Int(val[0])
            case 0x36: // GPS: [fixed][count][epo]
                if val.count >= 1 { st.gpsFixed = val[0] != 0 }
                if val.count >= 2 { st.gpsCount = Int(val[1]) }
                if val.count >= 3 { st.epoState = Int(val[2]) }
            case 0x16, 0x13, 0x1A, 0x14, 0x08, 0x09, 0x0B, 0x0C, 0x0E, 0x10, 0x11, 0x12, 0x15, 0x17, 0x18, 0x19, 0x1E, 0x1F: // 计数/状态类字段
                st.faultCounters.append((tag, beUInt(val)))
            default:
                break
            }
            st.rawFields.append((tag, beUInt(val)))
            i = valStart + len
        }
        return st
    }

    /// 从 E2 参数帧提取：★充放电 MOS 开关真实状态★ + 序列号/固件
    /// 实证（nRF 抓包 2026-12-10）：
    ///   tag 0x16 = 充电 MOS 开关，值 01=开 / 00=关（对应写命令 settingset0016010[1|0]）
    ///   tag 0x17 = 放电 MOS 开关，值 01=开 / 00=关（对应写命令 settingset0017010[1|0]）
    /// 开关状态只在 E2 出现，E1 实时帧没有 —— 必须读 settingread 才能实时显示。
    static func parseE2Info(_ bytes: [UInt8], into state: inout BMSState) {
        guard bytes.count >= 6 else { return }
        var i = 6
        while i + 3 <= bytes.count {
            if bytes[i] != 0x00 { i += 1; continue }
            let tag = bytes[i + 1]
            let len = Int(bytes[i + 2])
            let valStart = i + 3
            guard len > 0, valStart + len <= bytes.count else { i += 1; continue }
            let val = Array(bytes[valStart..<(valStart + len)])
            switch tag {
            case 0x16: // 充电 MOS：01=开, 00=关（异常值忽略，避免误判）
                if val[0] == 0x00 || val[0] == 0x01 { state.chargeSwitch = val[0] == 0x01 }
            case 0x17: // 放电 MOS：01=开, 00=关（异常值忽略）
                if val[0] == 0x00 || val[0] == 0x01 { state.dischargeSwitch = val[0] == 0x01 }
            case 0x37:
                if state.firmware.isEmpty { state.firmware = ascii(val) }
            case 0x31:
                if state.serial.isEmpty { state.serial = ascii(val) }
            default:
                break
            }
            i = valStart + len
        }
    }

    // MARK: 工具
    private static func beU16(_ b: [UInt8], _ p: Int) -> UInt16 {
        guard p + 1 < b.count else { return 0 }
        return (UInt16(b[p]) << 8) | UInt16(b[p + 1])
    }
    private static func beU32(_ b: [UInt8], _ p: Int) -> UInt32 {
        guard p + 3 < b.count else { return 0 }
        return (UInt32(b[p]) << 24) | (UInt32(b[p + 1]) << 16) | (UInt32(b[p + 2]) << 8) | UInt32(b[p + 3])
    }
    private static func beUInt(_ b: [UInt8]) -> UInt64 {
        var v: UInt64 = 0
        for x in b { v = (v << 8) | UInt64(x) }
        return v
    }
    private static func ascii(_ b: [UInt8]) -> String {
        let bytes = b.isEmpty ? [] : b
        return String(bytes: bytes, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .filter { c in
                guard let a = c.asciiValue else { return false }
                return a >= 0x20 && a != 0x7F
            } ?? ""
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
