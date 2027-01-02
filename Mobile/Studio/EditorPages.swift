import SwiftUI

// Keep the identity and the document index without building a second array
// of all pages each time a thumbnail is selected.
struct IndexedPages: RandomAccessCollection {
    typealias Element = (offset: Int, element: MobilePage)
    private let pages: [MobilePage]
    private let matches: [Int]?
    init(_ pages: [MobilePage], matching hits: [UUID: String]? = nil) {
        self.pages = pages
        matches = hits.map { results in pages.indices.filter { results[pages[$0].id] != nil } }
    }
    var startIndex: Int { 0 }
    var endIndex: Int { matches?.count ?? pages.count }
    subscript(_ i: Int) -> Element {
        let offset = matches?[i] ?? i
        return (offset, pages[offset])
    }
}

struct EditorPageList: View {
    @ObservedObject var studio: MobileStudio
    let selecting: Bool
    let searching: Bool
    let close: ([Int]?) -> Void

    @State private var selection = Set<UUID>()
    @State private var query = ""
    @State private var hits = [UUID: String]()
    @State private var loading = false
    @State private var removing: UUID?
    @FocusState private var focus: Bool

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var indices: [Int] { studio.pages.indices.filter { selection.contains(studio.pages[$0].id) } }
    private var rows: IndexedPages { IndexedPages(studio.pages, matching: term.isEmpty ? nil : hits) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索文稿文字或书签", text: $query).focused($focus)
                        .accessibilityIdentifier("pageSearch")
                        .autocorrectionDisabled().submitLabel(.search).onSubmit { focus = false }
                    if loading { ProgressView() }
                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                        .accessibilityLabel("清除搜索")
                    }
                }
                .padding(11).background(
                    Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 11)
                )
                .padding(.horizontal).padding(.bottom, 8)
                if term.isEmpty && !selecting {
                    Text("长按页面拖动排序，轻点页面跳转。")
                        .font(.footnote).foregroundStyle(.secondary).frame(
                            maxWidth: .infinity, alignment: .leading
                        ).padding(.horizontal)
                }
                if !term.isEmpty && !hits.isEmpty {
                    Text("找到 \(rows.count) 页").font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal)
                }
                if !term.isEmpty && hits.isEmpty {
                    Spacer()
                    if loading {
                        ProgressView("正在搜索…")
                    } else {
                        Text("未找到匹配。扫描件可在「工具」中添加 OCR 文字层，再继续编辑。").font(.callout).foregroundStyle(.secondary)
                            .padding()
                    }
                    Spacer()
                } else {
                    ScrollViewReader { proxy in
                        List {
                            ForEach(rows, id: \.element.id) { index, page in
                                HStack {
                                    Button {
                                        choose(page)
                                    } label: {
                                        HStack(spacing: 12) {
                                            EditorPreview(
                                                page: page, index: index, recipe: studio.recipe, pixels: 190
                                            )
                                            .frame(width: 60, height: 72)
                                            VStack(alignment: .leading, spacing: 5) {
                                                Text("第 \(index + 1) 页").font(.body.weight(.medium))
                                                Text(page.name + " · 原页 \(page.number)").lineLimit(1)
                                                    .font(.caption).foregroundStyle(.secondary)
                                                if !term.isEmpty, let excerpt = hits[page.id] {
                                                    highlighted(excerpt).font(.caption).lineLimit(3)
                                                } else if let bookmark = page.bookmark {
                                                    Label(bookmark, systemImage: "bookmark.fill")
                                                        .font(.caption).lineLimit(1).foregroundStyle(.secondary)
                                                }
                                            }
                                            Spacer(minLength: 4)
                                            if selecting {
                                                Image(
                                                    systemName: selection.contains(page.id)
                                                        ? "checkmark.circle.fill" : "circle"
                                                )
                                                .foregroundStyle(Color.accentColor)
                                            } else if studio.index == index {
                                                Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                                            }
                                        }.contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("pageRow\(index + 1)")
                                    .accessibilityAddTraits(
                                        (selecting ? selection.contains(page.id) : index == studio.index)
                                            ? .isSelected : [])
                                    if !selecting { more(page) }
                                }
                                .moveDisabled(selecting || !term.isEmpty)
                            }
                            .onMove { from, to in studio.move(from: from, to: to) }
                        }
                        .listStyle(.plain)
                        .scrollDismissesKeyboard(.immediately)
                        .onAppear {
                            if term.isEmpty, let id = studio.current?.id { proxy.scrollTo(id, anchor: .center) }
                        }
                    }
                }
                if selecting {
                    Divider()
                    HStack {
                        selectAllButton
                        Spacer()
                        Button("导出 \(selection.count) 页") { close(indices) }
                            .buttonStyle(.borderedProminent).disabled(selection.isEmpty)
                    }
                    .padding()
                }
            }
            .navigationTitle(selecting ? "选择导出的页面" : searching ? "搜索文稿" : "页面整理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(selecting ? "取消" : "完成") { close(nil) } }
                if !selecting {
                    ToolbarItem(placement: .navigationBarLeading) {
                        EditButton().disabled(!term.isEmpty).environment(\.locale, Locale(identifier: "zh-Hans"))
                    }
                }
            }
            .onAppear { focus = searching }
            .task(id: term) {
                hits.removeAll()
                loading = !term.isEmpty
                guard loading else { return }
                do {
                    try await Task.sleep(nanoseconds: 220_000_000)
                    let pages = studio.pages
                    let text = term
                    // Return early matches without blocking scrolling while a large
                    // document is still being searched. Cancellation follows typing.
                    for first in stride(from: 0, to: pages.count, by: 24) {
                        let slice = pages[first..<min(pages.count, first + 24)]
                        let result = try await Self.search(slice, text)
                        try Task.checkCancellation()
                        hits.merge(result) { _, new in new }
                    }
                    loading = false
                } catch {}
            }
            .confirmationDialog(
                "删除此页？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                titleVisibility: .visible, presenting: removing
            ) { id in
                Button("删除", role: .destructive) {
                    if let i = studio.pages.firstIndex(where: { $0.id == id }) {
                        studio.remove(i)
                        if !studio.pages.contains(where: { $0.id == id }) { hits.removeValue(forKey: id) }
                    }
                }
            }
        }
    }

    private var selectAllButton: some View {
        let visible = Set(rows.map(\.element.id))
        let selected = !visible.isEmpty && visible.isSubset(of: selection)
        let title = term.isEmpty ? (selected ? "取消全选" : "全选") : (selected ? "取消选中匹配页" : "选中匹配页")
        return Button(title) {
            if selected { selection.subtract(visible) } else { selection.formUnion(visible) }
        }.disabled(visible.isEmpty || loading)
    }

    private func highlighted(_ snippet: String) -> Text {
        var styled = AttributedString(snippet)
        if let range = styled.range(of: term, options: [.caseInsensitive, .widthInsensitive]) {
            styled[range].foregroundColor = .accentColor
            styled[range].inlinePresentationIntent = .stronglyEmphasized
        }
        return Text(styled)
    }

    private func choose(_ page: MobilePage) {
        if selecting {
            if !selection.insert(page.id).inserted { selection.remove(page.id) }
        } else if let index = studio.pages.firstIndex(where: { $0.id == page.id }) {
            studio.index = index
            close(nil)
        }
    }

    private func more(_ page: MobilePage) -> some View {
        Menu {
            Button {
                if let i = studio.pages.firstIndex(where: { $0.id == page.id }) { studio.rotate(i) }
            } label: {
                Label("旋转 90°", systemImage: "rotate.right")
            }.disabled(page.ink != nil)
            Button {
                if let i = studio.pages.firstIndex(where: { $0.id == page.id }) {
                    studio.duplicate(i)
                    query = ""
                }
            } label: {
                Label("复制页面", systemImage: "doc.on.doc")
            }
            Button(role: .destructive) {
                removing = page.id
            } label: {
                Label("删除页面", systemImage: "trash")
            }
            .disabled(studio.pages.count < 2)
        } label: {
            Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
        }
        .accessibilityLabel("页面操作")
    }

    nonisolated static func search(_ pages: ArraySlice<MobilePage>, _ term: String) async throws -> [UUID: String]
    {
        var results = [UUID: String]()
        for page in pages {
            try Task.checkCancellation()
            autoreleasepool {
                if let label = page.bookmark,
                    label.range(of: term, options: [.caseInsensitive, .widthInsensitive]) != nil
                {
                    results[page.id] = "书签 · " + label
                    return
                }
                let text = page.text
                guard let match = text.range(of: term, options: [.caseInsensitive, .widthInsensitive]) else {
                    return
                }
                let start =
                    text.index(match.lowerBound, offsetBy: -15, limitedBy: text.startIndex) ?? text.startIndex
                results[page.id] = String(text[start...].prefix(64)).replacingOccurrences(of: "\n", with: " ")
            }
        }
        return results
    }
}
