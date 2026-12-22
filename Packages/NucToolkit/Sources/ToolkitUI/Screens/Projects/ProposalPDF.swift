import CoreGraphics
import CoreText
import Foundation
import NucPhysKit

/// A4 pages of a proposal draft, laid out with Core Text: paragraphs flow over pages, table rows stay whole
/// and the table header is repeated on every page.
enum ProposalPDF {
    static func data(_ draft: ProposalDraft) -> Data {
        let data = NSMutableData()
        var box = Writer.page
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
        let writer = Writer(context)
        for block in draft.blocks { writer.draw(block) }
        writer.finish()
        return data as Data
    }

    private final class Writer {
        static let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        private let margin: CGFloat = 45
        private let context: CGContext
        private var number = 0
        /// Distance from the bottom of the page to the next line's top.
        private var y: CGFloat = 0
        private var width: CGFloat { Self.page.width - 2 * margin }
        private var top: CGFloat { Self.page.height - margin }

        init(_ context: CGContext) { self.context = context; newPage() }

        private func newPage() {
            if number > 0 { context.endPDFPage() }
            number += 1
            context.beginPDFPage(nil)
            y = top
            let footer = text("Gamow draft · page \(number)", size: 8, gray: 0.45)
            context.textPosition = CGPoint(x: margin, y: margin - 20)
            CTLineDraw(CTLineCreateWithAttributedString(footer), context)
        }

        func finish() { context.endPDFPage(); context.closePDF() }

        private func text(_ s: String, size: CGFloat, bold: Bool = false, gray: CGFloat = 0, warning: Bool = false) -> CFAttributedString {
            let font = CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
            let color = warning ? CGColor(red: 0.75, green: 0.3, blue: 0, alpha: 1) : CGColor(gray: gray, alpha: 1)
            return CFAttributedStringCreate(nil, s as CFString, [kCTFontAttributeName: font, kCTForegroundColorAttributeName: color] as CFDictionary)
        }

        func draw(_ block: ProposalDraft.Block) {
            switch block {
            case .title(let s): flow(text(s, size: 18, bold: true)); y -= 8
            case .heading(let s):
                if y < margin + 70 { newPage() }      // no heading alone at the end of a page
                y -= 8; flow(text(s, size: 12, bold: true)); y -= 4
            case .paragraph(let s): flow(text(s, size: 10)); y -= 6
            case .todo(let s): flow(text("TODO: \(s)", size: 10, bold: true, warning: true)); y -= 6
            case .bullets(let items):
                for s in items {
                    if y < margin + 14 { newPage() }
                    context.textPosition = CGPoint(x: margin + 2, y: y - 10)
                    CTLineDraw(CTLineCreateWithAttributedString(text("•", size: 10)), context)
                    flow(text(s, size: 10), indent: 14); y -= 3
                }
                y -= 4
            case .table(let header, let rows): table(header, rows)
            }
        }

        private func fit(_ setter: CTFramesetter, from start: Int, width: CGFloat, height: CGFloat) -> (height: CGFloat, length: Int) {
            var range = CFRange()
            let size = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(location: start, length: 0), nil,
                                                                    CGSize(width: width, height: height), &range)
            return (size.height.rounded(.up) + 1, range.length)
        }

        private func place(_ setter: CTFramesetter, from start: Int, length: Int, x: CGFloat, top: CGFloat, width: CGFloat, height: CGFloat) {
            let path = CGPath(rect: CGRect(x: x, y: top - height, width: width, height: height), transform: nil)
            CTFrameDraw(CTFramesetterCreateFrame(setter, CFRange(location: start, length: length), path, nil), context)
        }

        /// Text that continues on the next page when it does not fit.
        private func flow(_ string: CFAttributedString, indent: CGFloat = 0) {
            let setter = CTFramesetterCreateWithAttributedString(string), total = CFAttributedStringGetLength(string)
            var start = 0
            while start < total {
                let room = y - margin
                let part = room > 14 ? fit(setter, from: start, width: width - indent, height: room) : (height: 0, length: 0)
                guard part.length > 0 else {
                    if y == top { return }            // does not fit even on an empty page
                    newPage(); continue
                }
                place(setter, from: start, length: part.length, x: margin + indent, top: y, width: width - indent, height: part.height)
                start += part.length
                y -= part.height
                if start < total { newPage() }
            }
        }

        private func table(_ header: [String], _ rows: [[String]]) {
            guard !header.isEmpty else { return }
            let size: CGFloat = header.count > 6 ? 6.5 : 9, pad: CGFloat = 3
            func measure(_ s: String, bold: Bool) -> CGFloat {
                CTLineGetTypographicBounds(CTLineCreateWithAttributedString(text(s, size: size, bold: bold)), nil, nil, nil).rounded(.up) + 2 * pad + 1
            }
            // Column widths between the longest word and the longest cell.
            let columns = header.indices.map { i -> (word: CGFloat, full: CGFloat) in
                let cells = [(header[i], true)] + rows.map { (i < $0.count ? $0[i] : "", false) }
                let word = cells.map { c in c.0.split(separator: " ").map { measure(String($0), bold: c.1) }.max() ?? 0 }.max() ?? 0
                return (word, max(word, cells.map { measure($0.0, bold: $0.1) }.max() ?? 0))
            }
            let word = columns.map(\.word).reduce(0, +), full = columns.map(\.full).reduce(0, +)
            let widths = columns.map { c -> CGFloat in
                if full <= width { return c.full * width / max(full, 1) }
                if word >= width { return c.word * width / word }
                return c.word + (c.full - c.word) * (width - word) / (full - word)
            }
            func row(_ cells: [String], bold: Bool) {
                let setters = header.indices.map { CTFramesetterCreateWithAttributedString(text($0 < cells.count && !cells[$0].isEmpty ? cells[$0] : " ", size: size, bold: bold)) }
                let height = min(zip(setters, widths).map { fit($0, from: 0, width: $1 - 2 * pad, height: 10_000).height }.max() ?? 0, top - margin - 60) + 2 * pad
                // The header needs a row below it.
                if y - height * (bold ? 2 : 1) < margin {
                    newPage()
                    if !bold { row(header, bold: true) }
                }
                var x = margin
                for (setter, w) in zip(setters, widths) {
                    place(setter, from: 0, length: 0, x: x + pad, top: y - pad, width: w - 2 * pad, height: height - 2 * pad)
                    x += w
                }
                y -= height
                context.setStrokeColor(CGColor(gray: bold ? 0.3 : 0.8, alpha: 1))
                context.setLineWidth(bold ? 0.8 : 0.4)
                context.strokeLineSegments(between: [CGPoint(x: margin, y: y), CGPoint(x: margin + width, y: y)])
            }
            row(header, bold: true)
            for cells in rows { row(cells, bold: false) }
            y -= 8
        }
    }
}
