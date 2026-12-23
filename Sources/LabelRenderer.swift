import Foundation
import UIKit

/// 打印机需要的 1bit 位图（MSB-first，1=黑点）
struct LabelBitmap {
    let width: Int      // 像素宽（打印头方向）
    let height: Int     // 像素高（走纸方向 = 行数）
    let rows: [[UInt8]] // 每行 stride = ceil(width/8) 字节
}

/// 按用户模版渲染 203dpi 1bit 位图
/// 清晰度关键：2× 超采样绘制 + 粗体描边 + 降采样均值二值化，避免细笔画断裂发虚
enum LabelRenderer {

    /// 标签尺寸预设（mm）—— 首项 40×30 为用户主力规格，设为默认
    static let sizePresets: [(name: String, wMm: Int, hMm: Int)] = [
        ("40 × 30 mm（常用·默认）", 40, 30),
        ("50 × 30 mm", 50, 30),
        ("50 × 35 mm", 50, 35),
        ("60 × 40 mm", 60, 40),
        ("70 × 45 mm", 70, 45),
    ]

    private static let ss = 2 // 超采样倍数

    // MARK: - 出货保修标签（模版一：创客空间-专注于扩容）

    @MainActor
    static func renderSale(_ s: Sale, wMm: Int, hMm: Int, cfg: TemplateConfig = .load()) -> LabelBitmap {
        let W = wMm * 8, H = hMm * 8
        let ctx = beginContext(w: W * ss, h: H * ss)
        let pad = Int(CGFloat(W) * 0.045)
        let compact = H <= 260 // 40×30 等小规格：线条更细、小字放大，避免糊成一团

        // 圆角外框
        drawRoundRect(ctx, x: 5, y: 5, w: W - 10, h: H - 10, r: compact ? 10 : 14, line: compact ? 2 : 3)

        // 顶部大标题 + 粗虚线
        let titleSize = CGFloat(H) * 0.105
        drawFittedText(ctx, cfg.shopTitle, x: pad, y: Int(CGFloat(H) * 0.04),
                       size: titleSize, bold: true, maxWidth: W - pad * 2, align: .center)
        drawDashedLine(ctx, x1: 6, x2: W - 6, y: Int(CGFloat(H) * 0.185),
                       width: compact ? 2.5 : 3.5, dash: compact ? 12 : 16, gap: compact ? 7 : 10)

        // 右侧齿轮 Logo 区域
        let logoCX = CGFloat(W) * 0.855
        let logoCY = CGFloat(H) * 0.40
        let logoR = CGFloat(H) * 0.115
        drawGear(ctx, cx: logoCX, cy: logoCY, r: logoR, teeth: 6)
        drawFittedText(ctx, cfg.shopMark, x: Int(logoCX - logoR * 1.5), y: Int(logoCY + logoR * 1.25),
                       size: CGFloat(H) * (compact ? 0.055 : 0.045), bold: true, maxWidth: Int(logoR * 3), align: .center)
        if !compact {
            drawFittedText(ctx, cfg.shopSub, x: Int(logoCX - logoR * 1.5), y: Int(logoCY + logoR * 1.25 + CGFloat(H) * 0.052),
                           size: CGFloat(H) * 0.026, bold: false, maxWidth: Int(logoR * 3), align: .center)
        }

        // 左侧正文行（占左侧 ~76%）
        let textMaxW = Int(CGFloat(W) * 0.72)
        let rowSize = CGFloat(H) * 0.064
        let rowStep = CGFloat(H) * 0.098
        let startY = CGFloat(H) * 0.225
        let rows: [(String, String)] = [
            ("型号：", s.diskModel.isEmpty ? "—" : s.diskModel),
            ("项目：", s.project.isEmpty ? (s.chipModel.isEmpty ? "—" : s.chipModel) : s.project),
            ("用户名：", s.customerName.isEmpty ? "—" : s.customerName),
            ("联系人：", [s.contactName, s.customerPhone].filter { !$0.isEmpty }.joined(separator: " ") ),
            ("快递单号：", s.expressNo.isEmpty ? "—" : s.expressNo),
        ]
        for (i, row) in rows.enumerated() {
            let y = Int(startY + CGFloat(i) * rowStep)
            let prefix = row.0
            let val = row.1.isEmpty ? "—" : row.1
            let full = prefix + val
            drawFittedText(ctx, full, x: pad, y: y, size: rowSize, bold: true, maxWidth: textMaxW, align: .left)
        }

        // 底部感谢语（自动换行 2 行）+ 日期时间
        let footSize = CGFloat(H) * 0.050
        let footTop = CGFloat(H) * 0.76
        let footLines = wrapText(cfg.thanks, size: footSize, bold: false, maxWidth: W - pad * 2, maxLines: 2)
        for (i, line) in footLines.enumerated() {
            drawFittedText(ctx, line, x: pad, y: Int(footTop + CGFloat(i) * (footSize * 1.22)),
                           size: footSize, bold: false, maxWidth: W - pad * 2, align: .left)
        }
        let df = DateFormatter()
        df.dateFormat = "yyyy年MM月dd日 HH:mm:ss"
        df.timeZone = TimeZone(secondsFromGMT: 8)
        drawFittedText(ctx, df.string(from: s.date), x: pad, y: Int(CGFloat(H) - footSize - 14),
                       size: footSize, bold: false, maxWidth: W - pad * 2, align: .center)

        return finishContext(ctx, width: W, height: H)
    }

    // MARK: - 收货地址标签（模版二：大字姓名 + 地址）

    @MainActor
    static func renderAddress(cfg: TemplateConfig = .load(), wMm: Int, hMm: Int) -> LabelBitmap {
        let W = wMm * 8, H = hMm * 8
        let ctx = beginContext(w: W * ss, h: H * ss)
        let pad = Int(CGFloat(W) * 0.05)

        let nameSize = CGFloat(H) * 0.24
        drawFittedText(ctx, cfg.recvName, x: pad, y: Int(CGFloat(H) * 0.06),
                       size: nameSize, bold: true, maxWidth: W - pad * 2, align: .center)

        let addrSize = CGFloat(H) * 0.088
        let lines = wrapText(cfg.recvAddress, size: addrSize, bold: true, maxWidth: W - pad * 2, maxLines: 5)
        let addrTop = CGFloat(H) * 0.36
        for (i, line) in lines.enumerated() {
            drawFittedText(ctx, line, x: pad, y: Int(addrTop + CGFloat(i) * addrSize * 1.45),
                           size: addrSize, bold: true, maxWidth: W - pad * 2, align: .center)
        }
        return finishContext(ctx, width: W, height: H)
    }

    // MARK: - 进货芯片标签

    @MainActor
    static func renderPurchase(_ p: Purchase, wMm: Int, hMm: Int) -> LabelBitmap {
        let W = wMm * 8, H = hMm * 8
        let ctx = beginContext(w: W * ss, h: H * ss)
        let pad = Int(CGFloat(W) * 0.045)

        drawRoundRect(ctx, x: 5, y: 5, w: W - 10, h: H - 10, r: 14, line: 3)
        let titleSize = CGFloat(H) * 0.115
        drawFittedText(ctx, "进货 · 芯片入库", x: pad, y: 10, size: titleSize, bold: true, maxWidth: W - pad * 2, align: .center)
        drawDashedLine(ctx, x1: 6, x2: W - 6, y: Int(CGFloat(H) * 0.22), width: 3, dash: 14, gap: 9)

        let rowSize = CGFloat(H) * 0.095
        let rowStep = CGFloat(H) * 0.165
        let startY = CGFloat(H) * 0.27
        let rows = [
            "型号：\(p.chipModel.isEmpty ? "—" : p.chipModel)",
            "进价：\(fmtMoney(p.unitPrice))   数量：\(p.quantity)",
            "金额：\(fmtMoney(p.total))",
        ]
        for (i, r) in rows.enumerated() {
            drawFittedText(ctx, r, x: pad, y: Int(startY + CGFloat(i) * rowStep),
                           size: rowSize, bold: true, maxWidth: W - pad * 2, align: .left)
        }
        if !p.supplier.isEmpty {
            drawFittedText(ctx, "供应商：\(p.supplier)", x: pad, y: Int(startY + 3 * rowStep),
                           size: rowSize * 0.82, bold: false, maxWidth: W - pad * 2, align: .left)
        }
        drawFittedText(ctx, "\(shortDate(p.date)) · 进货入库标签", x: pad, y: Int(CGFloat(H) - rowSize * 0.85 - 12),
                       size: rowSize * 0.75, bold: false, maxWidth: W - pad * 2, align: .center)
        return finishContext(ctx, width: W, height: H)
    }

    // MARK: - 2× 超采样降采样 → 1bit 位图

    private static func beginContext(w: Int, h: Int) -> CGContext {
        UIGraphicsBeginImageContextWithOptions(CGSize(width: w, height: h), false, 1.0)
        guard let ctx = UIGraphicsGetCurrentContext() else { fatalError("no ctx") }
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return ctx
    }

    private static func finishContext(_ ctx: CGContext, width W: Int, height H: Int) -> LabelBitmap {
        guard let img = UIGraphicsGetImageFromCurrentImageContext(),
              let cg = img.cgImage,
              let provider = cg.dataProvider,
              let data = provider.data as Data? else {
            UIGraphicsEndImageContext()
            return LabelBitmap(width: W, height: H, rows: Array(repeating: Array(repeating: 0, count: (W + 7) / 8), count: H))
        }
        UIGraphicsEndImageContext()
        let bpr = cg.bytesPerRow
        let bytes = [UInt8](data)
        let stride = (W + 7) / 8
        var rows: [[UInt8]] = []
        rows.reserveCapacity(H)
        let threshold = 175 // 超采样平均亮度 <175 判黑（笔画更饱满）

        for y in 0..<H {
            var line = [UInt8](repeating: 0, count: stride)
            for x in 0..<W {
                var sum = 0
                var cnt = 0
                for dy in 0..<ss {
                    for dx in 0..<ss {
                        let off = (y * ss + dy) * bpr + (x * ss + dx) * 4
                        if off + 2 < bytes.count {
                            sum += (Int(bytes[off]) + Int(bytes[off + 1]) + Int(bytes[off + 2])) / 3
                            cnt += 1
                        }
                    }
                }
                if cnt > 0 && sum / cnt < threshold {
                    line[x / 8] |= (0x80 >> UInt8(x % 8))
                }
            }
            rows.append(line)
        }
        return LabelBitmap(width: W, height: H, rows: rows)
    }

    // MARK: - 绘制辅助（逻辑坐标，内部自动 ×ss）

    private static func font(_ size: CGFloat, _ bold: Bool) -> UIFont {
        UIFont.systemFont(ofSize: size * CGFloat(ss), weight: bold ? .bold : .regular)
    }

    private static func drawFittedText(_ ctx: CGContext, _ text: String, x: Int, y: Int,
                                       size: CGFloat, bold: Bool, maxWidth: Int, align: NSTextAlignment = .left) {
        var sz = size
        let f = font(sz, bold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: f, .foregroundColor: UIColor.black,
            .strokeColor: UIColor.black, .strokeWidth: bold ? sz * CGFloat(ss) * 0.035 : 0
        ]
        let w = (text as NSString).size(withAttributes: attrs).width
        if w > CGFloat(maxWidth * ss) && w > 0 {
            sz = sz * CGFloat(maxWidth * ss) / w
        }
        let finalAttrs: [NSAttributedString.Key: Any] = [
            .font: font(sz, bold), .foregroundColor: UIColor.black,
            .strokeColor: UIColor.black, .strokeWidth: bold ? sz * CGFloat(ss) * 0.035 : 0
        ]
        let ns = text as NSString
        let finalW = ns.size(withAttributes: finalAttrs).width
        let lx = CGFloat(x * ss)
        let ly = CGFloat(y * ss)
        let drawX: CGFloat
        switch align {
        case .center: drawX = lx + (CGFloat(maxWidth * ss) - finalW) / 2
        case .right:  drawX = lx + CGFloat(maxWidth * ss) - finalW
        default:      drawX = lx
        }
        ns.draw(at: CGPoint(x: drawX, y: ly), withAttributes: finalAttrs)
    }

    private static func wrapText(_ text: String, size: CGFloat, bold: Bool, maxWidth: Int, maxLines: Int) -> [String] {
        let attrs: [NSAttributedString.Key: Any] = [.font: font(size, bold)]
        let maxW = CGFloat(maxWidth * ss)
        var lines: [String] = []
        var current = ""
        for ch in text {
            let candidate = current + String(ch)
            if (candidate as NSString).size(withAttributes: attrs).width > maxW && !current.isEmpty {
                lines.append(current)
                current = String(ch)
                if lines.count >= maxLines { break }
            } else {
                current = candidate
            }
        }
        if lines.count < maxLines && !current.isEmpty { lines.append(current) }
        return lines
    }

    private static func drawRoundRect(_ ctx: CGContext, x: Int, y: Int, w: Int, h: Int, r: CGFloat, line: CGFloat) {
        let rect = CGRect(x: x * ss, y: y * ss, width: w * ss, height: h * ss)
        let path = UIBezierPath(roundedRect: rect, cornerRadius: r * CGFloat(ss))
        ctx.setStrokeColor(UIColor.black.cgColor)
        ctx.setLineWidth(line * CGFloat(ss))
        ctx.addPath(path.cgPath)
        ctx.strokePath()
    }

    private static func drawDashedLine(_ ctx: CGContext, x1: Int, x2: Int, y: Int,
                                       width: CGFloat, dash: CGFloat, gap: CGFloat) {
        ctx.saveGState()
        ctx.setStrokeColor(UIColor.black.cgColor)
        ctx.setLineWidth(width * CGFloat(ss))
        ctx.setLineDash(phase: 0, lengths: [dash * CGFloat(ss), gap * CGFloat(ss)])
        ctx.move(to: CGPoint(x: x1 * ss, y: y * ss))
        ctx.addLine(to: CGPoint(x: x2 * ss, y: y * ss))
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// 绘制黑色六齿齿轮 Logo（中心白圆）
    private static func drawGear(_ ctx: CGContext, cx: CGFloat, cy: CGFloat, r: CGFloat, teeth: Int) {
        let c = cx * CGFloat(ss), cyy = cy * CGFloat(ss), rr = r * CGFloat(ss)
        let rOut = rr, rIn = rr * 0.72
        let path = UIBezierPath()
        let n = teeth * 4
        for i in 0..<n {
            let angle = CGFloat(i) * 2 * CGFloat.pi / CGFloat(n) - CGFloat.pi / 2
            let isTip = (i % 4 == 0 || i % 4 == 1)
            let rad = isTip ? rOut : rIn
            let px = c + cos(angle) * rad
            let py = cyy + sin(angle) * rad
            if i == 0 { path.move(to: CGPoint(x: px, y: py)) } else { path.addLine(to: CGPoint(x: px, y: py)) }
        }
        path.close()
        ctx.setFillColor(UIColor.black.cgColor)
        ctx.addPath(path.cgPath)
        ctx.fillPath()
        // 中心白圆
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fillEllipse(in: CGRect(x: c - rr * 0.30, y: cyy - rr * 0.30, width: rr * 0.60, height: rr * 0.60))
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
