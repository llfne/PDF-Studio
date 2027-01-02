import SwiftUI
import PDFKit

struct Notebook {
    enum Format: String, CaseIterable {
        case a4 = "A4", a5 = "A5", b5 = "B5", letter = "Letter"
        var size: CGSize {
            switch self {
            case .a4: return CGSize(width: 210, height: 297)
            case .a5: return CGSize(width: 148, height: 210)
            case .b5: return CGSize(width: 176, height: 250)
            case .letter: return CGSize(width: 215.9, height: 279.4)
            }
        }
    }
    var title = ""
    var format = Format.a4
    var landscape = false
    var count = 1
    var note = NotePaper(pattern: .lines, gap: 8, stock: .cream)
    var size: CGSize {
        let s = format.size
        return landscape ? CGSize(width: s.height, height: s.width) : s
    }

    // Reuse one vector original across the notebook. Each sheet gets its own
    // stable page identity, independent PencilKit drawing, and bookmark.
    func makePages(in directory: URL) throws -> [MobilePage] {
        try note.validate()
        guard (1...100).contains(count), note.drawable(size) else { throw Problem("请检查纸样和页数") }
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = title.isEmpty ? note.pattern.rawValue + "笔记" : title
        let url = directory.appendingPathComponent(FileOutput.stem(name) + ".pdf")
        let unit = 72.0 / 25.4
        var box = CGRect(x: 0, y: 0, width: size.width * unit, height: size.height * unit)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { throw Problem("无法创建笔记纸") }
            defer { ctx.closePDF() }
            ctx.beginPDFPage(nil)
            defer { ctx.endPDFPage() }
            ctx.setFillColor(NotePaper.color(note.background))
            ctx.fill(box)
            ctx.translateBy(x: 0, y: box.height)
            ctx.scaleBy(x: unit, y: -unit)
            try note.draw(ctx, size: size, original: .null)
        }
        guard let base = try MobileEngine.importFile(url).first else { throw Problem("无法读取笔记纸") }
        return (0..<count).map { _ in
            var page = base
            page.id = UUID()
            return page
        }
    }
}

struct NotebookView: View {
    @ObservedObject var studio: MobileStudio
    @State private var draft = Notebook()
    private var isNew: Bool { studio.pages.isEmpty }
    private var title: String { isNew ? "新建笔记" : "插入笔记纸" }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 16) {
                        Canvas { graphics, bounds in
                            graphics.withCGContext { ctx in
                                ctx.setFillColor(NotePaper.color(draft.note.background))
                                ctx.fill(CGRect(origin: .zero, size: bounds))
                                ctx.scaleBy(x: bounds.width/draft.size.width, y: bounds.height/draft.size.height)
                                try? draft.note.draw(ctx, size: draft.size, original: .null)
                            }
                        }
                        .aspectRatio(draft.size.width / draft.size.height, contentMode: .fit)
                        .frame(width: 108, height: 142)
                        .shadow(color: .black.opacity(0.16), radius: 4, y: 2)
                        VStack(alignment: .leading, spacing: 8) {
                            Text(draft.note.pattern.rawValue).font(.title3.bold())
                            Text(draft.note.stock.label).font(.subheadline)
                            Text("\(decimal(draft.size.width, 1)) × \(decimal(draft.size.height, 1)) mm")
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity).padding(.vertical, 8)
                    if isNew {
                        TextField("笔记名称（可选）", text: $draft.title)
                            .accessibilityIdentifier("notebookTitle")
                    }
                    Stepper("共 \(draft.count) 页", value: $draft.count, in: 1...100)
                        .accessibilityIdentifier("notebookCount")
                } footer: {
                    if !isNew { Text("插入到第 \(studio.index + 1) 页之后，沿用文稿的留白和裁切。可撤销。") }
                }
                Section {
                    Picker("纸样", selection: $draft.note.pattern) {
                        ForEach(MobilePattern.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Picker("纸张", selection: $draft.note.stock) {
                        ForEach(MobileStock.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    if draft.note.pattern != .plain {
                        Stepper("间距 \(decimal(draft.note.gap, 1)) mm", value: $draft.note.gap, in: 3...16, step: 0.5)
                    }
                    Picker("尺寸", selection: $draft.format) {
                        ForEach(Notebook.Format.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    Toggle("横向", isOn: $draft.landscape)
                } footer: {
                    Text("这张纸会成为页面底稿。创建后仍可加边栏、手写和复制页面。")
                }
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { studio.panel = nil } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "创建" : "插入") { studio.makeNotebook(draft) }
                        .accessibilityIdentifier("notebookCreate")
                }
            }
        }
    }
}
