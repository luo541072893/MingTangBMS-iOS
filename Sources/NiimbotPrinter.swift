import Foundation
import CoreBluetooth

// MARK: - 精臣 Niimbot B3S / B 系列 BLE 打印引擎
///
/// 协议依据：开源社区对 Niimbot v4 协议的逆向实证（B1 Pro / B2 Pro / D11_H 等真机验证）
/// - Service UUID: e7810a71-73ae-499d-8c15-faa9aef0c3f2
/// - Characteristic: bef8d6c9-9c21-4c9e-b632-bd58c1009f9f (NOTIFY + WRITE_NO_RESPONSE)
/// - 帧: [55 55 cmd len ...data crc AA AA]，crc = cmd ^ len ^ 所有 data 字节
/// - 连接包: 03 55 55 C1 01 01 C1 AA AA -> 应答 C2
/// - 打印流程: SetDensity -> SetLabelType -> PrintStart -> SetPageSize -> 行数据(84/85) -> PageEnd -> 轮询 PrintStatus -> PrintEnd
/// B3S 为较新带屏机型，同属 B 系列；内置完整原始帧诊断，便于真机校准。

/// 扫描到的蓝牙设备（含广播名/序列号线索/信号强度）
struct DiscoveredDevice: Identifiable, Equatable {
    let id: UUID
    let peripheral: CBPeripheral
    var name: String
    var rssi: Int
    var serialHint: String
    var advHex: String
    var isNiimbot: Bool

    static func == (a: DiscoveredDevice, b: DiscoveredDevice) -> Bool {
        a.peripheral.identifier == b.peripheral.identifier
    }
}

@MainActor
final class NiimbotPrinter: NSObject, ObservableObject {
    static let serviceUUID = CBUUID(string: "e7810a71-73ae-499d-8c15-faa9aef0c3f2")
    static let charUUID = CBUUID(string: "bef8d6c9-9c21-4c9e-b632-bd58c1009f9f")

    @Published private(set) var state: String = "未连接"
    @Published private(set) var connectedName: String = ""
    @Published private(set) var discovered: [DiscoveredDevice] = []
    @Published private(set) var logs: [String] = []
    @Published private(set) var isPrinting = false
    @Published private(set) var lastResult: String = ""
    /// 打印机真实序列号（0x40 key=0x0B -> 0x4B），读不到时回退广播名中的 SN
    @Published private(set) var serialNumber: String = ""
    @Published private(set) var modelInfo: String = ""
    @Published private(set) var firmwareInfo: String = ""
    @Published private(set) var hardwareInfo: String = ""
    @Published private(set) var batteryInfo: String = ""
    @Published private(set) var btAddress: String = ""
    @Published var density: UInt8 = 4          // 打印浓度 1~5（默认 4，更黑更清晰）
    @Published var useB1Task = false           // B3S 默认 v4；老款 B1/B21/D11 需打开

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var notifyBuf: [UInt8] = []
    private var waiters: [Waiter] = []
    private var scanStarted = false
    private var infoTask: Task<Void, Never>?
    /// 0xC1 连接包整个 BLE 会话只发一次；重复发会让老款机状态错乱、第二次打印无响应
    private var didConnectPacket = false
    /// b1 老款连接后握手只做一次
    private var didB1Handshake = false

    private struct Waiter {
        let id = UUID()
        let opcode: UInt8
        let cont: CheckedContinuation<[UInt8], Error>
        var timeoutTask: Task<Void, Never>?
    }
    private enum PrinterError: Error {
        case notConnected, timeout, unexpected(UInt8), noChar
    }

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    private func log(_ s: String) {
        logs.append(s)
        if logs.count > 200 { logs.removeFirst() }
    }
    func clearLogs() { logs = [] }

    // MARK: - 扫描与连接

    func startScan() {
        guard central.state == .poweredOn else {
            state = "蓝牙未开启"
            log("⚠️ 蓝牙未开启或未授权")
            return
        }
        discovered = []
        // 允许重复回调，以便收到扫描响应包补齐 LocalName（序列号常在其中）
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        scanStarted = true
        state = "扫描中…"
        log("🔍 开始扫描精臣打印机（B3S / B 系列）")
    }

    func stopScan() {
        central.stopScan()
        scanStarted = false
    }

    func connect(_ d: DiscoveredDevice) {
        let p = d.peripheral
        stopScan()
        peripheral = p
        state = "连接中…"
        connectedName = d.name
        serialNumber = d.serialHint
        modelInfo = ""
        firmwareInfo = ""
        hardwareInfo = ""
        batteryInfo = ""
        btAddress = ""
        log("🔗 连接 \(d.name)（\(d.serialHint.isEmpty ? "无SN线索" : "SN线索 \(d.serialHint)")）…")
        central.connect(p, options: nil)
    }

    func disconnect() {
        infoTask?.cancel()
        infoTask = nil
        if let p = peripheral { central.cancelPeripheralConnection(p) }
        peripheral = nil
        writeChar = nil
        didConnectPacket = false
        didB1Handshake = false
        notifyBuf.removeAll()
        state = "未连接"
        connectedName = ""
        serialNumber = ""
        modelInfo = ""
        firmwareInfo = ""
        hardwareInfo = ""
        batteryInfo = ""
        btAddress = ""
        log("🔌 已断开")
    }

    // MARK: - 设备信息 / 序列号读取

    /// 0x40 + key 查询打印机信息，key=0x0B 应答 0x4B 即序列号
    private func startDeviceInfoRead() {
        infoTask?.cancel()
        infoTask = Task { @MainActor in
            do {
                try await ensureConnected()
                await readPrinterInfo()
            } catch {
                log("⚠️ 设备信息查询失败: \(error.localizedDescription)")
            }
        }
    }

    func readPrinterInfo() async {
        guard writeChar != nil else { return }
        let keys: [(UInt8, String)] = [
            (0x0B, "序列号"), (0x08, "型号ID"), (0x09, "固件版本"),
            (0x0A, "电量"), (0x0D, "蓝牙地址"), (0x0C, "硬件版本")
        ]
        for (key, label) in keys {
            let resp = 0x40 &+ key
            guard let data = try? await send(0x40, [key], expect: resp, timeout: 2.0) else {
                log("ℹ️ \(label) (0x\(String(format: "%02X", resp))) 无应答")
                continue
            }
            log("📋 \(label) 0x\(String(format: "%02X", resp)): \(data.hex)")
            switch key {
            case 0x0B:
                let sn = Self.decodeSerial(data)
                if !sn.isEmpty {
                    serialNumber = sn
                    log("🏷 打印机序列号: \(sn)")
                }
            case 0x08:
                if data.count >= 2 {
                    let id = (Int(data[0]) << 8) | Int(data[1])
                    modelInfo = "型号ID \(id)\(Self.modelName(id).map { " (\($0))" } ?? "")"
                } else if data.count == 1 {
                    modelInfo = "型号ID \(data[0])\(Self.modelName(Int(data[0])).map { " (\($0))" } ?? "")"
                }
            case 0x09:
                // 新版机型可能直接回 ASCII 版本号，老款为 u16 /100
                let printable = data.filter { $0 >= 0x20 && $0 <= 0x7E }
                if data.count >= 4, printable.count == data.count,
                   let s = String(bytes: data, encoding: .utf8) {
                    firmwareInfo = "v\(s.trimmingCharacters(in: .whitespacesAndNewlines))"
                } else if data.count >= 2 {
                    let v = (Int(data[0]) << 8) | Int(data[1])
                    firmwareInfo = String(format: "v%.2f", Double(v) / 100.0)
                }
            case 0x0A:
                if let first = data.first {
                    batteryInfo = first <= 4 ? "电量 \(first)/4 格" : "电量 \(first)%"
                }
            case 0x0D:
                if data.count >= 6 {
                    btAddress = data.prefix(6).reversed().map { String(format: "%02X", $0) }.joined(separator: ":")
                }
            case 0x0C:
                if data.count >= 2 {
                    let v = (Int(data[0]) << 8) | Int(data[1])
                    hardwareInfo = String(format: "硬件 v%.2f", Double(v) / 100.0)
                }
            default: break
            }
        }
        log("✅ 设备信息读取结束")
    }

    // MARK: - 打印入口

    /// 连接握手：0xC1 连接包整个 BLE 会话只发一次（重复发会让老款机第二次打印无响应）
    /// b1 老款另需连接后握手，否则打印机会收下所有命令却不出纸
    private func ensureConnected() async throws {
        if !didConnectPacket {
            let conn = try await sendRaw([0x03, 0x55, 0x55, 0xC1, 0x01, 0x01, 0xC1, 0xAA, 0xAA],
                                         expect: 0xC2, timeout: 3)
            log("🤝 连接握手 C2: \(conn.hex)")
            didConnectPacket = true
        }
        if useB1Task && !didB1Handshake {
            _ = try? await send(0xA5, [1], expect: 0xB5, timeout: 2) // PrinterStatusData
            _ = try? await send(0xDC, [0x04], expect: 0xD9, timeout: 2) // Heartbeat
            didB1Handshake = true
            log("🔑 b1 老款握手完成")
        }
    }

    func printLabel(_ bitmap: LabelBitmap, copies: Int = 1) async {
        guard peripheral != nil, writeChar != nil else {
            lastResult = "请先连接打印机"
            log("⚠️ 未连接打印机")
            return
        }
        guard !isPrinting else {
            lastResult = "正在打印中，请稍候"
            log("⚠️ 上一次打印尚未结束，忽略重复点击")
            return
        }
        isPrinting = true
        defer { isPrinting = false }
        do {
            // 等待设备信息/序列号查询结束，避免与打印命令应答串台
            await infoTask?.value
            // 清理上次残留的帧与等待者，避免旧应答串台导致下一次打印卡死
            notifyBuf.removeAll()
            for w in waiters { w.timeoutTask?.cancel(); w.cont.resume(throwing: PrinterError.timeout) }
            waiters.removeAll()

            log("🖨 开始打印 \(bitmap.width)×\(bitmap.height)px × \(copies) 份 [\(useB1Task ? "b1老款" : "v4")]")
            try await ensureConnected()

            // 设置浓度 / 纸张类型
            _ = try await send(0x21, [density], expect: 0x31)   // SetDensity
            _ = try await send(0x23, [1], expect: 0x33)         // SetLabelType: 间隙纸

            let totalCopies = max(1, min(copies, 20))
            let pagesHi = UInt8(totalCopies >> 8), pagesLo = UInt8(totalCopies & 0xFF)
            if useB1Task {
                _ = try await send(0x01, [pagesHi, pagesLo, 0, 0, 0, 0, 0], expect: 0x02) // PrintStart(b1, 7B)
            } else {
                _ = try await send(0x01, [pagesHi, pagesLo, 0, 0, 0, 0, 0, 1, 0], expect: 0x02) // PrintStart(v4, 9B)
                // v4: 单向 PrintStatus + 30ms 延时
                _ = try? await send(0xA3, [1], expect: nil)
                try? await Task.sleep(nanoseconds: 30_000_000)
            }

            let H = UInt16(bitmap.height), W = UInt16(bitmap.width)
            for _ in 0..<totalCopies {
                if useB1Task {
                    _ = try await send(0x03, [1], expect: 0x04) // PageStart
                    _ = try await send(0x13, [UInt8(H >> 8), UInt8(H & 0xFF), UInt8(W >> 8), UInt8(W & 0xFF), 0, 1], expect: 0x14)
                } else {
                    _ = try await send(0x13, [UInt8(H >> 8), UInt8(H & 0xFF), UInt8(W >> 8), UInt8(W & 0xFF), 0, 1, 0,0,0,0,0,0,0], expect: 0x14)
                }
                try await sendRows(bitmap)
                // 老款 E3->E4 应答实测可达 2.0~2.7s，放宽到 8s 防误判超时
                _ = try await send(0xE3, [1], expect: 0xE4, timeout: 8)
                // 轮询打印进度直到 page >= 1（总约 25s）
                var done = false
                for _ in 0..<50 {
                    let st = try await send(0xA3, [1], expect: 0xB3, timeout: 2.0)
                    if st.count >= 3 {
                        let page = (Int(st[1]) << 8) | Int(st[2])
                        if page >= 1 { done = true; break }
                    }
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
                log(done ? "✅ 一页打印完成" : "⚠️ 未收到打印完成确认，继续")
            }
            _ = try await send(0xF3, [1], expect: 0xF4, timeout: 5) // PrintEnd
            // b1 结束后查询一次状态，让打印机回到空闲态，避免第二张无响应
            if useB1Task {
                _ = try? await send(0xA3, [1], expect: 0xB3, timeout: 1.5)
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            lastResult = "打印完成 ✓"
            log("🎉 打印任务完成")
        } catch {
            lastResult = "打印失败：\(error.localizedDescription)"
            log("❌ \(lastResult)")
            log("💡 若反复失败，请重启打印机并重新连接")
        }
    }

    /// 行数据压缩发送：连续空行用 0x84 游程，非空行用 0x85 位图
    private func sendRows(_ bmp: LabelBitmap) async throws {
        var row = 0
        while row < bmp.height {
            let line = bmp.rows[row]
            let isEmpty = line.allSatisfy { $0 == 0 }
            // 统计连续相同行（最大 run=200）
            var run = 1
            while row + run < bmp.height && run < 200 && bmp.rows[row + run] == line { run += 1 }
            if isEmpty {
                _ = try await send(0x84, [UInt8(row >> 8), UInt8(row & 0xFF), UInt8(run)], expect: nil)
            } else {
                let total = line.reduce(0) { $0 + $1.nonzeroBitCount }
                var payload: [UInt8] = [
                    UInt8(row >> 8), UInt8(row & 0xFF), 0x00,
                    UInt8(total & 0xFF), UInt8(total >> 8), UInt8(run)
                ]
                payload.append(contentsOf: line)
                _ = try await send(0x85, payload, expect: nil)
            }
            row += run
            // b1 老款是 WRITE_NO_RESPONSE，每行之间需 ~10ms 节流，否则静默丢行→后续卡死
            if useB1Task {
                try? await Task.sleep(nanoseconds: 10_000_000)
            } else if row % 24 == 0 {
                try? await Task.sleep(nanoseconds: 8_000_000)
            }
        }
    }

    // MARK: - 帧组装与收发

    /// [55 55 cmd len data crc AA AA]
    static func frame(_ cmd: UInt8, _ data: [UInt8]) -> [UInt8] {
        var crc = cmd ^ UInt8(data.count)
        for d in data { crc ^= d }
        var f: [UInt8] = [0x55, 0x55, cmd, UInt8(data.count)]
        f.append(contentsOf: data)
        f.append(crc)
        f.append(contentsOf: [0xAA, 0xAA])
        return f
    }

    private func send(_ cmd: UInt8, _ data: [UInt8] = [], expect: UInt8?, timeout: TimeInterval = 3.0) async throws -> [UInt8] {
        try await sendRaw(Self.frame(cmd, data), expect: expect, timeout: timeout)
    }

    private func sendRaw(_ bytes: [UInt8], expect: UInt8?, timeout: TimeInterval = 3.0) async throws -> [UInt8] {
        guard let char = writeChar, let p = peripheral else { throw PrinterError.notConnected }
        log("→ TX \(bytes.hex)")
        if let expect {
            return try await withCheckedThrowingContinuation { cont in
                var w = Waiter(opcode: expect, cont: cont)
                let wid = w.id
                // 先注册再写，避免应答先到丢失
                waiters.append(w)
                let task = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                    guard let self else { return }
                    if let idx = self.waiters.firstIndex(where: { $0.id == wid }) {
                        self.waiters.remove(at: idx)
                        cont.resume(throwing: PrinterError.timeout)
                        self.log("⏱ 等待 0x\(String(format:"%02X", expect)) 应答超时")
                    }
                }
                if let idx = self.waiters.firstIndex(where: { $0.id == wid }) {
                    self.waiters[idx].timeoutTask = task
                }
                Task { @MainActor [weak self] in
                    await self?.writeChunks(bytes, to: char, peripheral: p)
                }
            }
        } else {
            await writeChunks(bytes, to: char, peripheral: p)
            return []
        }
    }

    /// 按 MTU 允许长度分片写（BLE 默认 20B，长行位图必须分片）
    /// b1 老款每片之间节流 ~10ms，避免连续突发写入被静默丢弃
    private func writeChunks(_ bytes: [UInt8], to char: CBCharacteristic, peripheral: CBPeripheral) async {
        let maxLen = max(20, peripheral.maximumWriteValueLength(for: .withoutResponse))
        var i = 0
        while i < bytes.count {
            let end = min(i + maxLen, bytes.count)
            let chunk = Data(bytes[i..<end])
            peripheral.writeValue(chunk, for: char, type: char.properties.contains(.write) ? .withResponse : .withoutResponse)
            i = end
            if useB1Task && i < bytes.count { try? await Task.sleep(nanoseconds: 10_000_000) }
        }
    }

    /// 从通知流中按 55 55 ... AA AA 切帧并分发给等待者
    private func ingest(_ data: Data) {
        notifyBuf.append(contentsOf: [UInt8](data))
        while true {
            guard let s = notifyBuf.firstIndex(of: 0x55) else {
                if notifyBuf.count > 512 { notifyBuf = [] }
                return
            }
            if s + 1 >= notifyBuf.count {
                if s > 0 { notifyBuf.removeFirst(s) }
                return
            }
            if notifyBuf[s + 1] != 0x55 {
                notifyBuf.removeFirst(s + 1) // 单个 0x55 不是帧头，跳过继续找
                continue
            }
            if s > 0 { notifyBuf.removeFirst(s) }
            guard notifyBuf.count >= 6 else { return }
            let cmd = notifyBuf[2]
            let len = Int(notifyBuf[3])
            let total = 4 + len + 3 // 55 55 cmd len data crc AA AA
            guard notifyBuf.count >= total else { return }
            let frame = Array(notifyBuf[..<total])
            notifyBuf.removeFirst(total)
            guard frame[total - 2] == 0xAA && frame[total - 1] == 0xAA else { continue }
            let payload = Array(frame[4..<(4 + len)])
            log("← RX \(frame.hex)")
            // 分发：精确 opcode 优先，其次响应码 = 请求码+0x10 的兜底
            if let idx = waiters.firstIndex(where: { $0.opcode == cmd }) {
                let w = waiters.remove(at: idx)
                w.timeoutTask?.cancel()
                w.cont.resume(returning: payload)
            }
        }
    }
}

// MARK: - CoreBluetooth 代理

extension NiimbotPrinter: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor in
            if central.state != .poweredOn { self.state = "蓝牙不可用" }
        }
    }
    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String : Any], rssi RSSI: NSNumber) {
        let advName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let name = (peripheral.name?.isEmpty == false ? peripheral.name : advName) ?? ""
        let rssi = RSSI.intValue
        let mfg = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
        let mfgHex = mfg?.map { String(format: "%02X", $0) }.joined() ?? ""
        let svcs = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID])?.map { $0.uuidString } ?? []
        Task { @MainActor in
            guard self.scanStarted else { return }
            let isNM = Self.isNiimbotName(name) || svcs.contains(Self.serviceUUID.uuidString) || Self.isNiimbotMfg(mfgHex)
            let snHint = Self.serialFromName(name)
            if let idx = self.discovered.firstIndex(where: { $0.peripheral.identifier == peripheral.identifier }) {
                let old = self.discovered[idx]
                self.discovered[idx].rssi = rssi
                self.discovered[idx].isNiimbot = old.isNiimbot || isNM
                // 扫描响应包稍后到达时补齐广播名与序列号
                if !name.isEmpty && (old.name.isEmpty || old.name != name) {
                    self.discovered[idx].name = name
                    self.log("📡 补齐名称: \(name)\(snHint.isEmpty ? "" : " · SN \(snHint)")")
                }
                if !snHint.isEmpty && old.serialHint.isEmpty {
                    self.discovered[idx].serialHint = snHint
                    self.log("🏷 广播序列号: \(snHint)")
                }
                if !mfgHex.isEmpty && old.advHex.isEmpty { self.discovered[idx].advHex = mfgHex }
            } else {
                let display = name.isEmpty ? "未命名蓝牙设备 (\(Self.shortID(peripheral.identifier.uuidString)))" : name
                let d = DiscoveredDevice(id: UUID(), peripheral: peripheral, name: display,
                                         rssi: rssi, serialHint: snHint, advHex: mfgHex, isNiimbot: isNM)
                self.discovered.append(d)
                self.log("📡 发现 \(display) · RSSI \(rssi)\(snHint.isEmpty ? "" : " · SN \(snHint)")\(mfgHex.isEmpty ? "" : " · 厂商数据 \(mfgHex)")")
            }
            // 精臣设备优先，信号强的靠前
            self.discovered.sort { a, b in
                if a.isNiimbot != b.isNiimbot { return a.isNiimbot }
                return a.rssi > b.rssi
            }
            if self.discovered.count > 40 { self.discovered = Array(self.discovered.prefix(40)) }
        }
    }
    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        Task { @MainActor in
            self.state = "发现服务…"
            if let d = self.discovered.first(where: { $0.peripheral.identifier == peripheral.identifier }) {
                self.connectedName = d.name
                self.serialNumber = d.serialHint
            } else {
                self.connectedName = peripheral.name ?? "精臣打印机"
            }
            peripheral.delegate = self
            peripheral.discoverServices([Self.serviceUUID])
        }
    }
    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        Task { @MainActor in
            self.state = "连接失败"
            self.log("❌ 连接失败: \(error?.localizedDescription ?? "")")
        }
    }
    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        Task { @MainActor in
            self.state = "未连接"
            self.writeChar = nil
            self.didConnectPacket = false
            self.didB1Handshake = false
            self.notifyBuf.removeAll()
            self.serialNumber = ""
            self.modelInfo = ""
            self.firmwareInfo = ""
            self.hardwareInfo = ""
            self.batteryInfo = ""
            self.btAddress = ""
            self.log("🔌 连接断开")
        }
    }
}

extension NiimbotPrinter: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        Task { @MainActor in
            if let error { self.log("⚠️ 发现服务失败: \(error.localizedDescription)"); return }
            guard let services = peripheral.services else { return }
            for svc in services where svc.uuid == Self.serviceUUID {
                peripheral.discoverCharacteristics([Self.charUUID], for: svc)
            }
        }
    }
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        Task { @MainActor in
            guard let chars = service.characteristics else { return }
            for c in chars where c.uuid == Self.charUUID {
                self.writeChar = c
                peripheral.setNotifyValue(true, for: c)
                self.state = "已连接 ✓"
                self.log("✅ 数据通道就绪: \(c.uuid.uuidString)")
                // 主动读取序列号等设备信息（0x40 0x0B -> 0x4B）
                self.startDeviceInfoRead()
            }
        }
    }
    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        Task { @MainActor in
            if let error { self.log("⚠️ 通知订阅失败: \(error.localizedDescription)") }
        }
    }
    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value else { return }
        Task { @MainActor in self.ingest(data) }
    }
}

// MARK: - 序列号 / 广播名解析工具

extension NiimbotPrinter {
    /// 0x4B 应答：≥8 字节且可打印按 ASCII 序列号，否则取前 4 字节 hex
    static func decodeSerial(_ data: [UInt8]) -> String {
        let trimmed = Array(data.prefix(while: { $0 != 0 }))
        guard !trimmed.isEmpty else { return "" }
        let printable = trimmed.filter { $0 >= 0x20 && $0 <= 0x7E }
        if trimmed.count >= 8, printable.count == trimmed.count,
           let s = String(bytes: trimmed, encoding: .utf8) {
            return s.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed.prefix(4).map { String(format: "%02X", $0) }.joined()
    }

    /// 从广播名提取序列号线索，例如 B3S-20240912、B1-A1B2C3
    static func serialFromName(_ name: String) -> String {
        guard !name.isEmpty else { return "" }
        let pattern = "(?i)(?:B3S|B1S|B21S|B21|B3|B1|D11|D110|D101|B16|B18|NIIMBOT)[-_ ]?([A-Za-z0-9]{4,})"
        if let re = try? NSRegularExpression(pattern: pattern),
           let m = re.firstMatch(in: name, range: NSRange(location: 0, length: name.utf16.count)),
           m.numberOfRanges > 1,
           let r = Range(m.range(at: 1), in: name) {
            return String(name[r])
        }
        // 兜底：名字中的长数字串
        let digits = name.filter { $0.isNumber }
        return digits.count >= 6 ? digits : ""
    }

    static func isNiimbotName(_ name: String) -> Bool {
        let u = name.uppercased()
        return ["B3S", "B1-", "B1_", "B21", "D11", "D110", "D101", "B16", "B18", "NIIMBOT"].contains { u.contains($0) }
    }

    static func isNiimbotMfg(_ hex: String) -> Bool {
        let u = hex.uppercased()
        return ["423353", "424931", "4E4949", "423231"].contains { u.contains($0) }
    }

    static func modelName(_ id: Int) -> String? {
        switch id {
        case 256, 260, 262: return "B3S"
        case 4096: return "B1"
        case 272, 273, 274: return "B3S P"
        case 512, 513, 514: return "D11"
        default: return nil
        }
    }

    static func shortID(_ uuid: String) -> String {
        String(uuid.replacingOccurrences(of: "-", with: "").prefix(4).uppercased())
    }
}

// MARK: - 工具

extension Array where Element == UInt8 {
    var hex: String { map { String(format: "%02X", $0) }.joined(separator: " ") }
}
