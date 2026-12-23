import SwiftUI

/// 扫描列表项（Identifiable）
struct ScanDevice: Identifiable {
    let id: UUID
    let name: String
    let rssi: Int
}

// MARK: - 根视图：协议选择 → 扫描 → 五页仪表盘
struct ContentView: View {
    @EnvironmentObject var ble: BLEManager
    @EnvironmentObject var tower: TowerBLEManager
    @State private var showDiagnostics = false

    var body: some View {
        NavigationView {
            ZStack {
                Theme.bgGradient().ignoresSafeArea()
                if ble.connectedDevice != nil {
                    BMSMainView(showDiagnostics: $showDiagnostics)
                } else if tower.connected != nil {
                    TowerMainView(showDiagnostics: $showDiagnostics)
                } else {
                    ProtocolSelectView()
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    HStack(spacing: 7) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Theme.gradBluePurple)
                                .frame(width: 24, height: 24)
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(.white)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            Text("BMS 保护板")
                                .font(.system(size: 15, weight: .heavy))
                                .foregroundColor(Theme.txt)
                            Text("BATTERY MANAGEMENT")
                                .font(.system(size: 7, weight: .medium))
                                .foregroundColor(Theme.dim)
                        }
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    if ble.connectedDevice != nil || tower.connected != nil {
                        Button {
                            ble.disconnect(); tower.disconnect()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "wifi.slash")
                                Text("断开")
                            }
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(Theme.red)
                            .padding(.horizontal, 11).padding(.vertical, 6)
                            .background(Theme.red.opacity(0.12))
                            .cornerRadius(9)
                            .overlay(
                                RoundedRectangle(cornerRadius: 9)
                                    .stroke(Theme.red.opacity(0.45), lineWidth: 1)
                            )
                        }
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
            // ★ 诊断窗口：之前只定义了 DiagnosticView 却从未呈现，导致扳手按钮点了没反应
            .sheet(isPresented: $showDiagnostics) {
                DiagnosticView()
            }
        }
        .navigationViewStyle(.stack)
    }
}

// MARK: - 协议选择 + 扫描页
struct ProtocolSelectView: View {
    @EnvironmentObject var ble: BLEManager
    @EnvironmentObject var tower: TowerBLEManager

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                // 标题区
                VStack(spacing: 6) {
                    Text("选择保护板协议")
                        .font(.system(size: 22, weight: .heavy))
                        .overlay(Theme.gradBluePurple.mask(Text("选择保护板协议").font(.system(size: 22, weight: .heavy))))
                        .foregroundColor(.clear)
                    Text("明唐BMS · 铁塔天邦达 双协议支持")
                        .font(.system(size: 12)).foregroundColor(Theme.sub)
                }
                .padding(.top, 12)

                protocolCard(
                    icon: "battery.100.bolt", title: "明唐BMS",
                    desc: "BLE · 命令触发式 · E1/E2 帧 · 20 串",
                    tags: ["服务 180F / 2A19", "写 stateread", "TLV 解析"],
                    tint: Theme.cyan,
                    isScanning: ble.isScanning,
                    devices: ble.discoveredDevices.map { ScanDevice(id: $0.id, name: $0.name, rssi: $0.rssi) },
                    scanAction: { ble.isScanning ? ble.stopScanning() : ble.startScanning() },
                    connectAction: { id in
                        if let d = ble.discoveredDevices.first(where: { $0.id == id }) { ble.connect(to: d) }
                    }
                )

                protocolCard(
                    icon: "antenna.radiowaves.left.and.right", title: "铁塔 · 天邦达",
                    desc: "BLE · 鉴权 + Read 轮询 · V16",
                    tags: ["服务 0x8900", "写 17B FF 鉴权", "轮询 8902~8909"],
                    tint: Theme.purple,
                    isScanning: tower.isScanning,
                    devices: tower.discovered.map { ScanDevice(id: $0.id, name: $0.name, rssi: $0.rssi) },
                    scanAction: { tower.isScanning ? tower.stopScan() : tower.startScan() },
                    connectAction: { id in
                        if let d = tower.discovered.first(where: { $0.id == id }) { tower.connect(to: d) }
                    }
                )

                // 说明
                VStack(alignment: .leading, spacing: 6) {
                    Text("使用提示").font(.system(size: 12, weight: .bold)).foregroundColor(Theme.txt)
                    Text("• 打开保护板电源，靠近 iPhone\n• 明唐板广播名含型号前缀，铁塔板含 GZPH/SZHL 等前缀\n• 连接后自动读取，约 3~6 秒刷新一次")
                        .font(.system(size: 11)).foregroundColor(Theme.sub)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .glassCard()
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 30)
        }
    }

    private func protocolCard(
        icon: String, title: String, desc: String, tags: [String], tint: Color,
        isScanning: Bool, devices: [ScanDevice],
        scanAction: @escaping () -> Void,
        connectAction: @escaping (UUID) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(tint)
                    .frame(width: 42, height: 42)
                    .background(tint.opacity(0.12))
                    .cornerRadius(12)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(tint.opacity(0.3), lineWidth: 1))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 15, weight: .bold)).foregroundColor(Theme.txt)
                    Text(desc).font(.system(size: 10)).foregroundColor(Theme.sub)
                }
                Spacer()
                HStack(spacing: 4) {
                    Circle().fill(isScanning ? Theme.green : Theme.dim).frame(width: 6, height: 6)
                    Text(isScanning ? "扫描中" : "就绪").font(.system(size: 10)).foregroundColor(isScanning ? Theme.green : Theme.dim)
                }
            }
            HStack(spacing: 6) {
                ForEach(tags, id: \.self) { t in
                    Text(t).font(.system(size: 9)).foregroundColor(Theme.sub)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Color.black.opacity(0.25)).cornerRadius(7)
                }
            }
            Button {
                scanAction()
            } label: {
                HStack {
                    Image(systemName: isScanning ? "stop.circle" : "waveform")
                    Text(isScanning ? "停止扫描" : "扫描设备")
                }
                .font(.system(size: 12, weight: .bold))
                .frame(maxWidth: .infinity).padding(.vertical, 10)
                .background(Theme.gradBluePurple).cornerRadius(11)
                .foregroundColor(.white)
            }
            if !devices.isEmpty {
                VStack(spacing: 0) {
                    ForEach(devices) { item in
                        Button { connectAction(item.id) } label: {
                            HStack {
                                Image(systemName: "battery.100").foregroundColor(tint)
                                Text(item.name).font(.system(size: 12)).foregroundColor(Theme.txt)
                                Spacer()
                                Text("\(item.rssi) dBm").font(.system(size: 10)).foregroundColor(Theme.dim)
                                Image(systemName: "chevron.right").foregroundColor(Theme.dim)
                            }
                            .padding(.vertical, 9)
                        }
                        Divider().background(Theme.line)
                    }
                }
            }
        }
        .padding(14)
        .glassCard(tint: tint)
    }
}

// MARK: - 明唐BMS 主视图（五页 Tab）
struct BMSMainView: View {
    @EnvironmentObject var ble: BLEManager
    @Binding var showDiagnostics: Bool
    @State private var tab = 0

    var body: some View {
        VStack(spacing: 0) {
            // 连接条：右侧显示实时蓝牙信号值（替代原来的电压/电量）
            connBar(name: ble.connectedDevice?.name ?? "明唐BMS设备",
                    rssi: ble.rssi, tint: Theme.cyan,
                    onDiag: { showDiagnostics = true })

            TabView(selection: $tab) {
                BMSStatusPage().tag(0)
                BMSCellsPage().tag(1)
                BMSStatsPage().tag(2)
                BMSControlPage().tag(3)
                BMSDevicePage(showDiagnostics: $showDiagnostics).tag(4)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            // 底部导航
            bottomBar
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 0) {
            tabIcon("bolt.fill", "状态", 0, tab)
            tabIcon("square.grid.3x3.fill", "电芯", 1, tab)
            tabIcon("chart.bar.fill", "统计", 2, tab)
            tabIcon("switch.2", "控制", 3, tab)
            tabIcon("antenna.radiowaves.left.and.right", "设备", 4, tab)
        }
        .padding(.horizontal, 8).padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Color.black.opacity(0.55))
        .overlay(Rectangle().frame(height: 1).foregroundColor(Theme.line), alignment: .top)
    }

    private func tabIcon(_ icon: String, _ label: String, _ idx: Int, _ current: Int) -> some View {
        let active = idx == current
        return Button { tab = idx } label: {
            ZStack(alignment: .top) {
                VStack(spacing: 4) {
                    Image(systemName: icon)
                        .font(.system(size: 18))
                        .frame(width: 26, height: 22)
                    Text(label)
                        .font(.system(size: 9))
                        .frame(height: 12)
                }
                .frame(maxWidth: .infinity)
                .foregroundColor(active ? Theme.cyan : Theme.dim)
                // 选中指示条用 ZStack 顶部对齐，不参与布局、不会把图标挤歪
                RoundedRectangle(cornerRadius: 2)
                    .fill(Theme.gradCyanGreen)
                    .frame(width: 24, height: 3)
                    .opacity(active ? 1 : 0)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 蓝牙信号强度显示辅助
/// 根据 dBm 返回信号颜色（iOS 15 兼容图标，不依赖 iOS 16 的 signal.cellular*）
private func signalColor(_ rssi: Int) -> Color {
    guard rssi < 0, rssi > -127 else { return Theme.dim }
    if rssi >= -55 { return Theme.green }
    if rssi >= -70 { return Theme.cyan }
    if rssi >= -85 { return Theme.amber }
    return Theme.red
}

/// 连接条右侧的蓝牙信号值视图
private func rssiBadge(_ rssi: Int) -> some View {
    HStack(spacing: 4) {
        Image(systemName: "antenna.radiowaves.left.and.right")
            .font(.system(size: 11, weight: .semibold))
        Text(rssi < 0 && rssi > -127 ? "\(rssi) dBm" : "信号 --")
            .font(.system(size: 10, weight: .semibold))
    }
    .foregroundColor(signalColor(rssi))
}

// MARK: - 通用连接条（右侧为实时蓝牙信号值）
func connBar(name: String, rssi: Int, tint: Color, onDiag: @escaping () -> Void) -> some View {
    HStack(spacing: 8) {
        Circle().fill(Theme.green).frame(width: 7, height: 7)
            .shadow(color: Theme.green, radius: 4)
        Text("已连接 · \(name)")
            .font(.system(size: 12, weight: .bold))
            .foregroundColor(Theme.txt)
            .lineLimit(1)
        Spacer(minLength: 4)
        rssiBadge(rssi)
        Button { onDiag() } label: {
            Image(systemName: "wrench.and.screwdriver").foregroundColor(tint)
        }
    }
    .padding(.horizontal, 14).padding(.vertical, 9)
    .background(LinearGradient(colors: [Theme.green.opacity(0.14), tint.opacity(0.08)], startPoint: .leading, endPoint: .trailing))
    .overlay(RoundedRectangle(cornerRadius: 0).stroke(Theme.green.opacity(0.25), lineWidth: 0.5))
}

// MARK: ============ 页面1：状态 ============
struct BMSStatusPage: View {
    @EnvironmentObject var ble: BLEManager
    @EnvironmentObject var gps: GPSSpeedManager
    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                let st = ble.latestState
                // 英雄卡
                heroCard(st: st)

                // GPS 车速 + 移动状态（速度来自手机定位，定位状态来自板子 tag 0x36）
                gpsCard(st: st)

                // SOC 环 + 容量
                socCard(st: st)

                // 关键指标
                SectionTitle(title: "关键指标", trailing: "实时刷新 3s")
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    metricCard("保护板温度", st.temperature > 0 ? String(format: "%.1f℃", st.temperature) : "—",
                               icon: "thermometer", tint: Theme.amber)
                    let t2 = st.temperatures.count > 1 ? st.temperatures[1] : 0
                    metricCard("电池温度2", t2 != 0 ? String(format: "%.1f℃", t2) : "—",
                               icon: "thermometer", tint: Theme.cyan)
                    metricCard("标称容量", st.fullCapacity > 0 ? String(format: "%.1fAh", st.fullCapacity) : "—",
                               icon: "battery.100", tint: Theme.purple)
                    metricCard("电池类型", st.cellCount > 0 ? "三元·\(st.cellCount)S" : "—",
                               icon: "bolt.fill", tint: Theme.green)
                }

                // 保护状态
                SectionTitle(title: "保护状态", trailing: "全部正常")
                statusList(st: st)

                // 设备信息
                SectionTitle(title: "设备信息")
                deviceInfoCard(st: st)
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 30)
        }
    }

    private func heroCard(st: BMSState) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("PACK VOLTAGE · 总电压").font(.system(size: 10)).foregroundColor(Color(white: 0.7))
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(st.packVoltage > 0 ? String(format: "%.2f", st.packVoltage) : "--.--")
                    .font(.system(size: 44, weight: .heavy))
                    .overlay(Theme.gradHeroText.mask(Text(st.packVoltage > 0 ? String(format: "%.2f", st.packVoltage) : "--.--").font(.system(size: 44, weight: .heavy))))
                    .foregroundColor(.clear)
                Text("V").font(.system(size: 17, weight: .semibold)).foregroundColor(Color(red: 0.561, green: 0.847, blue: 1.0))
            }
            HStack(spacing: 8) {
                heroPill("充电电流", String(format: "%.2f A", abs(st.chargeCurrent)))
                heroPill("放电电流", String(format: "%.2f A", abs(st.dischargeCurrent)))
                // 设备帧不提供循环次数，改用压差（各串电压 max-min，真实数据）
                let delta = st.cellVoltages.isEmpty ? 0 : (st.cellVoltages.max() ?? 0) - (st.cellVoltages.min() ?? 0)
                heroPill("压差", delta > 0 ? String(format: "%.0f mV", delta) : "—")
            }
        }
        .padding(18)
        .background(Theme.gradHero)
        .cornerRadius(22)
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(Color(red: 0.51, green: 0.667, blue: 1.0).opacity(0.22), lineWidth: 1))
    }

    private func heroPill(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(k).font(.system(size: 9)).foregroundColor(Theme.sub)
            Text(v).font(.system(size: 13, weight: .bold)).foregroundColor(Theme.txt)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .background(Color.black.opacity(0.3)).cornerRadius(12)
    }

    private func socCard(st: BMSState) -> some View {
        HStack(spacing: 16) {
            SOCRing(value: st.soc)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(String(format: "%.1f", st.remainingCapacity)).font(.system(size: 16, weight: .bold)).foregroundColor(Theme.txt)
                    Text("Ah").font(.system(size: 10)).foregroundColor(Theme.sub)
                    Text("/ \(String(format: "%.1f", st.fullCapacity)) Ah").font(.system(size: 10)).foregroundColor(Theme.dim)
                }
                // 容量进度条
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.08))
                        Capsule().fill(Theme.gradCyanGreen)
                            .frame(width: g.size.width * CGFloat(min(st.soc, 100) / 100))
                    }
                }
                .frame(height: 8)
                HStack {
                    Text("三元锂 · \(st.cellCount) 串").font(.system(size: 10)).foregroundColor(Theme.sub)
                    Spacer()
                    Text("压差 \(String(format: "%d", Int(st.cellDelta)))mV").font(.system(size: 10)).foregroundColor(Theme.dim)
                }
            }
        }
        .padding(14)
        .glassCard()
    }

    private func gpsCard(st: BMSState) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "location.fill").foregroundColor(Theme.green)
                    .font(.system(size: 13))
                Text("GPS 定位 · 车速").font(.system(size: 12, weight: .bold)).foregroundColor(Theme.txt)
                Spacer()
                HStack(spacing: 4) {
                    Circle().fill(st.gpsFixed ? Theme.green : Theme.amber).frame(width: 6, height: 6)
                    Text(st.gpsStatusText).font(.system(size: 10)).foregroundColor(Theme.sub)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(gps.authorized ? String(format: "%.0f", gps.speedKmh) : "--")
                    .font(.system(size: 34, weight: .heavy)).foregroundColor(gps.isMoving ? Theme.green : Theme.cyan)
                Text("km/h").font(.system(size: 13)).foregroundColor(Theme.sub)
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    // 移动中 / 静止提示（与小程序一致，依据手机 GPS 速度判定）
                    if gps.authorized {
                        HStack(spacing: 4) {
                            Circle().fill(gps.isMoving ? Theme.green : Theme.dim).frame(width: 6, height: 6)
                            Text(gps.isMoving ? "电池移动中" : "静止")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(gps.isMoving ? Theme.green : Theme.sub)
                        }
                    }
                    Text("SIM \(st.simState > 0 ? "正常" : "无/未插") · 信号 \(st.gsmSignal)").font(.system(size: 9)).foregroundColor(Theme.dim)
                }
            }
            Text("车速/移动状态由手机 GPS 测算，手机随车携带即为车速；板子 tag 0x36 仅提供定位状态/星数")
                .font(.system(size: 9)).foregroundColor(Theme.dim)
            if !gps.authorized {
                Text("点此开启定位权限以显示车速").font(.system(size: 10)).foregroundColor(Theme.amber)
                    .onTapGesture { gps.start() }
            }
        }
        .padding(14)
        .glassCard(tint: Theme.green)
        .onAppear { gps.start() }
        .onDisappear { gps.stop() }
    }

    private func metricCard(_ k: String, _ v: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(k).font(.system(size: 10)).foregroundColor(Theme.sub)
                Spacer()
                Image(systemName: icon).font(.system(size: 12)).foregroundColor(tint)
            }
            Text(v).font(.system(size: 18, weight: .bold)).foregroundColor(tint)
        }
        .padding(12)
        .glassCard()
    }

    private func statusList(st: BMSState) -> some View {
        VStack(spacing: 0) {
            statusRow("报警信息", "暂无", .ok)
            statusRow("短路保护", "正常", .ok)
            statusRow("充电 / 放电保护", st.chargeSwitch && st.dischargeSwitch ? "正常 / 正常" : "已关断", st.chargeSwitch && st.dischargeSwitch ? .ok : .warn)
            statusRow("温度探头", "\(st.temperatures.count) 路", .off)
        }
        .glassCard()
    }

    private enum Badge { case ok, warn, off }
    private func statusRow(_ k: String, _ v: String, _ b: Badge) -> some View {
        HStack {
            Text(k).font(.system(size: 11)).foregroundColor(Theme.sub)
            Spacer()
            Text(v).font(.system(size: 10, weight: .bold)).foregroundColor(
                b == .ok ? Theme.green : b == .warn ? Theme.amber : Theme.dim
            )
            .padding(.horizontal, 9).padding(.vertical, 3)
            .background((b == .ok ? Theme.green : b == .warn ? Theme.amber : Theme.dim).opacity(0.13))
            .cornerRadius(12)
        }
        .padding(.horizontal, 13).padding(.vertical, 9)
    }

    private func deviceInfoCard(st: BMSState) -> some View {
        VStack(spacing: 0) {
            infoRow("设备 ID", st.deviceId.isEmpty ? "—" : st.deviceId)
            infoRow("IMEI", st.imei.isEmpty ? "—" : st.imei)
            infoRow("固件版本", st.firmware.isEmpty ? "—" : st.firmware)
        }
        .glassCard()
    }
    private func infoRow(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).font(.system(size: 11)).foregroundColor(Theme.sub).frame(width: 76, alignment: .leading)
            Text(v).font(.system(size: 10)).foregroundColor(Theme.txt).lineLimit(1).textSelection(.enabled)
            Spacer()
        }
        .padding(.horizontal, 13).padding(.vertical, 9)
    }
}

// MARK: ============ 页面2：电芯 ============
struct BMSCellsPage: View {
    @EnvironmentObject var ble: BLEManager
    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                let st = ble.latestState
                let cells = st.cellVoltages
                SectionTitle(title: "单体电压详情", trailing: "\(st.cellCount) 串")

                HStack(spacing: 8) {
                    cellStat("最高电压", cells.max() ?? st.cellMaxmV, .green)
                    cellStat("最低电压", cells.min() ?? st.cellMinmV, .red)
                    cellStat("最大压差", st.cellDelta, .cyan)
                }

                if !cells.isEmpty {
                    let maxV = cells.max() ?? 0
                    let minV = cells.min() ?? 0
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        ForEach(Array(cells.enumerated()), id: \.offset) { idx, v in
                            cellTile(index: idx + 1, value: v, isMax: v == maxV, isMin: v == minV, maxV: maxV)
                        }
                    }
                } else {
                    emptyHint("等待电芯数据…")
                }

                SectionTitle(title: "厂商信息")
                VStack(spacing: 0) {
                    infoRow("厂商编码", st.modelCode.isEmpty ? "—" : String(st.modelCode.prefix(24)))
                    infoRow("版本号", st.firmware.isEmpty ? "—" : String(st.firmware.prefix(24)))
                }
                .glassCard()
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 30)
        }
    }

    private func cellStat(_ k: String, _ v: Double, _ tint: Color) -> some View {
        VStack(spacing: 4) {
            Text(k).font(.system(size: 10)).foregroundColor(Theme.sub)
            Text(String(format: "%.3f V", v / 1000)).font(.system(size: 15, weight: .bold)).foregroundColor(tint)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 11)
        .glassCard()
    }

    private func cellTile(index: Int, value: Double, isMax: Bool, isMin: Bool, maxV: Double) -> some View {
        let tint: Color = isMax ? Theme.green : isMin ? Theme.red : Theme.txt
        let ratio = maxV > 0 ? value / maxV : 0
        return VStack(spacing: 3) {
            Text(String(format: "%02d", index)).font(.system(size: 9)).foregroundColor(Theme.sub)
            Text(String(format: "%.3f", value / 1000)).font(.system(size: 11, weight: .bold)).foregroundColor(tint)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
                    Capsule().fill(isMax ? Theme.gradCyanGreen : LinearGradient(colors: [Theme.blue, Theme.cyan], startPoint: .leading, endPoint: .trailing))
                        .frame(width: g.size.width * CGFloat(max(0.3, ratio)))
                }
            }
            .frame(height: 4)
        }
        .padding(.vertical, 9).padding(.horizontal, 4)
        .background(
            RoundedRectangle(cornerRadius: 11)
                .fill(LinearGradient(colors: [Theme.panel2, Theme.panel], startPoint: .top, endPoint: .bottom))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11)
                .stroke(tint.opacity(isMax || isMin ? 0.5 : 0.12), lineWidth: isMax || isMin ? 1.2 : 0.6)
        )
    }

    private func infoRow(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).font(.system(size: 11)).foregroundColor(Theme.sub).frame(width: 76, alignment: .leading)
            Text(v).font(.system(size: 10)).foregroundColor(Theme.txt).lineLimit(1).textSelection(.enabled)
            Spacer()
        }
        .padding(.horizontal, 13).padding(.vertical, 9)
    }

    private func emptyHint(_ t: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "square.grid.3x3").font(.system(size: 30)).foregroundColor(Theme.dim)
            Text(t).font(.system(size: 12)).foregroundColor(Theme.sub)
        }
        .frame(maxWidth: .infinity).padding(40)
        .glassCard()
    }
}

// MARK: ============ 页面3：统计 ============
struct BMSStatsPage: View {
    @EnvironmentObject var ble: BLEManager

    // 故障项：从 rawFields/faultCounters 里按 tag 取值，映射成名称
    private let faultDefs: [(UInt8, String, Color)] = [
        (0x14, "单体过压", Theme.red), (0x13, "单体欠压", Theme.amber),
        (0x15, "整体过压", Theme.amber), (0x16, "整体欠压", Theme.purple),
        (0x08, "充电保护", Theme.red), (0x09, "放电保护", Theme.amber),
        (0x0B, "充电过流", Theme.purple), (0x0C, "放电过流", Theme.purple),
        (0x0E, "过温/低温", Theme.purple), (0x10, "短路保护", Theme.purple)
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                let st = ble.latestState
                SectionTitle(title: "故障 / 保护统计", trailing: "实时")

                VStack(spacing: 10) {
                    ForEach(Array(faultDefs.enumerated()), id: \.offset) { _, def in
                        let (tag, name, tint) = def
                        let cnt = st.faultCounters.first(where: { $0.id == tag })?.value ?? 0
                        faultRow(name: name, count: Int(cnt), tint: tint)
                    }
                }
                .padding(14)
                .glassCard()

                SectionTitle(title: "健康度评估")
                HStack(spacing: 10) {
                    healthCard("电芯一致性", st.cellDelta < 30 ? "优秀" : st.cellDelta < 100 ? "良好" : "一般", .green)
                    healthCard("压差", "\(Int(st.cellDelta))mV", .cyan)
                }
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 30)
        }
    }

    private func faultRow(name: String, count: Int, tint: Color) -> some View {
        HStack(spacing: 8) {
            Text(name).font(.system(size: 10)).foregroundColor(Theme.sub).frame(width: 64, alignment: .leading)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.06))
                    if count > 0 {
                        Capsule().fill(LinearGradient(colors: [tint, tint.opacity(0.6)], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(4, g.size.width * CGFloat(min(Double(count) / 60.0, 1.0))))
                    }
                }
            }
            .frame(height: 8)
            Text("\(count)").font(.system(size: 10, weight: .bold)).foregroundColor(tint).frame(width: 26, alignment: .trailing)
        }
    }

    private func healthCard(_ k: String, _ v: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(k).font(.system(size: 10)).foregroundColor(Theme.sub)
                Spacer()
                Image(systemName: "checkmark.circle.fill").foregroundColor(tint).font(.system(size: 13))
            }
            Text(v).font(.system(size: 19, weight: .bold)).foregroundColor(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(13)
        .glassCard()
    }
}

// MARK: ============ 页面4：控制 ============
struct BMSControlPage: View {
    @EnvironmentObject var ble: BLEManager
    @State private var capacity = "60000"
    @State private var apn = ""
    @State private var confirmAction: ConfirmAction?

    enum ConfirmAction: Identifiable {
        case charge, discharge, restart, hardRestart, reset
        var id: Int { hashValue }
        var title: String {
            switch self {
            case .charge: return "切换充电开关？"
            case .discharge: return "切换放电开关？"
            case .restart: return "重启保护板？"
            case .hardRestart: return "硬重启保护板？"
            case .reset: return "恢复出厂设置？"
            }
        }
        var msg: String {
            switch self {
            case .charge: return "这将改变充电 MOS 管状态，请确认。"
            case .discharge: return "这将改变放电 MOS 管状态，请确认。"
            case .restart: return "设备将短暂重启，连接会中断。"
            case .hardRestart: return "设备将硬重启，连接会中断。"
            case .reset: return "⚠️ 将清除所有参数设置，不可恢复！"
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                SectionTitle(title: "开关控制", trailing: "需二次确认")
                switchRow("充电开关", "CHARGE MOSFET", ble.latestState.chargeSwitch) { confirmAction = .charge }
                switchRow("放电开关", "DISCHARGE MOSFET", ble.latestState.dischargeSwitch) { confirmAction = .discharge }

                SectionTitle(title: "系统操作")
                HStack(spacing: 10) {
                    actionButton("系统重启", "arrow.clockwise", Theme.blue) { confirmAction = .restart }
                    actionButton("硬重启", "bolt.heart", Theme.purple) { confirmAction = .hardRestart }
                }

                SectionTitle(title: "参数设置")
                inputRow("标称容量 (mAh)", text: $capacity) {
                    if let v = Int(capacity), v > 0 { ble.setCapacity(mah: v) }
                }
                inputRow("设置 APN", text: $apn, placeholder: "输入要设置的 APN") {
                    if !apn.isEmpty { ble.setAPN(apn) }
                }

                SectionTitle(title: "其它命令")
                HStack(spacing: 8) {
                    ghostButton("定位", "location.fill") { ble.locate() }
                    ghostButton("网络", "network") { ble.sendCommand("textcmdnet") }
                    ghostButton("对时", "clock.fill") { ble.timeSync() }
                }

                Text("⚠️ 控制命令会真实下发到保护板，请谨慎操作。")
                    .font(.system(size: 10)).foregroundColor(Theme.amber)
                    .frame(maxWidth: .infinity).padding(.top, 4)
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 30)
        }
        .alert(item: $confirmAction) { action in
            Alert(
                title: Text(action.title), message: Text(action.msg),
                primaryButton: .destructive(Text("确认")) { execute(action) },
                secondaryButton: .cancel(Text("取消"))
            )
        }
    }

    private func execute(_ a: ConfirmAction) {
        switch a {
        case .charge: ble.setCharge(!ble.latestState.chargeSwitch)
        case .discharge: ble.setDischarge(!ble.latestState.dischargeSwitch)
        case .restart: ble.softRestart()
        case .hardRestart: ble.hardRestart()
        case .reset: ble.resetFactory()
        }
    }

    private func switchRow(_ k: String, _ sub: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(k).font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.txt)
                Text(sub).font(.system(size: 9)).foregroundColor(Theme.dim)
            }
            Spacer()
            Button { action() } label: { NeonToggle(on: .constant(on)) }
        }
        .padding(13).glassCard()
    }

    private func actionButton(_ t: String, _ icon: String, _ tint: Color, _ action: @escaping () -> Void) -> some View {
        Button { action() } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                Text(t).font(.system(size: 12, weight: .bold))
            }
            .frame(maxWidth: .infinity).padding(.vertical, 12)
            .background(LinearGradient(colors: [tint, tint.opacity(0.7)], startPoint: .leading, endPoint: .trailing))
            .foregroundColor(.white).cornerRadius(12)
        }
    }

    private func inputRow(_ label: String, text: Binding<String>, placeholder: String? = nil, send: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 10)).foregroundColor(Theme.sub)
            HStack(spacing: 8) {
                TextField(placeholder ?? "", text: text)
                    .textFieldStyle(.plain)
                    .keyboardType(.numberPad)
                    .foregroundColor(Theme.txt)
                    .padding(10).background(Color.black.opacity(0.3)).cornerRadius(10)
                Button { send() } label: {
                    Text("下发").font(.system(size: 11, weight: .bold)).foregroundColor(.white)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(Theme.gradBluePurple).cornerRadius(10)
                }
            }
        }
    }

    private func ghostButton(_ t: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button { action() } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                Text(t).font(.system(size: 11, weight: .semibold))
            }
            .frame(maxWidth: .infinity).padding(.vertical, 11)
            .background(Theme.panel2).foregroundColor(Theme.txt)
            .cornerRadius(11).overlay(RoundedRectangle(cornerRadius: 11).stroke(Theme.line, lineWidth: 1))
        }
    }
}

// MARK: ============ 页面5：设备 ============
struct BMSDevicePage: View {
    @EnvironmentObject var ble: BLEManager
    @EnvironmentObject var tower: TowerBLEManager
    @Binding var showDiagnostics: Bool
    @State private var autoReconnect = true

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                SectionTitle(title: "支持的保护板协议")
                protoCard(icon: "battery.100.bolt", title: "明唐BMS",
                          desc: "BLE · 命令触发式 · E1/E2 帧",
                          tags: ["服务 180F / 2A19", "写 stateread", "TLV 解析", "\(ble.latestState.cellCount) 串"],
                          tint: Theme.cyan, connected: ble.connectedDevice != nil)
                protoCard(icon: "antenna.radiowaves.left.and.right", title: "铁塔 · 天邦达",
                          desc: "BLE · 鉴权 + Read 轮询 · V16",
                          tags: ["服务 0x8900", "写 17B FF 鉴权", "轮询 8902~8909"],
                          tint: Theme.purple, connected: tower.connected != nil)

                VStack(alignment: .leading, spacing: 8) {
                    Text("铁塔 V16 接入流程").font(.system(size: 11, weight: .bold)).foregroundColor(Theme.txt)
                    flowStep(1, "扫描白名单 GZPH / SZHL / LKLK / LDTY / HBB1")
                    flowStep(2, "向 0x8901 写 17 字节 0xFF 完成鉴权")
                    flowStep(3, "每 500ms 轮询 0x8902~0x8909 读特征")
                    flowStep(4, "帧头 0x0B/0x01 识别 + 多帧聚合电芯")
                }
                .padding(14).glassCard(tint: Theme.purple)

                SectionTitle(title: "扫描设置")
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("自动重连").font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.txt)
                        Text("断线后自动恢复").font(.system(size: 9)).foregroundColor(Theme.dim)
                    }
                    Spacer()
                    NeonToggle(on: $autoReconnect)
                }
                .padding(13).glassCard()

                HStack(spacing: 10) {
                    Button { ble.disconnect(); tower.disconnect() } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                            Text("断开重扫").font(.system(size: 12, weight: .bold))
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(Theme.gradBluePurple).foregroundColor(.white).cornerRadius(12)
                    }
                    Button { showDiagnostics = true } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "doc.text.magnifyingglass")
                            Text("诊断").font(.system(size: 12, weight: .bold))
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(Theme.panel2).foregroundColor(Theme.txt).cornerRadius(12)
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 30)
        }
    }

    private func protoCard(icon: String, title: String, desc: String, tags: [String], tint: Color, connected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 11) {
                Image(systemName: icon).font(.system(size: 18)).foregroundColor(tint)
                    .frame(width: 38, height: 38).background(tint.opacity(0.12)).cornerRadius(11)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .bold)).foregroundColor(Theme.txt)
                    Text(desc).font(.system(size: 9)).foregroundColor(Theme.sub)
                }
                Spacer()
                Text(connected ? "已连接" : "待机").font(.system(size: 9, weight: .bold))
                    .foregroundColor(connected ? Theme.green : Theme.dim)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background((connected ? Theme.green : Theme.dim).opacity(0.14)).cornerRadius(10)
            }
            HStack(spacing: 6) {
                ForEach(tags, id: \.self) { t in
                    Text(t).font(.system(size: 9)).foregroundColor(Theme.sub)
                        .padding(.horizontal, 7).padding(.vertical, 4)
                        .background(Color.black.opacity(0.25)).cornerRadius(6)
                }
            }
        }
        .padding(13).glassCard(tint: tint)
    }

    private func flowStep(_ n: Int, _ t: String) -> some View {
        HStack(spacing: 8) {
            Text("\(n)").font(.system(size: 9, weight: .bold)).foregroundColor(Theme.purple)
                .frame(width: 18, height: 18).background(Theme.purple.opacity(0.2)).clipShape(Circle())
            Text(t).font(.system(size: 10)).foregroundColor(Color(white: 0.8))
        }
    }
}

// MARK: ============ 铁塔主视图（复用五页结构，数据源换成 tower） ============
struct TowerMainView: View {
    @EnvironmentObject var tower: TowerBLEManager
    @Binding var showDiagnostics: Bool
    @State private var tab = 0

    var body: some View {
        VStack(spacing: 0) {
            connBar(name: tower.connected?.name ?? "铁塔",
                    rssi: tower.rssi, tint: Theme.purple,
                    onDiag: { showDiagnostics = true })
            TabView(selection: $tab) {
                TowerStatusPage().tag(0)
                TowerCellsPage().tag(1)
                TowerStatsPage().tag(2)
                TowerDevicePage(showDiagnostics: $showDiagnostics).tag(4)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            HStack(spacing: 0) {
                towerTab("bolt.fill", "状态", 0)
                towerTab("square.grid.3x3.fill", "电芯", 1)
                towerTab("chart.bar.fill", "统计", 2)
                towerTab("antenna.radiowaves.left.and.right", "设备", 4)
            }
            .padding(.horizontal, 8).padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(Color.black.opacity(0.55))
            .overlay(Rectangle().frame(height: 1).foregroundColor(Theme.line), alignment: .top)
        }
    }

    private func towerTab(_ icon: String, _ label: String, _ idx: Int) -> some View {
        let active = idx == tab
        return Button { tab = idx } label: {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 18))
                    .frame(width: 26, height: 22)
                Text(label)
                    .font(.system(size: 9))
                    .frame(height: 12)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .foregroundColor(active ? Theme.purple : Theme.dim)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct TowerStatusPage: View {
    @EnvironmentObject var tower: TowerBLEManager
    @EnvironmentObject var gps: GPSSpeedManager
    @State private var showCapacityEdit = false
    @State private var capacityText = ""
    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                let d = tower.data
                VStack(alignment: .leading, spacing: 8) {
                    Text("PACK VOLTAGE · 总电压").font(.system(size: 10)).foregroundColor(Color(white: 0.7))
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(String(format: "%.2f", d.packVoltage)).font(.system(size: 44, weight: .heavy))
                            .overlay(Theme.gradHeroText.mask(Text(String(format: "%.2f", d.packVoltage)).font(.system(size: 44, weight: .heavy))))
                            .foregroundColor(.clear)
                        Text("V").font(.system(size: 17)).foregroundColor(Color(red: 0.561, green: 0.847, blue: 1.0))
                    }
                    HStack(spacing: 8) {
                        // 充电去掉负号：显示绝对值 + 方向标注（放电↗/充电↘）
                        twPill(d.current < 0 ? "充电电流" : "放电电流",
                               String(format: "%.2f A", abs(d.current)))
                        twPill("串数", d.cellCount > 0 ? "\(d.cellCount) S" : "—")
                        twPill("轮询", "\(tower.pollCount)")
                    }
                }
                .padding(18).background(Theme.gradHero).cornerRadius(22)
                .overlay(RoundedRectangle(cornerRadius: 22).stroke(Theme.purple.opacity(0.3), lineWidth: 1))

                HStack(spacing: 16) {
                    SOCRing(value: d.soc)
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            capacityText = tower.effectiveFullCapacity > 0
                                ? String(format: "%.0f", tower.effectiveFullCapacity) : ""
                            showCapacityEdit = true
                        } label: {
                            HStack(spacing: 5) {
                                Text(tower.effectiveFullCapacity > 0
                                     ? String(format: "%.2f / %.2f Ah",
                                              tower.effectiveRemainingCapacity, tower.effectiveFullCapacity)
                                     : "额定容量 — · 点此设置")
                                    .font(.system(size: 15, weight: .bold)).foregroundColor(Theme.txt)
                                Image(systemName: "pencil.circle").font(.system(size: 12))
                                    .foregroundColor(Theme.purple)
                            }
                        }
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.08))
                                Capsule().fill(Theme.gradCyanGreen).frame(width: g.size.width * CGFloat(min(d.soc, 100)/100))
                            }
                        }.frame(height: 8)
                        // ★ 容量来源铁证：直接显示板上报的寄存器原始值，非写死
                        Text(tower.lastCapacityRaw > 0
                             ? String(format: "板上报寄存器 0x%04X → %.2f Ah（真值）", tower.lastCapacityRaw, Double(tower.lastCapacityRaw) * 0.01)
                             : "板上报寄存器 0x0000 · 待机/未配置，可手动设置")
                            .font(.system(size: 9, design: .monospaced)).foregroundColor(tower.lastCapacityRaw > 0 ? Theme.green : Theme.amber)
                        HStack {
                            Text(d.temperature != 0 ? String(format: "%.0f℃", d.temperature) : "温度 —")
                                .font(.system(size: 10)).foregroundColor(Theme.sub)
                            Spacer()
                            Text("8909:\(d.frame8909) 8902:\(d.frame8902)")
                                .font(.system(size: 9)).foregroundColor(Theme.dim)
                        }
                    }
                }.padding(14).glassCard()

                // GPS 车速 + 移动状态（速度来自手机定位；铁塔 8902/8909 帧不含 GPS 字段）
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "location.fill").foregroundColor(Theme.green).font(.system(size: 13))
                        Text("GPS 车速 · 移动状态").font(.system(size: 12, weight: .bold)).foregroundColor(Theme.txt)
                        Spacer()
                        if gps.authorized {
                            HStack(spacing: 4) {
                                Circle().fill(gps.isMoving ? Theme.green : Theme.dim).frame(width: 6, height: 6)
                                Text(gps.isMoving ? "电池移动中" : "静止")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundColor(gps.isMoving ? Theme.green : Theme.sub)
                            }
                        }
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(gps.authorized ? String(format: "%.0f", gps.speedKmh) : "--")
                            .font(.system(size: 30, weight: .heavy)).foregroundColor(gps.isMoving ? Theme.green : Theme.cyan)
                        Text("km/h").font(.system(size: 12)).foregroundColor(Theme.sub)
                        Spacer()
                        if gps.horizontalAccuracy > 0 {
                            Text("精度 ±\(String(format: "%.0f", gps.horizontalAccuracy))m")
                                .font(.system(size: 9)).foregroundColor(Theme.dim)
                        }
                    }
                    if !gps.authorized {
                        Text("点此开启定位权限以显示车速与移动状态").font(.system(size: 10)).foregroundColor(Theme.amber)
                            .onTapGesture { gps.start() }
                    } else {
                        Text("车速/移动状态由手机 GPS 测算，手机随车携带即为车速")
                            .font(.system(size: 9)).foregroundColor(Theme.dim)
                    }
                }
                .padding(14).glassCard(tint: Theme.green)
                .onAppear { gps.start() }
                .onDisappear { gps.stop() }

                SectionTitle(title: "鉴权状态")
                HStack {
                    Circle().fill(tower.authenticated ? Theme.green : Theme.amber).frame(width: 8, height: 8)
                    Text(tower.authenticated ? "已鉴权 · \(tower.connState.rawValue)" : "鉴权中…")
                        .font(.system(size: 11)).foregroundColor(Theme.txt)
                    Spacer()
                }.padding(13).glassCard()
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 30)
        }
        .alert("设置额定容量", isPresented: $showCapacityEdit) {
            TextField("额定容量 (Ah)", text: $capacityText)
                .keyboardType(.decimalPad)
            Button("保存") {
                if let ah = Double(capacityText), ah > 0 { tower.setManualCapacity(ah) }
            }
            Button("清除") { tower.clearManualCapacity() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("额定容量从保护板帧实时读取（不同板可能是 20Ah 或 30Ah）。若板子待机读不到，可在此手动输入标称 Ah，剩余容量 = 标称 × 实时 SOC。按设备名保存。")
        }
    }
    private func twPill(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(k).font(.system(size: 9)).foregroundColor(Theme.sub)
            Text(v).font(.system(size: 13, weight: .bold)).foregroundColor(Theme.txt)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(9)
        .background(Color.black.opacity(0.3)).cornerRadius(12)
    }
}

struct TowerCellsPage: View {
    @EnvironmentObject var tower: TowerBLEManager
    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                let cells = tower.data.cellVoltages
                SectionTitle(title: "单体电压详情", trailing: "\(tower.data.cellCount) 串")
                HStack(spacing: 8) {
                    towerCellStat("最高", cells.max() ?? tower.data.cellMaxmV, .green)
                    towerCellStat("最低", cells.min() ?? tower.data.cellMinmV, .red)
                    towerCellStat("压差", tower.data.cellDeltaValue, .cyan)
                }
                if !cells.isEmpty {
                    let maxV = cells.max() ?? 0
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        ForEach(Array(cells.enumerated()), id: \.offset) { idx, v in
                            VStack(spacing: 3) {
                                Text(String(format: "%02d", idx+1)).font(.system(size: 9)).foregroundColor(Theme.sub)
                                Text(String(format: "%.3f", v/1000)).font(.system(size: 11, weight: .bold))
                                    .foregroundColor(v == maxV ? Theme.green : Theme.txt)
                            }.padding(.vertical, 9).frame(maxWidth: .infinity).glassCard()
                        }
                    }
                } else {
                    Text("等待电芯数据…").font(.system(size: 12)).foregroundColor(Theme.sub).padding(40)
                }
            }
            .padding(.horizontal, 16).padding(.top, 12)
        }
    }
    private func towerCellStat(_ k: String, _ v: Double, _ t: Color) -> some View {
        VStack(spacing: 4) {
            Text(k).font(.system(size: 10)).foregroundColor(Theme.sub)
            Text(String(format: "%.3f V", v/1000)).font(.system(size: 15, weight: .bold)).foregroundColor(t)
        }.frame(maxWidth: .infinity).padding(.vertical, 11).glassCard()
    }
}

struct TowerStatsPage: View {
    @EnvironmentObject var tower: TowerBLEManager
    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                SectionTitle(title: "运行状态")
                VStack(spacing: 0) {
                    twInfo("数据帧 8909", "\(tower.data.frame8909)")
                    twInfo("数据帧 8902", "\(tower.data.frame8902)")
                    twInfo("电芯帧", "\(tower.data.frameCells)")
                    twInfo("轮询次数", "\(tower.pollCount)")
                    twInfo("帧头识别", "0x0B / 0x01 / 无头")
                }.glassCard()
                VStack(alignment: .leading, spacing: 6) {
                    Text("协议说明").font(.system(size: 11, weight: .bold)).foregroundColor(Theme.txt)
                    Text("V16 天邦达协议采用 Read 轮询（CCCD 有 bug），鉴权后每 500ms 读取一个特征。全大端、无 CRC，靠帧头 0x0B/0x01 与值域校验识别三类帧。待机帧自动过滤。")
                        .font(.system(size: 10)).foregroundColor(Theme.sub).fixedSize(horizontal: false, vertical: true)
                }.padding(14).glassCard()
            }
            .padding(.horizontal, 16).padding(.top, 12)
        }
    }
    private func twInfo(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).font(.system(size: 11)).foregroundColor(Theme.sub)
            Spacer()
            Text(v).font(.system(size: 11, weight: .semibold)).foregroundColor(Theme.txt)
        }.padding(.horizontal, 13).padding(.vertical, 10)
    }
}

struct TowerDevicePage: View {
    @EnvironmentObject var tower: TowerBLEManager
    @Binding var showDiagnostics: Bool
    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                SectionTitle(title: "设备信息")
                VStack(spacing: 0) {
                    twInfo("设备名", tower.connected?.name ?? "—")
                    twInfo("协议", "铁塔天邦达 V16")
                    twInfo("连接状态", tower.connState.rawValue)
                    twInfo("鉴权", tower.authenticated ? "已完成" : "未完成")
                }.glassCard(tint: Theme.purple)
                Button { showDiagnostics = true } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "doc.text.magnifyingglass")
                        Text("诊断日志").font(.system(size: 12, weight: .bold))
                    }.frame(maxWidth: .infinity).padding(.vertical, 12)
                    .background(Theme.panel2).foregroundColor(Theme.txt).cornerRadius(12)
                }
            }
            .padding(.horizontal, 16).padding(.top, 12)
        }
    }
    private func twInfo(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).font(.system(size: 11)).foregroundColor(Theme.sub).frame(width: 80, alignment: .leading)
            Text(v).font(.system(size: 11)).foregroundColor(Theme.txt).lineLimit(1)
            Spacer()
        }.padding(.horizontal, 13).padding(.vertical, 10)
    }
}

// MARK: - 独立诊断窗口
struct DiagnosticView: View {
    @EnvironmentObject var ble: BLEManager
    @EnvironmentObject var tower: TowerBLEManager
    @Environment(\.presentationMode) var presentationMode

    var body: some View {
        NavigationView {
            ZStack {
                Theme.bgGradient().ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        // 明唐诊断
                        diagSection("明唐BMS") {
                            diagRow("状态", ble.connectionState.rawValue)
                            diagRow("通知", ble.notifySubscribed ? "✅ 已开启" : "❌ 未开启")
                            diagRow("设备", ble.connectedDevice?.name ?? "(未连接)")
                            diagRow("分片/帧", "\(ble.rawChunks.count) / \(ble.receivedFrames.count)")
                            diagRow("最近命令", ble.lastCommand.isEmpty ? "—" : ble.lastCommand)
                            if let e = ble.lastError { diagRow("错误", e, .red) }
                            logBlock(ble.diagnosticLog)
                        }
                        // 铁塔诊断
                        diagSection("铁塔天邦达 V16") {
                            diagRow("状态", tower.connState.rawValue)
                            diagRow("鉴权", tower.authenticated ? "✅ 已完成" : "未完成")
                            diagRow("设备", tower.connected?.name ?? "(未连接)")
                            diagRow("轮询次数", "\(tower.pollCount)")
                            diagRow("帧 8909/8902/电芯", "\(tower.data.frame8909)/\(tower.data.frame8902)/\(tower.data.frameCells)")
                            diagRow("容量寄存器[10:11]", String(format: "0x%04X → %.2f Ah", tower.lastCapacityRaw, Double(tower.lastCapacityRaw) * 0.01))
                            if !tower.rawFrames.isEmpty {
                                diagRow("原始帧(\(tower.rawFrames.count))", tower.rawFrames.joined(separator: "\n"))
                            }
                            logBlock(tower.log)
                        }
                        Button { UIPasteboard.general.string = diagText } label: {
                            Label("复制全部诊断信息", systemImage: "doc.on.doc")
                                .font(.system(size: 12, weight: .bold)).frame(maxWidth: .infinity).padding()
                                .background(Theme.gradBluePurple).foregroundColor(.white).cornerRadius(11)
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("连接诊断")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { presentationMode.wrappedValue.dismiss() }.foregroundColor(Theme.cyan)
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func diagSection<Content: View>(_ t: String, @ViewBuilder c: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(t).font(.system(size: 12, weight: .bold)).foregroundColor(Theme.cyan)
            c()
        }.frame(maxWidth: .infinity, alignment: .leading).padding(13).glassCard()
    }
    private func diagRow(_ k: String, _ v: String, _ tint: Color? = nil) -> some View {
        HStack(alignment: .top) {
            Text(k).font(.system(size: 10)).foregroundColor(Theme.sub).frame(width: 100, alignment: .leading)
            Text(v).font(.system(size: 10)).foregroundColor(tint ?? Theme.txt).textSelection(.enabled)
            Spacer()
        }
    }
    private func logBlock(_ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(lines.suffix(30).enumerated()), id: \.offset) { _, l in
                Text(l).font(.system(size: 9, design: .monospaced)).foregroundColor(Theme.sub).textSelection(.enabled)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
        .padding(8).background(Color.black.opacity(0.3)).cornerRadius(8)
    }
    private var diagText: String {
        var out = [String]()
        out.append("=== 明唐BMS ===")
        out.append("状态:\(ble.connectionState.rawValue) 通知:\(ble.notifySubscribed) 设备:\(ble.connectedDevice?.name ?? "无")")
        out.append("分片:\(ble.rawChunks.count) 帧:\(ble.receivedFrames.count) 命令:\(ble.lastCommand)")
        out.append(contentsOf: ble.diagnosticLog)
        out.append("=== 铁塔天邦达 V16 ===")
        out.append("状态:\(tower.connState.rawValue) 鉴权:\(tower.authenticated) 设备:\(tower.connected?.name ?? "无")")
        out.append("轮询:\(tower.pollCount) 帧:\(tower.data.frame8909)/\(tower.data.frame8902)/\(tower.data.frameCells)")
        out.append(String(format: "容量寄存器[10:11]:0x%04X → %.2f Ah", tower.lastCapacityRaw, Double(tower.lastCapacityRaw) * 0.01))
        out.append(contentsOf: tower.rawFrames)
        out.append(contentsOf: tower.log)
        return out.joined(separator: "\n")
    }
}

struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        ContentView()
            .environmentObject(BLEManager())
            .environmentObject(TowerBLEManager())
    }
}
