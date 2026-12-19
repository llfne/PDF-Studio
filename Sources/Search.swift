import SwiftUI

struct SearchPanel: View {
    @ObservedObject var model: Studio
    let file: Source
    @State private var query = ""
    @State private var results = [SearchHit]()
    @State private var index = 0
    @State private var message = ""
    @State private var list = false
    @FocusState private var focus: Bool
    func show(_ i: Int) {
        guard !results.isEmpty else { return }
        index = (i + results.count) % results.count
        model.go(results[index].id)
    }
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
            TextField("搜索当前文稿", text: $query).focused($focus).onSubmit { show(index + 1) }
            if results.isEmpty {
                Text(message).lineLimit(1).help(message).foregroundStyle(.secondary)
            } else {
                Button("\(index+1) / \(results.count) 页") { list.toggle() }
                    .popover(isPresented: $list) {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 12) {
                                ForEach(Array(results.enumerated()), id: \.element.id) { i, item in
                                    Button {
                                        show(i)
                                        list = false
                                    } label: {
                                        VStack(alignment: .leading) {
                                            Text("第 \(item.id+1) 页 · \(item.count) 处").fontWeight(.semibold)
                                            Text(item.excerpt).foregroundStyle(.secondary).lineLimit(2)
                                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                }
                            }.padding()
                        }.frame(width: 340, height: 320)
                    }
                Button {
                    show(index - 1)
                } label: {
                    Image(systemName: "chevron.up")
                }
                Button {
                    show(index + 1)
                } label: {
                    Image(systemName: "chevron.down")
                }
            }
            Button("完成") { model.searching = false }.keyboardShortcut(.cancelAction)
        }.padding(.horizontal, 14).padding(.vertical, 8).onAppear { focus = true }
            .task(id: query) {
                results = []
                message = ""
                index = 0
                let input = query.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !input.isEmpty else { return }
                message = "正在查找…"
                do {
                    try await Task.sleep(nanoseconds: 250_000_000)
                    let source = file
                    let worker = Task.detached { try source.search(input) }
                    let hits = try await withTaskCancellationHandler(
                        operation: { try await worker.value }, onCancel: { worker.cancel() })
                    try Task.checkCancellation()
                    results = hits
                    if hits.isEmpty { message = "无结果，扫描件可先 OCR" } else { show(0) }
                } catch { if !Task.isCancelled { message = error.localizedDescription } }
            }
    }
}
