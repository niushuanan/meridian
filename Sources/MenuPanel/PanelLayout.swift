import AppKit

struct PanelLayout {
    static let titleWidth: CGFloat = 222
    let accountRows: [CGRect]
    struct TaskRow {
        let frame: CGRect
        let barY: CGFloat
        var centerY: CGFloat { (frame.minY + barY) / 2 - 1 }
        let textHeight: CGFloat
        let font = NSFont.systemFont(ofSize: 12.5)
        let style: NSParagraphStyle
        static let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine]

        init(_ title: String, top: CGFloat) {
            // A truncating paragraph would end at line one. Wrap first, then truncate the last visible line.
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byWordWrapping
            paragraph.lineSpacing = 1
            style = paragraph
            let bounds = CGSize(width: PanelLayout.titleWidth, height: 36)
            let box = (title as NSString).boundingRect(with: bounds, options: Self.options,
                                                       attributes: [.font: font, .paragraphStyle: paragraph])
            textHeight = ceil(box.height)
            barY = top + (textHeight > 20 ? 43 : 27)
            frame = CGRect(x: 18, y: top, width: 396, height: barY - top + 11)
        }
    }

    let tokens = CGRect(x: 0, y: 46, width: 432, height: 118)
    let accounts, pipeline, memory, footer: CGRect
    let tasks: [TaskRow]
    let size: CGSize

    init(_ data: PanelContent) {
        var top = tokens.maxY + 36
        var rows = [CGRect]()
        for card in data.accounts.prefix(3) {
            let count = card.available(at: data.now).count
            let height: CGFloat = count == 0 ? 48 : count == 1 ? 54 : 66
            rows.append(CGRect(x: 14, y: top, width: 404, height: height))
            top += height
        }
        accountRows = rows
        let roster = top - tokens.maxY + (rows.isEmpty ? 34 : 8)
        var y: CGFloat = 36
        let titles = data.tasks.prefix(2).map { event in
            let row = TaskRow(event.headline, top: y)
            y = row.frame.maxY
            return row
        }
        let flowHeight = max(70, y + 8)
        size = .init(width: 432, height: tokens.maxY + roster + flowHeight + 56 + 40)
        footer = .init(x: 0, y: size.height - 40, width: 432, height: 40)
        memory = .init(x: 0, y: footer.minY - 56, width: 432, height: 56)
        pipeline = .init(x: 0, y: memory.minY - flowHeight, width: 432, height: flowHeight)
        accounts = .init(x: 0, y: tokens.maxY, width: 432, height: pipeline.minY - tokens.maxY)
        tasks = titles
    }

    func finishRect(for row: TaskRow) -> CGRect {
        CGRect(x: 362, y: pipeline.minY + row.centerY - 11, width: 56, height: 22)
    }

    var rosterEnd: CGFloat { accountRows.last?.maxY ?? accounts.minY + 36 }
}
