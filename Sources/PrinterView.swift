import SwiftUI

struct PrinterView: View {
    @EnvironmentObject var printer: NiimbotPrinter
    @AppStorage("labelSizeIdx") var labelSizeIdx = 0
    @AppStorage("printCopies") var printCopies = 1
    @State private var showLogs = false

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 14) {
                    // 连接状态
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Circle().fill(printer.state.contains("已连接") ? Theme.green : Theme.amber)
                                .frame(width: 10, height: 10)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(printer.connectedName.isEmpty ? "未连接打印机" : printer.connectedName)
                                    .font(.system(size: 14, weight: .bold)).foregroundColor(Theme.txt)
                                Text(printer.state).font(.system(size: 11)).foregroundColor(Theme.sub)
                            }
                            Spacer()
                            if printer.state.contains("已连接") {
                                Button("断开") { printer.disconnect() }
                                    .font(.system(size: 11, weight: .semibold)).foregroundColor(Theme.red)
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(Theme.red.opacity(0.12)).cornerRadius(8)
                            }
                        }
                        Text("支持精臣 B3S 及 B 系列蓝牙标签机；打开打印机电源并确保未被官方 App 占用。")
                            .font(.system(size: 10)).foregroundColor(Theme.dim)

                        HStack(spacing: 10) {
                            Button {
                                if printer.state == "扫描中…" { printer.stopScan() } else { printer.startScan() }
                            } label: {
                                HStack { Image(systemName: "radar"); Text(printer.state == "扫描中…" ? "停止扫描" : "扫描打印机") }
                                    .font(.system(size: 12, weight: .bold)).foregroundColor(.white)
                                    .frame(maxWidth: .infinity).padding(.vertical, 10)
                                    .background(Theme.grad).cornerRadius(10)
                            }
                        }
                    }
                    .padding(14).glassCard()

                    // 发现的设备
                    if !printer.discovered.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("附近蓝牙设备 (\(printer.discovered.count))").font(.system(size: 13, weight: .bold)).foregroundColor(Theme.txt)
                            ForEach(printer.discovered, id: \.identifier) { p in
                                Button {
                                    printer.connect(p)
                                } label: {
                                    HStack {
                                        Image(systemName: "printer").foregroundColor(Theme.cyan)
                                        Text(p.name ?? "未知设备").font(.system(size: 12)).foregroundColor(Theme.txt)
                                        Spacer()
                                        Text("连接").font(.system(size: 11)).foregroundColor(Theme.cyan)
                                    }
                                    .padding(11).glassCard()
                                }
                            }
                        }
                    }

                    // 打印参数
                    VStack(alignment: .leading, spacing: 12) {
                        Text("打印参数").font(.system(size: 14, weight: .bold)).foregroundColor(Theme.txt)
                        LabelPicker(idx: $labelSizeIdx)
                        HStack {
                            Text("打印份数").font(.system(size: 11)).foregroundColor(Theme.sub)
                            Spacer()
                            Stepper("\(printCopies)", value: $printCopies, in: 1...20)
                                .labelsHidden()
                            Text("\(printCopies) 份").font(.system(size: 12)).foregroundColor(Theme.cyan)
                        }
                        HStack {
                            Text("打印浓度").font(.system(size: 11)).foregroundColor(Theme.sub)
                            Spacer()
                            Stepper("\(Int(printer.density))", value: Binding(
                                get: { Int(printer.density) },
                                set: { printer.density = UInt8(min(max($0, 1), 5)) }
                            ), in: 1...5).labelsHidden()
                            Text("\(Int(printer.density)) / 5").font(.system(size: 12)).foregroundColor(Theme.cyan)
                        }
                        Toggle(isOn: $printer.useB1Task) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("兼容老款协议 (B1/B21/D11)").font(.system(size: 11)).foregroundColor(Theme.txt)
                                Text("B3S 请保持关闭；若打印老机型无响应可打开").font(.system(size: 9)).foregroundColor(Theme.dim)
                            }
                        }.toggleStyle(.switch).tint(Theme.cyan)
                    }
                    .padding(14).glassCard()

                    // 诊断
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("蓝牙协议诊断").font(.system(size: 13, weight: .bold)).foregroundColor(Theme.txt)
                            Spacer()
                            Button(showLogs ? "收起" : "展开") { showLogs.toggle() }
                                .font(.system(size: 11)).foregroundColor(Theme.cyan)
                            Button("清空") { printer.clearLogs() }
                                .font(.system(size: 11)).foregroundColor(Theme.dim)
                        }
                        if showLogs {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 3) {
                                    ForEach(Array(printer.logs.enumerated()), id: \.offset) { _, l in
                                        Text(l).font(.system(size: 9, design: .monospaced)).foregroundColor(Theme.sub)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                            }
                            .frame(height: 220)
                            .padding(10).background(Color.black.opacity(0.4)).cornerRadius(9)
                            Button("复制诊断日志") {
                                UIPasteboard.general.string = printer.logs.joined(separator: "\n")
                            }
                            .font(.system(size: 11)).foregroundColor(Theme.cyan)
                        }
                        if !printer.lastResult.isEmpty {
                            Text(printer.lastResult).font(.system(size: 11)).foregroundColor(Theme.green)
                        }
                    }
                    .padding(14).glassCard()
                }
                .padding(16)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("打印设置")
        }
    }
}
