import Foundation
import UIKit

/// 打印机需要的 1bit 位图（MSB-first，1=黑点）
struct LabelBitmap {
    let width: Int      // 像素宽（打印头方向）
    let height: Int     // 像素高（走纸方向 = 行数）
    let rows: [[UInt8]] // 每行 stride = ceil(width/8) 字节
}

/// 把中文标签用系统字体渲染成 1bit 位图（203dpi: 1mm ≈ 8px）
enum LabelRenderer {

    /// 标签尺寸预设（mm）
    static let sizePresets: [(name: String, wMm: Int, hMm: Int)] = [
        ("50 × 30 mm", 50, 30),
        ("60 × 40 mm", 60, 40),
        ("70 × 50 mm", 70, 50),
        ("40 × 30 mm", 40, 30),
    ]

    @MainActor
    static func renderSale(_ s: Sale, wMm: Int, hMm: Int) -> LabelBitmap {
        let w = wMm * 8, h = hMm * 8
        let ctx = beginContext(w: w, h: h)
        let pad = 16
        let titleSize: CGFloat = w >= 400 ? 26 : 22
        let bodySize: CGFloat = w >= 400 ? 20 : 17
        let smallSize: CGFloat = w >= 400 ? 15 : 13

        // 外框
        drawRect(ctx, x: 4, y: 4, w: w - 8, h: h - 8, line: 3)
        // 标题栏
        drawRect(ctx, x: 4, y: 4, w: w - 8, h: 44, fill: true)
        drawText(ctx, "保修标签", x: pad, y: 12, size: titleSize, bold: true, color: .white)
        let shortId = String(s.id.uuidString.suffix(6)).uppercased()
        drawText(ctx, "NO.\(shortId)", x: w - pad - 120, y: 16, size: smallSize, bold: false, color: .white, align: .right, width: 120)

        var y = 56
        let rowH = max(28, (h - 95) / 6)

        // 顾客
        drawLine(ctx, x1: pad, y: y + rowH - 3, x2: w - pad, y2: y + rowH - 3, width: 1)
        drawText(ctx, "顾客：\(s.customerName.isEmpty ? "—" : s.customerName)", x: pad, y: y + 3, size: bodySize, bold: true)
        if !s.customerPhone.isEmpty {
            drawText(ctx, s.customerPhone, x: w - pad - 170, y: y + 3, size: bodySize, bold: false, align: .right, width: 170)
        }
        y += rowH

        // 扩容硬盘型号
        drawLine(ctx, x1: pad, y: y + rowH - 3, x2: w - pad, y2: y + rowH - 3, width: 1)
        drawText(ctx, "硬盘：\(s.diskModel.isEmpty ? "—" : s.diskModel)", x: pad, y: y + 3, size: bodySize, bold: true)
        y += rowH

        // 芯片型号（若有）
        if !s.chipModel.isEmpty {
            drawLine(ctx, x1: pad, y: y + rowH - 3, x2: w - pad, y2: y + rowH - 3, width: 1)
            drawText(ctx, "芯片：\(s.chipModel)", x: pad, y: y + 3, size: bodySize, bold: false)
            y += rowH
        }

        // 价格 + 保修
        drawLine(ctx, x1: pad, y: y + rowH - 3, x2: w - pad, y2: y + rowH - 3, width: 1)
        drawText(ctx, "金额：\(fmtMoney(s.price))", x: pad, y: y + 3, size: bodySize, bold: true)
        drawText(ctx, "保修 \(s.warrantyMonths) 个月", x: w - pad - 170, y: y + 3, size: smallSize, bold: false, align: .right, width: 170)
        y += rowH

        let end = s.warrantyEnd.isEmpty ? warrantyDateString(s.date, months: s.warrantyMonths) : s.warrantyEnd
        drawLine(ctx, x1: pad, y: y + rowH - 3, x2: w - pad, y2: y + rowH - 3, width: 1)
        drawText(ctx, "保修至：\(end)", x: pad, y: y + 3, size: bodySize, bold: true)
        y += rowH

        let footerY = Int(CGFloat(h) - smallSize - 12)
        if y + Int(smallSize) + 6 < footerY {
            drawText(ctx, "\(Self.shortDate(s.date))  ·  凭此标签享受保修服务", x: pad, y: footerY, size: smallSize, bold: false)
        }
        return finishContext(ctx, width: w)
    }

    @MainActor
    static func renderPurchase(_ p: Purchase, wMm: Int, hMm: Int) -> LabelBitmap {
        let w = wMm * 8, h = hMm * 8
        let ctx = beginContext(w: w, h: h)
        let pad = 16
        let titleSize: CGFloat = w >= 400 ? 26 : 22
        let bodySize: CGFloat = w >= 400 ? 20 : 17
        let smallSize: CGFloat = w >= 400 ? 15 : 13

        drawRect(ctx, x: 4, y: 4, w: w - 8, h: h - 8, line: 3)
        drawRect(ctx, x: 4, y: 4, w: w - 8, h: 44, fill: true)
        drawText(ctx, "进货·芯片", x: pad, y: 12, size: titleSize, bold: true, color: .white)

        var y = 58
        let rowH = max(28, (h - 95) / 5)
        func sep() { drawLine(ctx, x1: pad, y: y + rowH - 3, x2: w - pad, y2: y + rowH - 3, width: 1) }

        drawText(ctx, "型号：\(p.chipModel.isEmpty ? "—" : p.chipModel)", x: pad, y: y + 3, size: bodySize + 2, bold: true)
        sep(); y += rowH

        drawText(ctx, "进价：\(fmtMoney(p.unitPrice))", x: pad, y: y + 3, size: bodySize, bold: true)
        drawText(ctx, "数量：\(p.quantity)", x: w - pad - 140, y: y + 3, size: bodySize, bold: false, align: .right, width: 140)
        sep(); y += rowH

        drawText(ctx, "金额：\(fmtMoney(p.total))", x: pad, y: y + 3, size: bodySize, bold: true)
        sep(); y += rowH

        if !p.supplier.isEmpty {
            drawText(ctx, "供应商：\(p.supplier)", x: pad, y: y + 3, size: smallSize + 2, bold: false)
            y += rowH
        }
        drawText(ctx, "\(Self.shortDate(p.date))  ·  进货入库标签", x: pad, y: Int(CGFloat(h) - smallSize - 12), size: smallSize, bold: false)

        return finishContext(ctx, width: w)
    }

    // MARK: - CoreGraphics 绘制辅助

    private static func beginContext(w: Int, h: Int) -> CGContext {
        UIGraphicsBeginImageContextWithOptions(CGSize(width: w, height: h), false, 1.0)
        guard let ctx = UIGraphicsGetCurrentContext() else { fatalError("no ctx") }
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return ctx
    }

    private static func finishContext(_ ctx: CGContext, width w: Int) -> LabelBitmap {
        guard let img = UIGraphicsGetImageFromCurrentImageContext(),
              let cg = img.cgImage,
              let provider = cg.dataProvider,
              let data = provider.data as Data? else {
            UIGraphicsEndImageContext()
            return LabelBitmap(width: w, height: 1, rows: [Array(repeating: 0xFF, count: (w + 7) / 8)])
        }
        UIGraphicsEndImageContext()
        let bpr = cg.bytesPerRow
        let h = cg.height
        let stride = (w + 7) / 8
        var rows: [[UInt8]] = []
        rows.reserveCapacity(h)
        let bytes = [UInt8](data)
        for y in 0..<h {
            var line = [UInt8](repeating: 0, count: stride)
            let base = y * bpr
            for x in 0..<w {
                let off = base + x * 4 // RGBA8
                if off + 2 < bytes.count {
                    let lum = Int(bytes[off]) + Int(bytes[off + 1]) + Int(bytes[off + 2])
                    if lum / 3 < 165 { // 黑点
                        line[x / 8] |= (0x80 >> UInt8(x % 8))
                    }
                }
            }
            rows.append(line)
        }
        return LabelBitmap(width: w, height: h, rows: rows)
    }

    private static func drawText(_ ctx: CGContext, _ text: String, x: Int, y: Int,
                                 size: CGFloat, bold: Bool, color: UIColor = .black,
                                 align: NSTextAlignment = .left, width: Int = 0) {
        let font = UIFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let ns = text as NSString
        let textW = ns.size(withAttributes: attrs).width
        let drawX: CGFloat
        switch align {
        case .right: drawX = CGFloat(x + width) - textW
        case .center: drawX = CGFloat(x) + (CGFloat(width) - textW) / 2
        default: drawX = CGFloat(x)
        }
        ns.draw(at: CGPoint(x: drawX, y: CGFloat(y)), withAttributes: attrs)
    }

    private static func drawRect(_ ctx: CGContext, x: Int, y: Int, w: Int, h: Int, line: CGFloat = 0, fill: Bool = false) {
        let r = CGRect(x: x, y: y, width: w, height: h)
        if fill {
            ctx.setFillColor(UIColor.black.cgColor)
            ctx.fill(r)
        } else {
            ctx.setStrokeColor(UIColor.black.cgColor)
            ctx.setLineWidth(line)
            ctx.stroke(r)
        }
    }

    private static func drawLine(_ ctx: CGContext, x1: Int, y: Int, x2: Int, y2: Int, width: CGFloat) {
        ctx.setStrokeColor(UIColor.black.cgColor)
        ctx.setLineWidth(width)
        ctx.move(to: CGPoint(x: x1, y: y))
        ctx.addLine(to: CGPoint(x: x2, y: y2))
        ctx.strokePath()
    }

    static func shortDate(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.string(from: d)
    }

    static func warrantyDateString(_ from: Date, months: Int) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8)!
        let end = cal.date(byAdding: .month, value: max(months, 0), to: from) ?? from
        return shortDate(end)
    }
}
