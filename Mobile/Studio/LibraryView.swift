import SwiftUI
import VisionKit

struct Library: View {
    @ObservedObject var studio: MobileStudio
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.colorScheme) private var scheme
    @State private var deleting: ProjectRecord?
    @State private var renaming: ProjectRecord?
    @State private var query = ""
    @FocusState private var searching: Bool
    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var matching: [ProjectRecord] {
        term.isEmpty ? studio.projects : studio.projects.filter { $0.title.localizedStandardContains(term) }
    }

    var body: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width >= 740 && textSize <= .xLarge
            ScrollView {
                VStack(alignment: .leading, spacing: wide ? 26 : 18) {
                    if wide || !searching {
                        header
                        introduction(wide: wide)
                            .padding(.bottom, 6)
                    }
                    documents(wide: wide)
                }
                .padding(.horizontal, wide ? 34 : 18)
                .padding(.top, wide ? 26 : 14)
                .padding(.bottom, 32)
                .frame(maxWidth: 1080)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .tint(scheme == .dark ? Color(red: 0.42, green: 0.68, blue: 1) : Color(red: 0.14, green: 0.33, blue: 0.85))
        .sheet(item: $renaming) { item in
            LibraryRename(item: item) { title in
                studio.rename(item, to: title)
                if !term.isEmpty { query = "" }
            }
        }
        .alert("删除本机副本？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { item in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                studio.delete(item)
                if studio.projects.isEmpty { query = "" }
            }
        } message: { item in
            Text("「\(item.title)」的本机副本、书签和笔迹都将删除，无法撤销。原文件和已导出的副本不受影响。")
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("页边屿").font(.largeTitle.bold()).layoutPriority(1)
            if textSize <= .xxLarge {
                Text("MarginIsle").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.top, 8)
            }
            Spacer(minLength: 0)
            Button { studio.panel = .info } label: {
                Image(systemName: "info.circle").font(.title2).frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("关于与帮助")
        }
    }

    private func introduction(wide: Bool) -> some View {
        let layout = wide ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 14))
        let compact = !wide && !studio.projects.isEmpty
        return layout {
            Button { studio.sample() } label: {
                LibrarySample(compact: compact, wide: wide)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("打开示例，山海手记")
            .accessibilityIdentifier("openSample")

            VStack(spacing: 10) {
                let stack = textSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
                Button { studio.files = true } label: {
                    Label("导入文稿", systemImage: "folder.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 51)
                        .padding(.horizontal, 4)
                        .foregroundStyle(.white)
                        .background(Color(red: 0.14, green: 0.33, blue: 0.85), in: RoundedRectangle(cornerRadius: 15))
                }
                .buttonStyle(.plain)
                .keyboardShortcut("o", modifiers: .command)
                stack {
                    source("新建笔记", "square.and.pencil") { studio.panel = .notebook }
                        .keyboardShortcut("n", modifiers: .command)
                    source("照片", "photo.on.rectangle") { studio.photos = true }
                    if VNDocumentCameraViewController.isSupported {
                        source("扫描", "doc.viewfinder") { studio.camera = true }
                    }
                }
                Text("PDF、图片、DOCX 和 PPTX · 本机处理")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .padding(.top, 2)
            }
            .frame(maxWidth: wide ? 310 : .infinity)
        }
    }

    private func source(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 4))
        return Button(action: action) {
            layout {
                Image(systemName: symbol).font(.title3.weight(.medium))
                Text(title).font(.subheadline.weight(.medium))
            }
            .frame(maxWidth: .infinity, minHeight: 66)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        }
        .accessibilityLabel(title)
    }

    @ViewBuilder private func documents(wide: Bool) -> some View {
        let rows = matching
        let title = HStack(spacing: 8) {
            Text("本机文稿").font(.title2.bold())
            if !studio.projects.isEmpty {
                Text("\(rows.count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        if wide {
            HStack {
                title
                Spacer()
                if !studio.projects.isEmpty { search.frame(width: 310) }
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                title
                if !studio.projects.isEmpty { search }
            }
        }
        if studio.projects.isEmpty {
            unavailable("tray", "文稿会自动保存到这里", "新建笔记或导入文件即可开始，原件保持不变。")
        } else if rows.isEmpty {
            unavailable("magnifyingglass", "没有匹配的文稿", "请换个名称试试，或清除搜索查看全部。")
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: wide ? 2 : 1), spacing: 10) {
                ForEach(rows) { item in
                    HStack(spacing: 0) {
                        Button {
                            searching = false
                            studio.open(item)
                        } label: {
                            HStack(spacing: 12) {
                                if !textSize.isAccessibilitySize {
                                    Image(systemName: item.isPinned ? "pin.fill" : "doc.text")
                                        .font(.title3)
                                        .foregroundStyle(.tint)
                                        .frame(width: 40, height: 46)
                                        .background(.tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                                }
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(item.title).font(.headline).lineLimit(2).truncationMode(.middle)
                                    Text("\(item.count) 页  ·  \(item.date.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(item.isPinned ? "已置顶，" : "")\(item.title)，\(item.count) 页")
                        .contextMenu { options(item) }
                        Menu { options(item) } label: {
                            Image(systemName: "ellipsis").frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("文稿选项").accessibilityHint(item.title)
                        .accessibilityIdentifier("libraryOptions-\(item.title)")
                    }
                    .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 12)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                }
            }
        }
    }

    private var search: some View {
        HStack(spacing: 0) {
            Button { searching = true } label: {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary).frame(width: 44, height: 44)
            }
            .accessibilityLabel("搜索文稿")
            .keyboardShortcut("f", modifiers: .command)
            TextField("搜索文稿名称", text: $query)
                .focused($searching)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit { searching = false }
                .accessibilityIdentifier("librarySearch")
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                }.accessibilityLabel("清除搜索")
            }
            if searching {
                Button("完成") { searching = false }
                    .frame(minWidth: 44, minHeight: 44)
                    .padding(.trailing, 6)
            }
        }
        .frame(minHeight: 44)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder private func options(_ item: ProjectRecord) -> some View {
        Button {
            searching = false
            studio.togglePin(item)
        } label: {
            Label(item.isPinned ? "取消置顶" : "置顶", systemImage: item.isPinned ? "pin.slash" : "pin")
        }
        Button {
            searching = false
            renaming = item
        } label: { Label("重命名", systemImage: "pencil") }
        Button(role: .destructive) {
            searching = false
            deleting = item
        } label: { Label("删除本机副本", systemImage: "trash") }
    }

    private func unavailable(_ symbol: String, _ title: String, _ description: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.title).foregroundStyle(.secondary).padding(.bottom, 4)
            Text(title).font(.headline)
            Text(description).font(.footnote).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }
}

private struct LibraryRename: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var title: String
    let save: (String) -> Void

    init(item: ProjectRecord, save: @escaping (String) -> Void) {
        self._title = State(initialValue: item.title)
        self.save = save
    }

    private func confirm() {
        guard let name = ProjectRecord.normalizedTitle(title) else { return }
        dismiss()
        save(name)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField("文稿名称", text: $title).focused($focused)
                            .submitLabel(.done).onSubmit(confirm)
                            .accessibilityIdentifier("libraryName")
                        if !title.isEmpty {
                            Button { title = "" } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 44, height: 44)
                            }.buttonStyle(.plain).accessibilityLabel("清除名称")
                        }
                    }
                } footer: {
                    if ProjectRecord.normalizedTitle(title) == nil {
                        Text("请输入 1–80 个字符，不能包含斜杠、冒号或换行。").foregroundStyle(.red)
                    } else {
                        Text("只修改本机文稿的名称，原文件保持不变。")
                    }
                }
            }
            .navigationTitle("重命名文稿").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: confirm).disabled(ProjectRecord.normalizedTitle(title) == nil)
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.height(240), .large])
    }
}

private struct LibrarySample: View {
    let compact: Bool
    let wide: Bool
    @Environment(\.dynamicTypeSize) private var textSize
    private static let cover = Bundle.main.path(forResource: "stillwater", ofType: "png")
        .flatMap(UIImage.init(contentsOfFile:))

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 9) {
            Text("山海手记").font(compact ? .headline : .title.bold())
            if !compact { Text("给讲义留一栏笔记").font(.subheadline) }
            HStack(spacing: 6) {
                Text("打开示例")
                Image(systemName: "arrow.up.right")
            }
            .font(.subheadline.bold())
            .padding(.top, compact ? 0 : 13)
        }
        .padding(.leading, compact ? 18 : 22)
        .padding(.vertical, compact ? 14 : 24)
        .frame(maxWidth: .infinity, minHeight: compact ? 84 : 178, alignment: .leading)
        .foregroundStyle(.white)
        .background(alignment: .trailing) {
            if textSize <= .xLarge, let cover = Self.cover {
                GeometryReader { box in
                    let width = min(box.size.width * 0.50, box.size.height * 1.14)
                    HStack(spacing: 0) {
                        Image(uiImage: cover).resizable().scaledToFit()
                        Canvas { context, size in
                            var lines = Path()
                            for x in stride(from: 0, through: size.width, by: 6) {
                                lines.move(to: CGPoint(x: x, y: 0))
                                lines.addLine(to: CGPoint(x: x, y: size.height))
                            }
                            for y in stride(from: 0, through: size.height, by: 6) {
                                lines.move(to: CGPoint(x: 0, y: y))
                                lines.addLine(to: CGPoint(x: size.width, y: y))
                            }
                            context.stroke(lines, with: .color(.blue.opacity(0.35)), lineWidth: 0.6)
                        }
                        .frame(width: width * 0.275)
                    }
                    .frame(width: width, height: width * 1.024)
                    .background(Color(red: 1, green: 0.985, blue: 0.94))
                    .shadow(color: .black.opacity(0.16), radius: 8, x: 0, y: 4)
                    .rotationEffect(.degrees(9))
                    .position(x: box.size.width * (compact ? 0.79 : 0.76), y: box.size.height * 0.70)
                    .accessibilityHidden(true)
                }
            }
        }
        .background(LinearGradient(colors: [Color(red: 0.10, green: 0.21, blue: 0.55), Color(red: 0.20, green: 0.47, blue: 0.96)], startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius: compact ? 18 : 22))
    }
}
