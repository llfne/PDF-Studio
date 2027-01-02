import SwiftUI

struct BookmarksView: View {
    @ObservedObject var studio: MobileStudio
    @State private var title = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper("第 \(studio.index + 1) 页", value: $studio.index, in: 0...max(0,studio.pages.count-1))
                    TextField("章节名称", text: $title).accessibilityIdentifier("bookmarkName")
                    Button("保存书签") {
                        studio.setBookmark(studio.index, title: title)
                        title = studio.current?.bookmark ?? ""
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || title == studio.current?.bookmark)
                    .accessibilityIdentifier("bookmarkSave")
                } footer: {
                    Text("每页保留一个书签，最多 160 个字符。点目录跳转，向左轻扫删除。导出时可以按书签拆章。")
                }
                Section("目录") {
                    ForEach(studio.pages.indices, id: \.self) { i in
                        if let label = studio.pages[i].bookmark {
                            Button {
                                studio.index = i
                                studio.panel = nil
                            } label: {
                                HStack {
                                    Text(label).foregroundStyle(.primary)
                                    Spacer()
                                    Text("第 \(i+1) 页").font(.footnote)
                                }
                            }.swipeActions {
                                Button("删除", role: .destructive) {
                                    studio.setBookmark(i, title: "")
                                    if studio.index == i { title = "" }
                                }
                            }
                        }
                    }
                    if !studio.pages.contains(where: { $0.bookmark != nil }) {
                        Text("还没有书签").foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("书签目录").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { studio.panel = nil } }
            .onAppear { title = studio.current?.bookmark ?? "" }
            .onChange(of: studio.index) { _ in title = studio.current?.bookmark ?? "" }
        }
    }
}

struct DeliveryView: View {
    private struct ResultFile: Identifiable { let id: URL }
    @ObservedObject var studio: MobileStudio
    @State private var options = Delivery()
    @State private var result: ResultFile?
    @State private var work: Task<URL, Error>?
    @State private var progress = 0.0
    private var busy: Bool { work != nil }
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("文件名", text: $options.filename).accessibilityIdentifier("deliveryName")
                    Picker("方式", selection: $options.mode) {
                        ForEach(Delivery.Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.accessibilityIdentifier("deliveryMode")
                    if options.mode == .every {
                        Stepper("每份 \(options.interval) 页", value: $options.interval, in: 1...max(1,studio.pages.count))
                    }
                    if let groups = try? options.groups(studio.pages) {
                        Text(options.mode == .one ? "共 \(studio.pages.count) 页" : "共 \(groups.count) 份，打包为 ZIP")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("请先在「更多 → 书签目录」给第二页或之后的页面添加书签。").foregroundStyle(.orange)
                    }
                } footer: {
                    if options.mode == .images {
                        Text("每页生成一张 PNG，长边最多 2400 像素。图片和压缩包均不加密。")
                    } else if options.mode == .files {
                        Text("同一来源的页面按当前顺序归入一份 PDF。")
                    }
                }
                if options.mode != .images {
                    Section {
                        Toggle("加密 PDF", isOn: $options.lock).accessibilityIdentifier("deliveryLock")
                        if options.lock {
                            SecureField("打开密码", text: $options.password).textContentType(.password)
                            SecureField("权限密码（与打开密码不同）", text: $options.owner).textContentType(.password)
                            Toggle("允许打印", isOn: $options.printing)
                            Toggle("允许复制", isOn: $options.copying)
                            Toggle("允许编辑", isOn: $options.editing)
                        }
                    } footer: {
                        Text("仅导出的 PDF 使用 AES-256 加密。本机项目、ZIP 和文件名不加密。权限限制取决于阅读器。请自行保管密码，应用不保存密码。")
                    }
                    Section("文稿信息（可选）") {
                        TextField("标题", text: $options.title)
                        TextField("作者", text: $options.author)
                        TextField("主题", text: $options.subject)
                        TextField("关键词", text: $options.keywords)
                    }
                }
            }
            .disabled(busy)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("导出设置").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if busy {
                        Button("取消导出") { work?.cancel() }.accessibilityIdentifier("deliveryCancel")
                    } else {
                        Button("关闭") { studio.panel = nil }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if busy {
                        HStack {
                            ProgressView()
                            Text(progress, format: .percent).monospacedDigit()
                        }
                    }
                    else {
                        Button("生成并分享", action: generate)
                            .disabled((try? options.groups(studio.pages)) == nil)
                            .accessibilityIdentifier("deliveryGenerate")
                    }
                }
            }
            .alert("无法导出", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好") { error = nil }
            } message: { Text(error ?? "") }
        }
        .onAppear { if options.filename.isEmpty { options.filename = studio.projectTitle } }
        .interactiveDismissDisabled(busy)
        .sheet(item: $result) { SharePDF(url: $0.id) }
    }

    private func generate() {
        guard !busy else { return }
        progress = 0
        let pages = studio.pages, recipe = studio.recipe, settings = options
        let task = Task.detached(priority: .userInitiated) {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let marker = try PendingFiles.start(directory)
            defer { PendingFiles.finish(marker) }
            var last = -1
            return try settings.deliver(pages, recipe: recipe, to: directory) { fraction in
                let step = Int(fraction * 100)
                guard step > last else { return }
                last = step
                Task { @MainActor in progress = fraction }
            }
        }
        work = task
        Task {
            defer { work = nil }
            do {
                let file = try await task.value
                if task.isCancelled { FileOutput.discard(file) }
                else { result = ResultFile(id: file) }
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }
}
