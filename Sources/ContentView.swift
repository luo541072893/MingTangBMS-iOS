import SwiftUI
import UIKit

struct ContentView: View {
    @EnvironmentObject var store: DataStore
    @EnvironmentObject var printer: NiimbotPrinter
    @State private var tab = 0
    @AppStorage("labelSizeIdx") var labelSizeIdx = 0
    @AppStorage("printCopies") var printCopies = 1
    @State private var shareURL: URL?
    @State private var toast: String = ""

    var body: some View {
        TabView(selection: $tab) {
            OverviewView(tab: $tab).tabItem {
                Label("概览", systemImage: "chart.bar.fill")
            }.tag(0)
            PurchaseView(labelSizeIdx: $labelSizeIdx, printCopies: $printCopies, toast: $toast)
                .tabItem { Label("进货", systemImage: "arrow.down.to.line") }.tag(1)
            SaleView(labelSizeIdx: $labelSizeIdx, printCopies: $printCopies, toast: $toast)
                .tabItem { Label("出货", systemImage: "arrow.up.to.line") }.tag(2)
            InventoryView(shareURL: $shareURL)
                .tabItem { Label("库存/统计", systemImage: "cube.transparent") }.tag(3)
            PrinterView()
                .tabItem { Label("打印设置", systemImage: "printer.fill") }.tag(4)
        }
        .accentColor(Theme.cyan)
        .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
            if let url = shareURL { ShareSheet(items: [url]) }
        }
        .overlay(alignment: .top) {
            if !toast.isEmpty {
                Text(toast)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Theme.card.opacity(0.96))
                    .overlay(RoundedRectangle(cornerRadius: 20).stroke(Theme.cyan.opacity(0.5)))
                    .cornerRadius(20)
                    .padding(.top, 8)
                    .onAppear {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { toast = "" }
                    }
            }
        }
    }
}

// MARK: - 概览页

struct OverviewView: View {
    @EnvironmentObject var store: DataStore
    @EnvironmentObject var printer: NiimbotPrinter
    @Binding var tab: Int

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 14) {
                    // 顶部状态条
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("进销存管家").font(.system(size: 22, weight: .bold)).foregroundColor(Theme.txt)
                            Text("芯片 · 扩容 · 保修 · 标签打印").font(.system(size: 11)).foregroundColor(Theme.dim)
                        }
                        Spacer()
                        HStack(spacing: 5) {
                            Circle().fill(printer.state.contains("已连接") ? Theme.green : Theme.dim).frame(width: 7, height: 7)
                            Text(printer.state.contains("已连接") ? "B3S 已连接" : "打印机未连")
                                .font(.system(size: 10)).foregroundColor(Theme.sub)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Theme.card).cornerRadius(12)
                    }

                    let st = store.stats
                    // 四个核心数字
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        statCard("进货总额", fmtMoney(st.purchaseTotal), "\(st.purchaseCount) 笔", Theme.cyan)
                        statCard("出货总额", fmtMoney(st.saleTotal), "\(st.saleCount) 笔", Theme.amber)
                        statCard("估算毛利", fmtMoney(st.grossProfit), "按芯片平均进价", Theme.green)
                        statCard("当前库存", "\(st.stockCount) 件", "货值 " + fmtMoney(st.stockValue), Theme.red)
                    }

                    // 快捷操作
                    HStack(spacing: 12) {
                        Button { tab = 1 } label: {
                            HStack { Image(systemName: "arrow.down.circle.fill"); Text("登记进货") }
                                .font(.system(size: 13, weight: .bold)).foregroundColor(.white)
                                .frame(maxWidth: .infinity).padding(.vertical, 14)
                                .background(Theme.grad).cornerRadius(12)
                        }
                        Button { tab = 2 } label: {
                            HStack { Image(systemName: "arrow.up.circle.fill"); Text("登记出货") }
                                .font(.system(size: 13, weight: .bold)).foregroundColor(.white)
                                .frame(maxWidth: .infinity).padding(.vertical, 14)
                                .background(LinearGradient(colors: [Theme.amber, Color.orange], startPoint: .leading, endPoint: .trailing))
                                .cornerRadius(12)
                        }
                    }

                    // 最近出货
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("最近出货").font(.system(size: 14, weight: .bold)).foregroundColor(Theme.txt)
                            Spacer()
                            Button("查看全部") { tab = 2 }.font(.system(size: 11)).foregroundColor(Theme.cyan)
                        }
                        if store.sales.isEmpty {
                            emptyBox("暂无出货记录，点上方「登记出货」开始")
                        } else {
                            ForEach(store.sales.prefix(5)) { s in
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(s.customerName.isEmpty ? "未填顾客" : s.customerName)
                                            .font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.txt)
                                        Text("\(s.diskModel.isEmpty ? "—" : s.diskModel) · \(LabelRenderer.shortDate(s.date))")
                                            .font(.system(size: 10)).foregroundColor(Theme.dim)
                                    }
                                    Spacer()
                                    Text(fmtMoney(s.price)).font(.system(size: 14, weight: .bold)).foregroundColor(Theme.amber)
                                }
                                .padding(11).glassCard()
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationBarHidden(true)
        }
    }

    private func statCard(_ title: String, _ value: String, _ sub: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 11)).foregroundColor(Theme.sub)
            Text(value).font(.system(size: 20, weight: .bold)).foregroundColor(color).lineLimit(1).minimumScaleFactor(0.7)
            Text(sub).font(.system(size: 10)).foregroundColor(Theme.dim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14).glassCard()
    }
}

// MARK: - 通用组件

func emptyBox(_ text: String) -> some View {
    Text(text).font(.system(size: 12)).foregroundColor(Theme.dim)
        .frame(maxWidth: .infinity).padding(.vertical, 26)
        .glassCard()
}

struct LabelPicker: View {
    @Binding var idx: Int
    var body: some View {
        HStack {
            Text("标签尺寸").font(.system(size: 11)).foregroundColor(Theme.sub)
            Spacer()
            Picker("", selection: $idx) {
                ForEach(0..<LabelRenderer.sizePresets.count, id: \.self) { i in
                    Text(LabelRenderer.sizePresets[i].name).tag(i)
                }
            }
            .pickerStyle(.menu).labelsHidden()
            .foregroundColor(Theme.cyan)
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
