import SwiftUI
import UIKit

struct PrinterView: View {
    @EnvironmentObject var printer: NiimbotPrinter
    @AppStorage("labelSizeIdx") var labelSizeIdx = 0
    @AppStorage("printCopies") var printCopies = 1
    @State private var showLogs = false
    @State private var cfg = TemplateConfig.load()
    @State private var showTemplateEdit = false
    @State private var copiedTip = ""
    @State private var shareDiag = false
    @AppStorage("printerOriginalSN") var originalSN = "B3S-B9100281"
    @State private var showFixGuide = false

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
                        Text("支持精臣 B3S 及 B 系列蓝牙标签机；仅收发打印数据，不读取或修改打印机序列号、硬件版本等出厂参数。请确保未被官方 App 占用。")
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
                            ForEach(printer.discovered) { d in
                                Button {
                                    printer.connect(d)
                                } label: {
                                    HStack {
                                        Image(systemName: d.isNiimbot ? "printer" : "bluetooth")
                                            .foregroundColor(d.isNiimbot ? Theme.cyan : Theme.dim)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(d.name).font(.system(size: 12)).foregroundColor(Theme.txt)
                                            HStack(spacing: 8) {
                                                Text("\(d.rssi) dBm").font(.system(size: 9)).foregroundColor(Theme.dim)
                                                if d.isNiimbot {
                                                    Text("精臣").font(.system(size: 9, weight: .semibold)).foregroundColor(Theme.green)
                                                }
                                            }
                                        }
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
                                Text("默认 v4；仅当新协议打不出时打开，可连续打印多张").font(.system(size: 9)).foregroundColor(Theme.dim)
                            }
                        }.toggleStyle(.switch).tint(Theme.cyan)
                    }
                    .padding(14).glassCard()

                    // 收货地址标签 + 模版设置
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("收货地址标签").font(.system(size: 14, weight: .bold)).foregroundColor(Theme.txt)
                            Spacer()
                            Button("编辑模版") { showTemplateEdit = true }
                                .font(.system(size: 11)).foregroundColor(Theme.cyan)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(cfg.recvName).font(.system(size: 13, weight: .bold)).foregroundColor(Theme.txt)
                            Text(cfg.recvAddress).font(.system(size: 10)).foregroundColor(Theme.sub)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Button {
                            printAddressLabel()
                        } label: {
                            HStack { Image(systemName: "printer"); Text("打印收货地址标签") }
                                .font(.system(size: 12, weight: .bold)).foregroundColor(.white)
                                .frame(maxWidth: .infinity).padding(.vertical, 10)
                                .background(Theme.grad).cornerRadius(10)
                        }
                        Text("模版一（保修标签）与模版二（收货地址）的店名、感谢语、地址均可点「编辑模版」修改并保存。")
                            .font(.system(size: 9)).foregroundColor(Theme.dim)
                    }
                    .padding(14).glassCard()

                    // 设备身份 / 序列号修复
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("设备身份 / 序列号修复").font(.system(size: 14, weight: .bold)).foregroundColor(Theme.txt)
                            Spacer()
                            Button("展开修复指引") { showFixGuide.toggle() }
                                .font(.system(size: 11)).foregroundColor(Theme.cyan)
                        }
                        HStack(spacing: 10) {
                            Button {
                                Task { await printer.readIdentity() }
                            } label: {
                                HStack { Image(systemName: "magnifyingglass"); Text(printer.identityReading ? "读取中…" : "读取当前身份") }
                                    .font(.system(size: 12, weight: .bold)).foregroundColor(.white)
                                    .frame(maxWidth: .infinity).padding(.vertical, 9)
                                    .background(Theme.grad).cornerRadius(10)
                            }
                            .disabled(printer.identityReading)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("当前序列号：\(printer.identitySN.isEmpty ? "—" : printer.identitySN)")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundColor(Theme.cyan)
                            Text("硬件版本：\(printer.identityHW.isEmpty ? "—" : printer.identityHW)　软件版本：\(printer.identitySW.isEmpty ? "—" : printer.identitySW)")
                                .font(.system(size: 10)).foregroundColor(Theme.sub)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("机身原序列号（写回时用）").font(.system(size: 10)).foregroundColor(Theme.sub)
                            TextField("B3S-B9100281", text: $originalSN)
                                .font(.system(size: 13, design: .monospaced)).foregroundColor(Theme.txt)
                                .padding(9).background(Color.black.opacity(0.3)).cornerRadius(9)
                                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.white.opacity(0.08), lineWidth: 1))
                                .keyboardDone()
                        }
                        Button("复制写回命令") {
                            UIPasteboard.general.string = "test set id \(originalSN)"
                            copiedTip = "✓ 已复制 test set id \(originalSN)"
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { copiedTip = "" }
                        }
                        .font(.system(size: 11, weight: .semibold)).foregroundColor(Theme.cyan)
                        if showFixGuide {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("① 蓝牙通道无写序列号指令，本 App 只读、不写入出厂参数。")
                                Text("② 写回需走精臣 USB 串口维修控制台：打印机关机 → 插 USB 数据线到电脑（充电模式）→ 运行电脑端「B3S序列号修复工具」→ 点「写回序列号」，工具会先发 #10001 读硬件版本与设备名，再发 test set id \(originalSN) 写回并复核。")
                                Text("③ 写回后拔线开机，打印自检页确认 Serial Num 与 Hard-Version 是否恢复。若硬件版本仍 V00.00，需精臣售后用产线工装重写参数区（客服 400-860-8800）。")
                            }
                            .font(.system(size: 10)).foregroundColor(Theme.sub)
                            .padding(10).background(Color.black.opacity(0.35)).cornerRadius(9)
                        }
                        if !copiedTip.isEmpty {
                            Text(copiedTip).font(.system(size: 10, weight: .semibold)).foregroundColor(Theme.green)
                        }
                    }
                    .padding(14).glassCard()

                    // 诊断
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Text("蓝牙协议诊断").font(.system(size: 13, weight: .bold)).foregroundColor(Theme.txt)
                            Spacer()
                            Button("复制") { copyDiag() }
                                .font(.system(size: 11, weight: .semibold)).foregroundColor(Theme.cyan)
                            Button("分享") { shareDiag = true }
                                .font(.system(size: 11)).foregroundColor(Theme.cyan)
                            Button(showLogs ? "收起" : "展开") { showLogs.toggle() }
                                .font(.system(size: 11)).foregroundColor(Theme.sub)
                            Button("清空") { printer.clearLogs() }
                                .font(.system(size: 11)).foregroundColor(Theme.dim)
                        }
                        if !copiedTip.isEmpty {
                            Text(copiedTip).font(.system(size: 10, weight: .semibold)).foregroundColor(Theme.green)
                        }
                        if showLogs {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 3) {
                                    ForEach(Array(printer.logs.enumerated()), id: \.offset) { _, l in
                                        Text(l).font(.system(size: 9, design: .monospaced)).foregroundColor(Theme.sub)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .contentShape(Rectangle())
                                            .onTapGesture { copyDiag(l) }
                                    }
                                }
                            }
                            .frame(height: 220)
                            .padding(10).background(Color.black.opacity(0.4)).cornerRadius(9)
                            Text("点「复制」拷贝全部诊断日志，点任意一行可单独复制；也可「分享」导出。")
                                .font(.system(size: 9)).foregroundColor(Theme.dim)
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
        .sheet(isPresented: $showTemplateEdit) { TemplateEditView(cfg: $cfg) }
        .sheet(isPresented: $shareDiag) { ShareSheet(items: [printer.logs.joined(separator: "\n")]) }
    }

    private func copyDiag(_ line: String? = nil) {
        let content = line ?? printer.logs.joined(separator: "\n")
        guard !content.isEmpty else {
            copiedTip = "暂无诊断日志"
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { copiedTip = "" }
            return
        }
        UIPasteboard.general.string = content
        copiedTip = line != nil ? "✓ 已复制该行" : "✓ 已复制全部诊断日志（\(printer.logs.count) 条）"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { copiedTip = "" }
    }

    private func printAddressLabel() {
        let preset = LabelRenderer.sizePresets[labelSizeIdx]
        let bmp = LabelRenderer.renderAddress(cfg: cfg, wMm: preset.wMm, hMm: preset.hMm)
        Task { await printer.printLabel(bmp, copies: printCopies) }
    }
}

// MARK: - 模版文案编辑

struct TemplateEditView: View {
    @Binding var cfg: TemplateConfig
    @Environment(\.dismiss) var dismiss

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    tfield("标签标题（模版一顶部大字）", text: $cfg.shopTitle)
                    tfield("右侧 Logo 名称", text: $cfg.shopMark)
                    tfield("右侧 Logo 英文", text: $cfg.shopSub)
                    tfield("底部感谢语", text: $cfg.thanks)
                    Divider().background(Color.white.opacity(0.15))
                    tfield("收货人姓名（模版二）", text: $cfg.recvName)
                    tfield("收货地址（模版二）", text: $cfg.recvAddress)
                    Button {
                        cfg.save()
                        dismiss()
                    } label: {
                        Text("保存模版").font(.system(size: 13, weight: .bold)).foregroundColor(.white)
                            .frame(maxWidth: .infinity).padding(.vertical, 12)
                            .background(Theme.grad).cornerRadius(10)
                    }
                }
                .padding(16)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("编辑标签模版")
            .navigationBarItems(trailing: Button("取消") { dismiss() }.foregroundColor(Theme.cyan))
            .dismissKeyboardOnTap()
        }
    }

    private func tfield(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 10)).foregroundColor(Theme.sub)
            TextField("", text: text)
                .font(.system(size: 13)).foregroundColor(Theme.txt)
                .padding(10).background(Color.black.opacity(0.3)).cornerRadius(9)
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.white.opacity(0.08), lineWidth: 1))
                .keyboardDone()
        }
    }
}
