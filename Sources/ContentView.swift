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
    @State private var showDiagnostics = true

    var body: some View {
        VStack(spacing: 12) {
            // 数据展示区(数据驱动, 具体字段待真机抓包校准)
            BMSDataDashboard(frames: ble.receivedFrames)

            // 原始帧开关
            DisclosureGroup("原始报文 (\(ble.receivedFrames.count)帧)", isExpanded: $showRawData) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(ble.receivedFrames, id: \.self) { frame in
                            Text(frame)
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                        }
                    }
                }
                .frame(maxHeight: 160)
            }
            .padding(.horizontal)

            // ===== 诊断区 (定位"读取不到数据") =====
            DisclosureGroup("🔧 连接诊断", isExpanded: $showDiagnostics) {
                VStack(alignment: .leading, spacing: 6) {
                    diagRow("连接状态", ble.connectionState.rawValue)
                    diagRow("通知订阅", ble.notifySubscribed ? "✅ 已开启" : "❌ 未开启")
                    diagRow("收到分片数", "\(ble.rawChunks.count)")
                    diagRow("完成帧数", "\(ble.receivedFrames.count)")
                    diagRow("当前缓冲", ble.pendingBuffer.isEmpty ? "(空)" : "\(ble.pendingBuffer.count) 字符: \(ble.pendingBuffer)")

                    if let err = ble.lastError {
                        Text("错误: \(err)").font(.caption).foregroundColor(.red)
                    }

                    Text("服务/特征发现过程:").font(.caption.bold()).padding(.top, 4)
                    ForEach(ble.diagnosticLog, id: \.self) { line in
                        Text(line).font(.system(.caption2, design: .monospaced))
                            .textSelection(.enabled)
                    }

                    Text("最近收到的原始字节分片:").font(.caption.bold()).padding(.top, 4)
                    ForEach(Array(ble.rawChunks.suffix(8).enumerated()), id: \.offset) { _, chunk in
                        Text(chunk).font(.system(.caption2, design: .monospaced))
                            .textSelection(.enabled)
                            .foregroundColor(.blue)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(Color(uiColor: .secondarySystemBackground).opacity(0.6))
                .cornerRadius(8)
            }
            .font(.caption)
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
                    Button("读取数据") { ble.readValue() }
                        .buttonStyle(.bordered)
                }
            }
            .padding()
            .background(Color(uiColor: .secondarySystemBackground))
            .cornerRadius(10)
            .padding(.horizontal)
        }
        .padding(.top)
    }

    private func isHex(_ s: String) -> Bool {
        guard s.count % 2 == 0, !s.isEmpty else { return false }
        return s.allSatisfy { $0.isHexDigit }
    }

    private func diagRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label).foregroundColor(.secondary).frame(width: 76, alignment: .leading)
            Text(value).textSelection(.enabled)
            Spacer()
        }
        .font(.caption)
    }
}

// MARK: - 数据仪表盘 (数据驱动, 字段解析待校准)
struct BMSDataDashboard: View {
    let frames: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("电池数据").font(.headline)
            if let last = frames.last {
                // 此处展示数据项。安卓版从HEX帧解析出 SOC/电压/温度/电流等字段,
                // 具体字节偏移需要从真机抓包校准(见 PROTOCOL.md "字段待校准"章节)
                HStack {
                    Text("最新帧长度: \(last.count/2) 字节")
                    Spacer()
                    Text("结束标志: \(last.hasSuffix(BLEManager.frameEndHex) ? "有效" : "无")")
                        .foregroundColor(last.hasSuffix(BLEManager.frameEndHex) ? .green : .red)
                }
                .font(.caption)

                Divider()

                Text("解析说明：协议帧结构已逆向，但各数据字段（SOC/电压/温度/电流/继电器状态等）")
                    .font(.caption) + Text("的具体字节偏移需使用真机抓取的报文校准").font(.caption).bold()
                    + Text("。把一帧真实数据发我即可完成解析映射。").font(.caption)
                    .foregroundColor(.secondary)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "battery.100")
                        .font(.system(size: 30))
                        .foregroundColor(Color(UIColor.tertiaryLabel))
                    Text("暂无数据").font(.headline)
                    Text("连接设备后数据将显示在此").font(.caption).foregroundColor(.secondary)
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
}

struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        ContentView()
            .environmentObject(BLEManager())
    }
}
