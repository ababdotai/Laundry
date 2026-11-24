import AppKit
import CoreText
import PDFKit

enum PDFIssue: String, Error {
    case unreadable = "PDF 损坏、加密或页数超过 200 页。"
    case scan = "有页面没有可读取的文字。扫描件需要先做 OCR。"
    case large = "PDF 提取文字超过 16 万字符。"
    case render = "文字版 PDF 无法重建或校验。"
}

enum LocalPDF {
    static func extract(_ data: Data, verifying: Bool = false) throws -> [String] {
        guard let doc = PDFDocument(data: data), !doc.isEncrypted, (1...200).contains(doc.pageCount) else {
            throw PDFIssue.unreadable
        }
        var pages: [String] = []
        var total = 0
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { throw PDFIssue.unreadable }
            let text = page.string ?? ""
            if !verifying && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw PDFIssue.scan }
            total += text.utf16.count
            guard total <= 160_000 || verifying else { throw PDFIssue.large }
            pages.append(text)
        }
        return pages
    }

    static func render(_ pages: [String]) throws -> Data {
        let buffer = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let consumer = CGDataConsumer(data: buffer),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { throw PDFIssue.render }
        let path = CGPath(rect: box.insetBy(dx: 42, dy: 46), transform: nil)
        let font = NSFont(name: "PingFangSC-Regular", size: 12) ?? NSFont.systemFont(ofSize: 12)
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = 22
        paragraph.lineSpacing = 3
        for text in pages {
            let attr = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.black, .paragraphStyle: paragraph])
            let fs = CTFramesetterCreateWithAttributedString(attr)
            var pos = 0
            repeat {
                ctx.beginPDFPage(nil)
                let frame = CTFramesetterCreateFrame(fs, CFRange(location: pos, length: 0), path, nil)
                CTFrameDraw(frame, ctx)
                ctx.endPDFPage()
                let advanced = CTFrameGetVisibleStringRange(frame).length
                if advanced == 0 && pos < attr.length { throw PDFIssue.render }
                pos += advanced
            } while pos < attr.length
        }
        ctx.closePDF()
        return buffer as Data
    }

    static func command(_ action: String) -> Int32 {
        do {
            let input = FileHandle.standardInput.readDataToEndOfFile()
            let output: Data
            if action == "extract" || action == "verify" {
                output = try JSONEncoder().encode(extract(input, verifying: action == "verify"))
            } else if action == "render" {
                output = try render(JSONDecoder().decode([String].self, from: input))
            } else { throw PDFIssue.render }
            FileHandle.standardOutput.write(output)
            return 0
        } catch {
            let message = (error as? PDFIssue)?.rawValue ?? PDFIssue.render.rawValue
            FileHandle.standardError.write(Data(message.utf8))
            return 1
        }
    }
}
