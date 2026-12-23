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

@MainActor
final class NiimbotPrinter: NSObject, ObservableObject {
    static let serviceUUID = CBUUID(string: "e7810a71-73ae-499d-8c15-faa9aef0c3f2")
    static let charUUID = CBUUID(string: "bef8d6c9-9c21-4c9e-b632-bd58c1009f9f")

    @Published private(set) var state: String = "未连接"
    @Published private(set) var connectedName: String = ""
    @Published private(set) var discovered: [CBPeripheral] = []
    @Published private(set) var logs: [String] = []
    @Published private(set) var isPrinting = false
    @Published private(set) var lastResult: String = ""
    @Published var density: UInt8 = 4          // 打印浓度 1~5（默认 4，更黑更清晰）
    @Published var useB1Task = false           // B3S 默认 v4；老款 B1/B21/D11 需打开

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var notifyBuf: [UInt8] = []
    private var waiters: [Waiter] = []
    private var scanStarted = false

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
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        scanStarted = true
        state = "扫描中…"
        log("🔍 开始扫描精臣打印机（B3S / B 系列）")
    }

    func stopScan() {
        central.stopScan()
        scanStarted = false
    }

    func connect(_ p: CBPeripheral) {
        stopScan()
        peripheral = p
        state = "连接中…"
        log("🔗 连接 \(p.name ?? "未知设备") …")
        central.connect(p, options: nil)
    }

    func disconnect() {
        if let p = peripheral { central.cancelPeripheralConnection(p) }
        peripheral = nil
        writeChar = nil
        state = "未连接"
        connectedName = ""
        log("🔌 已断开")
    }

    // MARK: - 打印入口

    func printLabel(_ bitmap: LabelBitmap, copies: Int = 1) async {
        guard peripheral != nil, writeChar != nil else {
            lastResult = "请先连接打印机"
            log("⚠️ 未连接打印机")
            return
        }
        isPrinting = true
        defer { isPrinting = false }
        do {
            log("🖨 开始打印 \(bitmap.width)×\(bitmap.height)px × \(copies) 份")
            // 0xC1 连接握手（原始固定包）
            let conn = try await sendRaw([0x03, 0x55, 0x55, 0xC1, 0x01, 0x01, 0xC1, 0xAA, 0xAA], expect: 0xC2, timeout: 3)
            log("🤝 连接握手 C2: \(conn.hex)")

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
                _ = try await send(0xE3, [1], expect: 0xE4, timeout: 6) // PageEnd
                // 轮询打印进度直到 page >= 1
                var done = false
                for _ in 0..<50 {
                    let st = try await send(0xA3, [1], expect: 0xB3, timeout: 1.0)
                    if st.count >= 3 {
                        let page = (Int(st[1]) << 8) | Int(st[2])
                        if page >= 1 { done = true; break }
                    }
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
                log(done ? "✅ 一页打印完成" : "⚠️ 未收到打印完成确认，继续")
            }
            _ = try await send(0xF3, [1], expect: 0xF4, timeout: 3) // PrintEnd
            lastResult = "打印完成 ✓"
            log("🎉 打印任务完成")
        } catch {
            lastResult = "打印失败：\(error.localizedDescription)"
            log("❌ \(lastResult)")
        }
    }

    /// 行数据压缩发送：连续空行用 0x84 游程，非空行用 0x85 位图
    private func sendRows(_ bmp: LabelBitmap) async throws {
        var row = 0
        let stride = (bmp.width + 7) / 8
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
            // 每发若干行让出一点时间，避免 BLE 缓冲拥塞
            if row % 24 == 0 { try? await Task.sleep(nanoseconds: 8_000_000) }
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
                self.writeChunks(bytes, to: char, peripheral: p)
            }
        } else {
            writeChunks(bytes, to: char, peripheral: p)
            return []
        }
    }

    /// 按 MTU 允许长度分片写（BLE 默认 20B，长行位图必须分片）
    private func writeChunks(_ bytes: [UInt8], to char: CBCharacteristic, peripheral: CBPeripheral) {
        let maxLen = max(20, peripheral.maximumWriteValueLength(for: .withoutResponse))
        var i = 0
        while i < bytes.count {
            let end = min(i + maxLen, bytes.count)
            let chunk = Data(bytes[i..<end])
            peripheral.writeValue(chunk, for: char, type: char.properties.contains(.write) ? .withResponse : .withoutResponse)
            i = end
        }
    }

    /// 从通知流中按 55 55 ... AA AA 切帧并分发给等待者
    private func ingest(_ data: Data) {
        notifyBuf.append(contentsOf: [UInt8](data))
        while true {
            guard let s = notifyBuf.firstIndex(of: 0x55), s + 1 < notifyBuf.count, notifyBuf[s + 1] == 0x55 else {
                if notifyBuf.count > 512 { notifyBuf = [] }
                return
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
        Task { @MainActor in
            guard let name = peripheral.name, !name.isEmpty else { return }
            // 优先显示精臣常见前缀，其余也列出便于发现新型号
            if !self.discovered.contains(where: { $0.identifier == peripheral.identifier }) {
                self.discovered.append(peripheral)
            }
        }
    }
    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        Task { @MainActor in
            self.state = "发现服务…"
            self.connectedName = peripheral.name ?? "精臣打印机"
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

// MARK: - 工具

extension Array where Element == UInt8 {
    var hex: String { map { String(format: "%02X", $0) }.joined(separator: " ") }
}
