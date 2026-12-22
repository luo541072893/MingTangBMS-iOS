import SwiftUI

struct InventoryView: View {
    @EnvironmentObject var store: DataStore
    @Binding var shareURL: URL?

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 14) {
                    let st = store.stats
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        miniStat("进货总额", fmtMoney(st.purchaseTotal), Theme.cyan)
                        miniStat("出货总额", fmtMoney(st.saleTotal), Theme.amber)
                        miniStat("估算毛利", fmtMoney(st.grossProfit), Theme.green)
                        miniStat("库存货值", fmtMoney(st.stockValue), Theme.red)
                    }

                    Button {
                        shareURL = store.exportCSV()
                    } label: {
                        HStack {
                            Image(systemName: "square.and.arrow.up")
                            Text("导出全部数据 CSV（Excel 可打开）")
                        }
                        .font(.system(size: 13, weight: .bold)).foregroundColor(.white)
                        .frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(Theme.grad).cornerRadius(10)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("按芯片型号库存 (\(store.inventory.count))").font(.system(size: 14, weight: .bold)).foregroundColor(Theme.txt)
                        if store.inventory.isEmpty {
                            emptyBox("暂无库存数据，先登记进货")
                        } else {
                            ForEach(store.inventory) { it in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text(it.chipModel).font(.system(size: 13, weight: .bold)).foregroundColor(Theme.txt)
                                        Spacer()
                                        Text("库存 \(it.stockQty) 件")
                                            .font(.system(size: 12, weight: .bold))
                                            .foregroundColor(it.stockQty > 0 ? Theme.green : Theme.dim)
                                    }
                                    HStack {
                                        Text("进 \(it.inQty) · 出 \(it.outQty)").font(.system(size: 10)).foregroundColor(Theme.sub)
                                        Text("·").foregroundColor(Theme.dim)
                                        Text("均价 \(fmtMoney(it.avgCost))").font(.system(size: 10)).foregroundColor(Theme.sub)
                                        Spacer()
                                        Text("货值 \(fmtMoney(it.stockValue))").font(.system(size: 10)).foregroundColor(Theme.cyan)
                                    }
                                }
                                .padding(12).glassCard()
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("说明").font(.system(size: 12, weight: .bold)).foregroundColor(Theme.sub)
                        Text("估算毛利 = 出货总额 − 出货芯片按平均进价计算的成本；出货时填写与进货一致的芯片型号即可自动扣减库存与核算成本。")
                            .font(.system(size: 10)).foregroundColor(Theme.dim)
                    }
                    .padding(12).glassCard()
                }
                .padding(16)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("库存 / 统计")
        }
    }

    private func miniStat(_ t: String, _ v: String, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(t).font(.system(size: 10)).foregroundColor(Theme.sub)
            Text(v).font(.system(size: 17, weight: .bold)).foregroundColor(c).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12).glassCard()
    }
}
