import SwiftUI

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
    private var rows: [(offset: Int, element: MobilePage)] {
        studio.pages.enumerated().filter { term.isEmpty || hits[$0.element.id] != nil }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索文稿文字", text: $query).focused($focus)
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
                if !term.isEmpty && hits.isEmpty {
                    Spacer()
                    if loading {
                        ProgressView("正在搜索…")
                    } else {
                        Text("未找到文字。扫描页可在「更多」中识别文字。").font(.callout).foregroundStyle(.secondary).padding()
                    }
                    Spacer()
                } else {
                    List {
                        ForEach(rows, id: \.element.id) { index, page in
                            HStack {
                                Button {
                                    choose(page)
                                } label: {
                                    HStack(spacing: 12) {
                                        EditorPreview(page: page, index: index, recipe: studio.recipe, pixels: 190)
                                            .frame(width: 60, height: 72)
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text("第 \(index + 1) 页").font(.body.weight(.medium))
                                            Text(page.name + " · 原页 \(page.number)").lineLimit(1)
                                                .font(.caption).foregroundStyle(.secondary)
                                            if !term.isEmpty, let excerpt = hits[page.id] {
                                                Text(excerpt).font(.caption).lineLimit(3)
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
                                if !selecting { more(page) }
                            }
                            .moveDisabled(selecting || !term.isEmpty)
                        }
                        .onMove { from, to in studio.move(from: from, to: to) }
                    }
                    .listStyle(.plain)
                    .scrollDismissesKeyboard(.immediately)
                }
                if selecting {
                    Divider()
                    HStack {
                        Button(selection.count == studio.pages.count ? "取消全选" : "全选") {
                            selection = selection.count == studio.pages.count ? [] : Set(studio.pages.map(\.id))
                        }
                        Spacer()
                        Button("导出 \(selection.count) 页") { close(indices) }
                            .buttonStyle(.borderedProminent).disabled(selection.isEmpty)
                    }
                    .padding()
                }
            }
            .navigationTitle(selecting ? "选择导出的页面" : "页面整理")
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
                    let result = try await Self.search(studio.pages, term)
                    try Task.checkCancellation()
                    hits = result
                    loading = false
                } catch {}
            }
            .confirmationDialog(
                "删除此页？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                titleVisibility: .visible, presenting: removing
            ) { id in
                Button("删除", role: .destructive) {
                    if let i = studio.pages.firstIndex(where: { $0.id == id }) { studio.remove(i) }
                }
            }
        }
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

    private nonisolated static func search(_ pages: [MobilePage], _ term: String) async throws -> [UUID: String] {
        var results = [UUID: String]()
        for page in pages {
            try Task.checkCancellation()
            autoreleasepool {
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
