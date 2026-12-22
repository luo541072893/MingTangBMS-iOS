import Foundation
import SwiftUI

// MARK: - 数据模型

struct Purchase: Identifiable, Codable, Hashable {
    var id = UUID()
    var date: Date = Date()
    var chipModel: String = ""      // 芯片型号
    var unitPrice: Double = 0       // 进价（单价）
    var quantity: Int = 1           // 数量
    var supplier: String = ""       // 供应商（可选）
    var note: String = ""           // 备注

    var total: Double { unitPrice * Double(quantity) }
}

struct Sale: Identifiable, Codable, Hashable {
    var id = UUID()
    var date: Date = Date()
    var customerName: String = ""   // 顾客姓名
    var customerPhone: String = ""  // 顾客电话
    var chipModel: String = ""      // 关联芯片型号（用于扣库存/算成本）
    var diskModel: String = ""      // 扩容项目用的硬盘型号
    var price: Double = 0           // 成交价
    var warrantyMonths: Int = 12    // 保修时长（月）
    var warrantyEnd: String = ""    // 保修截止日期 YYYY-MM-DD（可手动指定）
    var quantity: Int = 1
    var note: String = ""
    var labelPrinted: Bool = false
}

struct InventoryItem: Identifiable {
    var id: String { chipModel }
    let chipModel: String
    var inQty: Int = 0
    var outQty: Int = 0
    var totalCost: Double = 0       // 进货总成本
    var avgCost: Double { inQty > 0 ? totalCost / Double(inQty) : 0 }
    var stockQty: Int { inQty - outQty }
    var stockValue: Double { avgCost * Double(max(stockQty, 0)) }
}

struct OverviewStats {
    var purchaseTotal: Double = 0
    var saleTotal: Double = 0
    var grossProfit: Double = 0
    var stockCount: Int = 0
    var stockValue: Double = 0
    var purchaseCount: Int = 0
    var saleCount: Int = 0
}

// MARK: - 本地数据存储（Documents 目录 JSON，无需账号/联网）

@MainActor
final class DataStore: ObservableObject {
    @Published var purchases: [Purchase] = []
    @Published var sales: [Sale] = []

    private let fileURL: URL = {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("jxc_data.json")
    }()

    init() { load() }

    func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(StoreSnapshot.self, from: data) else { return }
        purchases = decoded.purchases
        sales = decoded.sales
    }

    func save() {
        let snap = StoreSnapshot(purchases: purchases, sales: sales)
        if let data = try? JSONEncoder().encode(snap) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    func addPurchase(_ p: Purchase) { purchases.insert(p, at: 0); save() }
    func updatePurchase(_ p: Purchase) {
        if let i = purchases.firstIndex(where: { $0.id == p.id }) { purchases[i] = p; save() }
    }
    func deletePurchase(_ id: UUID) { purchases.removeAll { $0.id == id }; save() }

    func addSale(_ s: Sale) { sales.insert(s, at: 0); save() }
    func updateSale(_ s: Sale) {
        if let i = sales.firstIndex(where: { $0.id == s.id }) { sales[i] = s; save() }
    }
    func deleteSale(_ id: UUID) { sales.removeAll { $0.id == id }; save() }

    // MARK: 统计

    var inventory: [InventoryItem] {
        var map: [String: InventoryItem] = [:]
        for p in purchases {
            let key = p.chipModel.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            var it = map[key] ?? InventoryItem(chipModel: key)
            it.inQty += p.quantity
            it.totalCost += p.total
            map[key] = it
        }
        for s in sales {
            let key = s.chipModel.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            var it = map[key] ?? InventoryItem(chipModel: key)
            it.outQty += s.quantity
            map[key] = it
        }
        return map.values.sorted { $0.chipModel < $1.chipModel }
    }

    var stats: OverviewStats {
        var st = OverviewStats()
        st.purchaseTotal = purchases.reduce(0) { $0 + $1.total }
        st.saleTotal = sales.reduce(0) { $0 + $1.price }
        st.purchaseCount = purchases.count
        st.saleCount = sales.count
        // 成本 = 出货物料按对应芯片平均进价 * 出货数量
        let inv = Dictionary(uniqueKeysWithValues: inventory.map { ($0.chipModel, $0) })
        var cost: Double = 0
        for s in sales {
            let key = s.chipModel.trimmingCharacters(in: .whitespacesAndNewlines)
            if let it = inv[key], it.inQty > 0 {
                cost += it.avgCost * Double(s.quantity)
            }
        }
        st.grossProfit = st.saleTotal - cost
        st.stockCount = inventory.reduce(0) { $0 + max($1.stockQty, 0) }
        st.stockValue = inventory.reduce(0) { $0 + $1.stockValue }
        return st
    }

    /// 进货记录里出现过的芯片型号（出货表单快速选择）
    var knownChipModels: [String] {
        Array(Set(purchases.compactMap {
            let s = $0.chipModel.trimmingCharacters(in: .whitespacesAndNewlines)
            return s.isEmpty ? nil : s
        })).sorted()
    }

    /// 出货记录里出现过的硬盘型号（快速选择）
    var knownDiskModels: [String] {
        Array(Set(sales.compactMap {
            let s = $0.diskModel.trimmingCharacters(in: .whitespacesAndNewlines)
            return s.isEmpty ? nil : s
        })).sorted()
    }

    // MARK: CSV 导出（UTF-8 BOM，Excel 打开中文不乱码）

    func exportCSV() -> URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = dir.appendingPathComponent("进销存管家_导出_\(Self.dateStamp()).csv")
        var text = ""
        text += "【进货记录】\n"
        text += "日期,芯片型号,进价,数量,金额,供应商,备注\n"
        let df = Self.csvDateFormatter
        for p in purchases.sorted(by: { $0.date > $1.date }) {
            text += "\(df.string(from: p.date)),\(csv(p.chipModel)),\(p.unitPrice),\(p.quantity),\(p.total),\(csv(p.supplier)),\(csv(p.note))\n"
        }
        text += "\n【出货记录】\n"
        text += "日期,顾客姓名,顾客电话,芯片型号,扩容硬盘型号,售价,数量,保修(月),保修截止,备注\n"
        for s in sales.sorted(by: { $0.date > $1.date }) {
            text += "\(df.string(from: s.date)),\(csv(s.customerName)),\(csv(s.customerPhone)),\(csv(s.chipModel)),\(csv(s.diskModel)),\(s.price),\(s.quantity),\(s.warrantyMonths),\(csv(s.warrantyEnd)),\(csv(s.note))\n"
        }
        text += "\n【库存汇总】\n"
        text += "芯片型号,进货数,出货数,库存数,平均进价,库存货值\n"
        for it in inventory {
            text += "\(csv(it.chipModel)),\(it.inQty),\(it.outQty),\(it.stockQty),\(it.avgCost),\(it.stockValue)\n"
        }
        text += "\n【经营汇总】\n"
        let st = stats
        text += "进货总额,\(st.purchaseTotal)\n出货总额,\(st.saleTotal)\n估算毛利,\(st.grossProfit)\n库存件数,\(st.stockCount)\n库存货值,\(st.stockValue)\n"

        let bom = "\u{FEFF}"
        try? (bom + text).write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func csv(_ s: String) -> String {
        let clean = s.replacingOccurrences(of: "\"", with: "\"\"")
        return clean.contains(",") || clean.contains("\n") ? "\"\(clean)\"" : clean
    }

    static let csvDateFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm"; return f
    }()
    static func dateStamp() -> String {
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd_HHmm"; return f.string(from: Date())
    }
}

private struct StoreSnapshot: Codable {
    var purchases: [Purchase]
    var sales: [Sale]
}

// MARK: - 通用格式化

func fmtMoney(_ v: Double) -> String {
    String(format: "¥%.2f", v)
}
