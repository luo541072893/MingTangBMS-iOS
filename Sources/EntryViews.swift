import SwiftUI

// MARK: - 进货页

struct PurchaseView: View {
    @EnvironmentObject var store: DataStore
    @EnvironmentObject var printer: NiimbotPrinter
    @Binding var labelSizeIdx: Int
    @Binding var printCopies: Int
    @Binding var toast: String

    @State private var chipModel = ""
    @State private var unitPrice = ""
    @State private var quantity = "1"
    @State private var supplier = ""
    @State private var note = ""
    @State private var date = Date()
    @State private var showDate = false

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 14) {
                    // 录入表单
                    VStack(alignment: .leading, spacing: 10) {
                        Text("进货登记").font(.system(size: 15, weight: .bold)).foregroundColor(Theme.txt)
                        field("芯片型号 *", text: $chipModel, placeholder: "如：NAND-128G / BGA152")
                        if !store.knownChipModels.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(store.knownChipModels.prefix(12), id: \.self) { m in
                                        Button(m) { chipModel = m }
                                        .font(.system(size: 10)).foregroundColor(Theme.cyan)
                                        .padding(.horizontal, 8).padding(.vertical, 5)
                                        .background(Theme.cyan.opacity(0.12)).cornerRadius(8)
                                    }
                                }
                            }
                        }
                        HStack(spacing: 10) {
                            field("进价 (元)", text: $unitPrice, placeholder: "0.00", keyboard: .decimalPad)
                            field("数量", text: $quantity, placeholder: "1", keyboard: .numberPad)
                        }
                        field("供应商 / 来源", text: $supplier, placeholder: "选填")
                        field("备注", text: $note, placeholder: "选填")

                        HStack {
                            Button {
                                withAnimation { showDate.toggle() }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "calendar")
                                    Text("进货日期：\(LabelRenderer.shortDate(date))")
                                }.font(.system(size: 11)).foregroundColor(Theme.sub)
                            }
                            Spacer()
                        }
                        if showDate {
                            DatePicker("", selection: $date, displayedComponents: .date)
                                .datePickerStyle(.compact).labelsHidden().colorScheme(.dark)
                        }

                        Button {
                            save()
                        } label: {
                            Text("保存进货记录").font(.system(size: 13, weight: .bold)).foregroundColor(.white)
                                .frame(maxWidth: .infinity).padding(.vertical, 12)
                                .background(Theme.grad).cornerRadius(10)
                        }
                        .disabled(chipModel.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .padding(14).glassCard()

                    LabelPicker(idx: $labelSizeIdx)

                    // 进货记录
                    VStack(alignment: .leading, spacing: 10) {
                        Text("进货记录 (\(store.purchases.count))").font(.system(size: 14, weight: .bold)).foregroundColor(Theme.txt)
                        if store.purchases.isEmpty {
                            emptyBox("暂无进货记录")
                        } else {
                            ForEach(store.purchases) { p in
                                VStack(alignment: .leading, spacing: 7) {
                                    HStack {
                                        Text(p.chipModel).font(.system(size: 13, weight: .bold)).foregroundColor(Theme.txt)
                                        Spacer()
                                        Text(fmtMoney(p.total)).font(.system(size: 14, weight: .bold)).foregroundColor(Theme.cyan)
                                    }
                                    HStack {
                                        Text("\(fmtMoney(p.unitPrice)) × \(p.quantity)")
                                            .font(.system(size: 11)).foregroundColor(Theme.sub)
                                        if !p.supplier.isEmpty {
                                            Text("· \(p.supplier)").font(.system(size: 11)).foregroundColor(Theme.dim)
                                        }
                                        Spacer()
                                        Text(LabelRenderer.shortDate(p.date)).font(.system(size: 10)).foregroundColor(Theme.dim)
                                    }
                                    if !p.note.isEmpty {
                                        Text(p.note).font(.system(size: 10)).foregroundColor(Theme.dim)
                                    }
                                    HStack {
                                        Spacer()
                                        Button {
                                            printLabel(p)
                                        } label: {
                                            Label("打印芯片标签", systemImage: "printer")
                                                .font(.system(size: 10, weight: .semibold)).foregroundColor(Theme.cyan)
                                                .padding(.horizontal, 9).padding(.vertical, 5)
                                                .background(Theme.cyan.opacity(0.12)).cornerRadius(8)
                                        }
                                        Button {
                                            store.deletePurchase(p.id)
                                        } label: {
                                            Image(systemName: "trash").font(.system(size: 11)).foregroundColor(Theme.red)
                                                .padding(6).background(Theme.red.opacity(0.1)).cornerRadius(8)
                                        }
                                    }
                                }
                                .padding(12).glassCard()
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("进货")
            .dismissKeyboardOnTap()
        }
    }

    private func save() {
        let price = Double(unitPrice) ?? 0
        let qty = Int(quantity) ?? 1
        let p = Purchase(date: date, chipModel: chipModel.trimmingCharacters(in: .whitespacesAndNewlines),
                         unitPrice: price, quantity: max(qty, 1),
                         supplier: supplier.trimmingCharacters(in: .whitespacesAndNewlines),
                         note: note.trimmingCharacters(in: .whitespacesAndNewlines))
        store.addPurchase(p)
        chipModel = ""; unitPrice = ""; quantity = "1"; supplier = ""; note = ""
        toast = "✓ 进货已保存"
    }

    private func printLabel(_ p: Purchase) {
        guard printer.state.contains("已连接") else {
            toast = "请先在「打印设置」连接 B3S 打印机"
            return
        }
        let preset = LabelRenderer.sizePresets[labelSizeIdx]
        let bmp = LabelRenderer.renderPurchase(p, wMm: preset.wMm, hMm: preset.hMm)
        toast = "正在发送芯片标签…"
        Task { await printer.printLabel(bmp, copies: printCopies) }
    }
}

// MARK: - 出货页

struct SaleView: View {
    @EnvironmentObject var store: DataStore
    @EnvironmentObject var printer: NiimbotPrinter
    @Binding var labelSizeIdx: Int
    @Binding var printCopies: Int
    @Binding var toast: String

    @State private var customerName = ""
    @State private var contactName = ""
    @State private var customerPhone = ""
    @State private var chipModel = ""
    @State private var diskModel = ""
    @State private var project = ""
    @State private var expressNo = ""
    @State private var price = ""
    @State private var warrantyMonths = "12"
    @State private var customWarrantyEnd = ""
    @State private var note = ""
    @State private var date = Date()
    @State private var showDate = false
    @State private var search = ""
    @State private var showScanner = false

    private var filtered: [Sale] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return store.sales }
        return store.sales.filter {
            $0.customerName.lowercased().contains(q) ||
            $0.contactName.lowercased().contains(q) ||
            $0.customerPhone.lowercased().contains(q) ||
            $0.diskModel.lowercased().contains(q) ||
            $0.project.lowercased().contains(q) ||
            $0.expressNo.lowercased().contains(q) ||
            $0.chipModel.lowercased().contains(q) ||
            $0.note.lowercased().contains(q) ||
            String($0.id.uuidString.suffix(6)).lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("出货登记 · 按保修标签模版").font(.system(size: 15, weight: .bold)).foregroundColor(Theme.txt)
                        field("型号 *（如 LS50AL88U71S）", text: $diskModel, placeholder: "设备/硬盘型号")
                        field("项目（如 三星5.1 64G）", text: $project, placeholder: "扩容项目")
                        if !store.knownDiskModels.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(store.knownDiskModels.prefix(12), id: \.self) { m in
                                        Button(m) { diskModel = m }
                                        .font(.system(size: 10)).foregroundColor(Theme.amber)
                                        .padding(.horizontal, 8).padding(.vertical, 5)
                                        .background(Theme.amber.opacity(0.12)).cornerRadius(8)
                                    }
                                }
                            }
                        }
                        field("用户名（如 微信 专题）", text: $customerName, placeholder: "用户名 / 顾客")
                        HStack(spacing: 10) {
                            field("联系人", text: $contactName, placeholder: "姓名")
                            field("联系电话", text: $customerPhone, placeholder: "手机号", keyboard: .phonePad)
                        }
                        // 快递单号 + 扫码识别
                        VStack(alignment: .leading, spacing: 4) {
                            Text("快递单号（可点右侧扫码自动识别）").font(.system(size: 10)).foregroundColor(Theme.sub)
                            HStack(spacing: 6) {
                                TextField("扫码或手动输入快递单号", text: $expressNo)
                                    .keyboardType(.numberPad)
                                    .font(.system(size: 13)).foregroundColor(Theme.txt)
                                    .padding(10).background(Color.black.opacity(0.3)).cornerRadius(9)
                                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.white.opacity(0.08), lineWidth: 1))
                                    .keyboardDone()
                                Button {
                                    showScanner = true
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "barcode.viewfinder")
                                        Text("扫码")
                                    }
                                    .font(.system(size: 12, weight: .bold)).foregroundColor(.white)
                                    .padding(.horizontal, 12).padding(.vertical, 10)
                                    .background(Theme.grad).cornerRadius(9)
                                }
                            }
                        }
                        field("芯片型号（扣库存）", text: $chipModel, placeholder: "选填，关联进货型号")
                        if !store.knownChipModels.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(store.knownChipModels.prefix(12), id: \.self) { m in
                                        Button(m) { chipModel = m }
                                        .font(.system(size: 10)).foregroundColor(Theme.cyan)
                                        .padding(.horizontal, 8).padding(.vertical, 5)
                                        .background(Theme.cyan.opacity(0.12)).cornerRadius(8)
                                    }
                                }
                            }
                        }
                        HStack(spacing: 10) {
                            field("成交价 (元)", text: $price, placeholder: "0.00", keyboard: .decimalPad)
                            field("保修 (月)", text: $warrantyMonths, placeholder: "12", keyboard: .numberPad)
                        }
                        HStack(spacing: 6) {
                            ForEach([3, 6, 12, 24], id: \.self) { m in
                                Button("\(m)个月") { warrantyMonths = "\(m)" }
                                    .font(.system(size: 10)).foregroundColor(warrantyMonths == "\(m)" ? .white : Theme.sub)
                                    .padding(.horizontal, 9).padding(.vertical, 5)
                                    .background(warrantyMonths == "\(m)" ? Theme.amber : Theme.card)
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.1)))
                                    .cornerRadius(8)
                            }
                        }
                        field("指定保修截止日期（选填，留空按保修月数自动算）", text: $customWarrantyEnd, placeholder: "YYYY-MM-DD")

                        HStack {
                            Button { withAnimation { showDate.toggle() } } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "calendar")
                                    Text("出货日期：\(LabelRenderer.shortDate(date))")
                                }.font(.system(size: 11)).foregroundColor(Theme.sub)
                            }
                            Spacer()
                        }
                        if showDate {
                            DatePicker("", selection: $date, displayedComponents: .date)
                                .datePickerStyle(.compact).labelsHidden().colorScheme(.dark)
                        }
                        field("备注", text: $note, placeholder: "选填")

                        Button { save() } label: {
                            Text("保存出货并打印标签").font(.system(size: 13, weight: .bold)).foregroundColor(.white)
                                .frame(maxWidth: .infinity).padding(.vertical, 12)
                                .background(LinearGradient(colors: [Theme.amber, Color.orange], startPoint: .leading, endPoint: .trailing))
                                .cornerRadius(10)
                        }
                        .disabled(diskModel.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .padding(14).glassCard()

                    LabelPicker(idx: $labelSizeIdx)

                    // 搜索 + 记录
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("出货记录 (\(store.sales.count))").font(.system(size: 14, weight: .bold)).foregroundColor(Theme.txt)
                            Spacer()
                            Text("\(filtered.count) 条").font(.system(size: 10)).foregroundColor(Theme.dim)
                        }
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass").foregroundColor(Theme.dim).font(.system(size: 12))
                            TextField("搜姓名 / 电话 / 硬盘型号 / 单号", text: $search)
                                .font(.system(size: 12)).foregroundColor(Theme.txt)
                                .keyboardDone()
                        }
                        .padding(9).background(Color.black.opacity(0.28)).cornerRadius(9)

                        if filtered.isEmpty {
                            emptyBox(search.isEmpty ? "暂无出货记录" : "没有匹配的记录")
                        } else {
                            ForEach(filtered) { s in
                                VStack(alignment: .leading, spacing: 7) {
                                    HStack {
                                        Text(s.customerName).font(.system(size: 13, weight: .bold)).foregroundColor(Theme.txt)
                                        if !s.customerPhone.isEmpty {
                                            Text(s.customerPhone).font(.system(size: 10)).foregroundColor(Theme.dim)
                                        }
                                        Spacer()
                                        Text(fmtMoney(s.price)).font(.system(size: 14, weight: .bold)).foregroundColor(Theme.amber)
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        if !s.diskModel.isEmpty {
                                            Text("型号：\(s.diskModel)" + (s.project.isEmpty ? "" : " · 项目：\(s.project)"))
                                                .font(.system(size: 11)).foregroundColor(Theme.cyan)
                                        }
                                        if !s.contactName.isEmpty || !s.customerPhone.isEmpty {
                                            Text("联系人：\([s.contactName, s.customerPhone].filter { !$0.isEmpty }.joined(separator: " "))")
                                                .font(.system(size: 10)).foregroundColor(Theme.sub)
                                        }
                                        if !s.expressNo.isEmpty {
                                            Text("快递单号：\(s.expressNo)").font(.system(size: 10)).foregroundColor(Theme.green)
                                        }
                                        if !s.chipModel.isEmpty {
                                            Text("芯片：\(s.chipModel)").font(.system(size: 10)).foregroundColor(Theme.sub)
                                        }
                                        let end = s.warrantyEnd.isEmpty
                                            ? LabelRenderer.warrantyDateString(s.date, months: s.warrantyMonths)
                                            : s.warrantyEnd
                                        Text("保修至 \(end)（\(s.warrantyMonths)个月） · \(LabelRenderer.shortDate(s.date)) · NO.\(String(s.id.uuidString.suffix(6)).uppercased())")
                                            .font(.system(size: 10)).foregroundColor(Theme.dim)
                                    }
                                    HStack {
                                        if s.labelPrinted {
                                            Text("已打标").font(.system(size: 9)).foregroundColor(Theme.green)
                                        }
                                        Spacer()
                                        Button {
                                            printLabel(s)
                                        } label: {
                                            Label("打印保修标签", systemImage: "printer")
                                                .font(.system(size: 10, weight: .semibold)).foregroundColor(Theme.amber)
                                                .padding(.horizontal, 9).padding(.vertical, 5)
                                                .background(Theme.amber.opacity(0.12)).cornerRadius(8)
                                        }
                                        Button { store.deleteSale(s.id) } label: {
                                            Image(systemName: "trash").font(.system(size: 11)).foregroundColor(Theme.red)
                                                .padding(6).background(Theme.red.opacity(0.1)).cornerRadius(8)
                                        }
                                    }
                                }
                                .padding(12).glassCard()
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("出货")
            .dismissKeyboardOnTap()
        }
        .sheet(isPresented: $showScanner) {
            BarcodeScannerView(
                onScan: { code in
                    expressNo = code
                    showScanner = false
                    toast = "✓ 已识别快递单号：\(code)"
                },
                onCancel: { showScanner = false }
            )
            .ignoresSafeArea()
        }
    }

    private func save() {
        var s = Sale(
            date: date,
            customerName: customerName.trimmingCharacters(in: .whitespacesAndNewlines),
            contactName: contactName.trimmingCharacters(in: .whitespacesAndNewlines),
            customerPhone: customerPhone.trimmingCharacters(in: .whitespacesAndNewlines),
            chipModel: chipModel.trimmingCharacters(in: .whitespacesAndNewlines),
            diskModel: diskModel.trimmingCharacters(in: .whitespacesAndNewlines),
            project: project.trimmingCharacters(in: .whitespacesAndNewlines),
            expressNo: expressNo.trimmingCharacters(in: .whitespacesAndNewlines),
            price: Double(price) ?? 0,
            warrantyMonths: Int(warrantyMonths) ?? 12,
            warrantyEnd: customWarrantyEnd.trimmingCharacters(in: .whitespacesAndNewlines),
            note: note.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        store.addSale(s)
        customerName = ""; contactName = ""; customerPhone = ""; chipModel = ""
        diskModel = ""; project = ""; expressNo = ""
        price = ""; customWarrantyEnd = ""; note = ""
        toast = "✓ 出货已保存"
        printLabel(s)
    }

    private func printLabel(_ s: Sale) {
        guard printer.state.contains("已连接") else {
            toast = "已保存，请先在「打印设置」连接 B3S 后补打标签"
            return
        }
        let preset = LabelRenderer.sizePresets[labelSizeIdx]
        let bmp = LabelRenderer.renderSale(s, wMm: preset.wMm, hMm: preset.hMm)
        toast = "正在发送保修标签…"
        Task {
            await printer.printLabel(bmp, copies: printCopies)
            var updated = s
            updated.labelPrinted = true
            store.updateSale(updated)
        }
    }
}

// MARK: - 通用输入

func field(_ title: String, text: Binding<String>, placeholder: String, keyboard: UIKeyboardType = .default) -> some View {
    VStack(alignment: .leading, spacing: 4) {
        Text(title).font(.system(size: 10)).foregroundColor(Theme.sub)
        TextField(placeholder, text: text)
            .keyboardType(keyboard)
            .font(.system(size: 13)).foregroundColor(Theme.txt)
            .padding(10).background(Color.black.opacity(0.3)).cornerRadius(9)
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.white.opacity(0.08), lineWidth: 1))
            .keyboardDone()
    }
}
