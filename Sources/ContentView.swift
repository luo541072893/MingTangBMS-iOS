import SwiftUI

struct ContentView: View {
    @EnvironmentObject var ble: BLEManager

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                // 顶部状态栏
                statusHeader

                if ble.connectedDevice == nil {
                    DeviceScanView()
                } else {
                    BMSDetailView()
                }
            }
            .navigationTitle("明唐BMS")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    if ble.connectedDevice != nil {
                        Button("断开") { ble.disconnect() }
                    }
                }
            }
            .alert("提示", isPresented: Binding(
                get: { ble.lastError != nil },
                set: { if !$0 { ble.clearError() } }
            )) {
                Button("确定") { ble.clearError() }
            } message: {
                Text(ble.lastError ?? "")
            }
        }
        .navigationViewStyle(.stack)
    }

    private var statusHeader: some View {
        HStack {
            Circle()
                .fill(statusColor)
                .frame(width: 10, height: 10)
            Text(ble.connectionState.rawValue)
                .font(.subheadline)
                .foregroundColor(.secondary)
            Spacer()
            if let device = ble.connectedDevice {
                Text(device.name).font(.caption).foregroundColor(.secondary)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(Color(uiColor: .secondarySystemBackground))
    }

    private var statusColor: Color {
        switch ble.connectionState {
        case .ready, .connected: return .green
        case .connecting, .discovering, .scanning: return .orange
        case .failed: return .red
        default: return .gray
        }
    }
}

// MARK: - 设备扫描页
struct DeviceScanView: View {
    @EnvironmentObject var ble: BLEManager

    var body: some View {
        VStack {
            Button {
                if ble.isScanning { ble.stopScanning() } else { ble.startScanning() }
            } label: {
                Label(ble.isScanning ? "停止扫描" : "扫描BMS设备", systemImage: ble.isScanning ? "stop.circle" : "waveform")
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(ble.isScanning ? Color.red.opacity(0.15) : Color.blue.opacity(0.15))
                    .cornerRadius(10)
            }
            .padding()

            List {
                if ble.discoveredDevices.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "waveform")
                            .font(.system(size: 40))
                            .foregroundColor(Color(UIColor.tertiaryLabel))
                        Text(ble.isScanning ? "正在搜索…" : "未发现设备")
                            .font(.headline)
                        Text("打开BMS设备电源，靠近iPhone后点击上方扫描")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                } else {
                    ForEach(ble.discoveredDevices) { device in
                        Button {
                            ble.connect(to: device)
                        } label: {
                            HStack {
                                Image(systemName: "battery.100.bolt")
                                    .foregroundColor(.blue)
                                VStack(alignment: .leading) {
                                    Text(device.name).font(.headline)
                                    Text("信号 \(device.rssi) dBm").font(.caption).foregroundColor(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundColor(Color(UIColor.tertiaryLabel))
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
        }
    }
}

// MARK: - 设备详情/数据页
struct BMSDetailView: View {
    @EnvironmentObject var ble: BLEManager
    @State private var command = ""
    @State private var showRawData = false
    @State private var showDiagnostics = false

    var body: some View {
        // 整页可上下滑动，不再被诊断内容撑死
        ScrollView {
            VStack(spacing: 12) {
                // 数据展示区 (基于真机抓包解析)
                BMSDataDashboard(frames: ble.receivedFrames, state: ble.latestState, frameCount: ble.validFrameCount)

                // 原始帧开关（内容随外层滚动，不再内嵌固定高度 ScrollView）
                DisclosureGroup("原始报文 (\(ble.receivedFrames.count)帧)", isExpanded: $showRawData) {
                    VStack(alignment: .leading, spacing: 4) {
                        if ble.receivedFrames.isEmpty {
                            Text("(暂无数据帧)").font(.caption).foregroundColor(.secondary)
                        } else {
                            ForEach(Array(ble.receivedFrames.enumerated()), id: \.offset) { _, frame in
                                Text(frame)
                                    .font(.system(.caption, design: .monospaced))
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(Color(uiColor: .secondarySystemBackground).opacity(0.6))
                    .cornerRadius(8)
                }
                .font(.caption)
                .padding(.horizontal)

                // 诊断入口：点击后弹出独立窗口
                Button {
                    showDiagnostics = true
                } label: {
                    HStack {
                        Image(systemName: "wrench.and.screwdriver")
                        Text("连接诊断")
                        Spacer()
                        if ble.lastError != nil {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(.red)
                        }
                        Image(systemName: "chevron.right")
                            .foregroundColor(Color(UIColor.tertiaryLabel))
                    }
                    .font(.subheadline)
                    .padding()
                    .background(Color(uiColor: .secondarySystemBackground))
                    .cornerRadius(10)
                }
                .buttonStyle(.plain)
                .padding(.horizontal)

                // 指令发送区
                VStack(alignment: .leading, spacing: 8) {
                    Text("发送指令 (HEX 或文本)").font(.caption).foregroundColor(.secondary)
                    HStack {
                        TextField("如 5B524541445D 或文本指令", text: $command)
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled()
                        Button("发送") {
                            if isHex(command) {
                                ble.sendHexCommand(command)
                            } else {
                                ble.sendCommand(command)
                            }
                            command = ""
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(command.isEmpty)
                    }
                    HStack {
                        Button("重新读取数据") { ble.reconnectNow() }
                            .buttonStyle(.bordered)
                        Button("读参数") { ble.requestSettingData() }
                            .buttonStyle(.bordered)
                        Text("无数据时手动重发 stateread").font(.caption2).foregroundColor(.secondary)
                    }
                }
                .padding()
                .background(Color(uiColor: .secondarySystemBackground))
                .cornerRadius(10)
                .padding(.horizontal)
            }
            .padding(.top)
        }
        .sheet(isPresented: $showDiagnostics) {
            DiagnosticView()
                .environmentObject(ble)
        }
    }

    private func isHex(_ s: String) -> Bool {
        guard s.count % 2 == 0, !s.isEmpty else { return false }
        return s.allSatisfy { $0.isHexDigit }
    }
}

// MARK: - 独立诊断窗口
struct DiagnosticView: View {
    @EnvironmentObject var ble: BLEManager
    @Environment(\.presentationMode) var presentationMode

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    section("连接概览") {
                        diagRow("连接状态", ble.connectionState.rawValue)
                        diagRow("通知订阅", ble.notifySubscribed ? "✅ 已开启" : "❌ 未开启")
                        diagRow("设备", ble.connectedDevice?.name ?? "(未连接)")
                        diagRow("收到分片数", "\(ble.rawChunks.count)")
                        diagRow("完成帧数", "\(ble.receivedFrames.count)")
                        diagRow("当前缓冲", ble.pendingBuffer.isEmpty ? "(空)" : "\(ble.pendingBuffer.count) 字符: \(ble.pendingBuffer)")
                        if let err = ble.lastError {
                            HStack(alignment: .top) {
                                Text("错误").foregroundColor(.secondary).frame(width: 76, alignment: .leading)
                                Text(err).foregroundColor(.red).textSelection(.enabled)
                                Spacer()
                            }
                            .font(.caption)
                        }
                    }

                    section("服务 / 特征发现过程 (\(ble.diagnosticLog.count) 条)") {
                        if ble.diagnosticLog.isEmpty {
                            Text("(暂无日志)").font(.caption2).foregroundColor(.secondary)
                        } else {
                            ForEach(Array(ble.diagnosticLog.enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.system(.caption2, design: .monospaced))
                                    .textSelection(.enabled)
                            }
                        }
                    }

                    section("最近收到的原始字节分片") {
                        if ble.rawChunks.isEmpty {
                            Text("(暂无分片)").font(.caption2).foregroundColor(.secondary)
                        } else {
                            ForEach(Array(ble.rawChunks.suffix(20).enumerated()), id: \.offset) { _, chunk in
                                Text(chunk)
                                    .font(.system(.caption2, design: .monospaced))
                                    .textSelection(.enabled)
                                    .foregroundColor(.blue)
                            }
                        }
                    }

                    Button {
                        UIPasteboard.general.string = diagnosticText
                    } label: {
                        Label("复制全部诊断信息", systemImage: "doc.on.doc")
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Color.blue.opacity(0.12))
                            .cornerRadius(10)
                    }
                    .buttonStyle(.plain)

                    Text("复制后可直接粘贴发给我，便于定位协议问题")
                        .font(.caption2).foregroundColor(.secondary)
                }
                .padding()
            }
            .navigationTitle("连接诊断")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { presentationMode.wrappedValue.dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.bold())
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color(uiColor: .secondarySystemBackground).opacity(0.6))
        .cornerRadius(8)
    }

    private func diagRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label).foregroundColor(.secondary).frame(width: 76, alignment: .leading)
            Text(value).textSelection(.enabled)
            Spacer()
        }
        .font(.caption)
    }

    private var diagnosticText: String {
        var lines: [String] = []
        lines.append("状态: \(ble.connectionState.rawValue)")
        lines.append("通知: \(ble.notifySubscribed)")
        lines.append("设备: \(ble.connectedDevice?.name ?? "无")")
        lines.append("分片: \(ble.rawChunks.count) / 帧: \(ble.receivedFrames.count)")
        lines.append("缓冲: \(ble.pendingBuffer)")
        if let err = ble.lastError { lines.append("错误: \(err)") }
        lines.append("--- 发现日志 ---")
        lines.append(contentsOf: ble.diagnosticLog)
        lines.append("--- 原始分片 ---")
        lines.append(contentsOf: Array(ble.rawChunks.suffix(20)))
        return lines.joined(separator: "\n")
    }
}

// MARK: - 数据仪表盘 (基于真机抓包解析)
struct BMSDataDashboard: View {
    let frames: [String]
    let state: BMSState
    let frameCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("电池数据").font(.headline)
                Spacer()
                Text("已收 \(frameCount) 帧").font(.caption).foregroundColor(.secondary)
            }

            if frameCount > 0 {
                // 解析出的字段
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    metricCard("总电压", state.packVoltage > 0 ? String(format: "%.2f V", state.packVoltage) : "—")
                    metricCard("电流", String(format: "%.2f A", state.current))
                    metricCard("电量 SOC", state.soc > 0 ? String(format: "%.0f %%", state.soc) : "—")
                    metricCard("温度", state.temperature != 0 ? String(format: "%.1f ℃", state.temperature) : "—")
                    metricCard("电芯串数", state.cellCount > 0 ? "\(state.cellCount) S" : "—")
                    cellMetricCards(state.cellVoltages)
                    metricCard("满容量", state.fullCapacity > 0 ? String(format: "%.1f Ah", state.fullCapacity) : "—")
                    metricCard("剩余容量", state.remainingCapacity > 0 ? String(format: "%.1f Ah", state.remainingCapacity) : "—")
                }
                // 各串电压
                if !state.cellVoltages.isEmpty {
                    DisclosureGroup("各串电压 (\(state.cellVoltages.count) 串)") {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            ForEach(Array(state.cellVoltages.enumerated()), id: \.offset) { idx, v in
                                HStack {
                                    Text("\(idx + 1)").font(.caption2).foregroundColor(.secondary)
                                    Spacer()
                                    Text(String(format: "%.0f", v)).font(.caption2)
                                }
                            }
                        }
                    }
                    .font(.caption)
                }
                if !state.serial.isEmpty {
                    Text("序列号: \(state.serial)").font(.caption2).foregroundColor(.secondary)
                        .textSelection(.enabled)
                }
                if !state.firmware.isEmpty {
                    Text("固件: \(state.firmware)").font(.caption2).foregroundColor(.secondary)
                        .lineLimit(2).textSelection(.enabled)
                }
                // TLV 原始字段(调试字段映射)
                if !state.rawFields.isEmpty {
                    DisclosureGroup("原始字段 (\(state.rawFields.count))") {
                        ForEach(Array(state.rawFields.enumerated()), id: \.offset) { _, f in
                            HStack {
                                Text(String(format: "ID 0x%02X", f.id))
                                Spacer()
                                Text("\(f.value) (0x\(String(f.value, radix: 16).uppercased()))")
                            }
                            .font(.caption2)
                        }
                    }
                    .font(.caption)
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "battery.100")
                        .font(.system(size: 30))
                        .foregroundColor(Color(UIColor.tertiaryLabel))
                    Text("等待设备数据…").font(.headline)
                    Text("连接后 App 会自动写 stateread 命令请求数据（约 6 秒刷新）。若长时间无数据请点下方「重新读取数据」")
                        .font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding()
            }
        }
        .padding()
        .background(Color(uiColor: .secondarySystemBackground))
        .cornerRadius(10)
        .padding(.horizontal)
    }

    @ViewBuilder
    private func cellMetricCards(_ cells: [Double]) -> some View {
        if !cells.isEmpty {
            metricCard("最高单体", String(format: "%.0f mV", cells.max() ?? 0))
            metricCard("最低单体", String(format: "%.0f mV", cells.min() ?? 0))
        }
    }

    private func metricCard(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundColor(.secondary)
            Text(value).font(.system(size: 17, weight: .semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(Color(uiColor: .systemBackground))
        .cornerRadius(8)
    }
}

struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        ContentView()
            .environmentObject(BLEManager())
    }
}
