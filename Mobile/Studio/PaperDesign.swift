import SwiftUI

// Design presets never contain source URLs, text, images or handwriting.
struct PaperPreset: Identifiable, Codable {
    let id: UUID
    let title: String
    let design: Recipe

    init(_ title: String, _ design: Recipe) {
        self.id = UUID()
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var reusable = design
        // A literal range belongs to a particular document.
        if reusable.scope == .range { reusable.scope = .all }
        reusable.range = ""
        self.design = reusable
    }

    static func read(_ data: Data) -> [PaperPreset] {
        guard let saved = try? JSONDecoder().decode([PaperPreset].self, from: data) else { return [] }
        return saved.filter { !$0.title.isEmpty && (try? $0.design.compile()) != nil }
    }

    func applying(to original: Recipe) -> Recipe {
        var result = design
        if original.scope == .range {
            result.scope = .range
            result.range = original.range
        }
        return result
    }
}

struct PaperPresetMenu: View {
    @AppStorage("paperPresets.v1") private var saved = Data()
    @ObservedObject var studio: MobileStudio
    @State private var naming = false
    @State private var title = ""
    @State private var deleting: PaperPreset?
    private var items: [PaperPreset] { PaperPreset.read(saved) }
    private var trimmed: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Menu {
            Button {
                title = ""
                naming = true
            } label: {
                Label("保存当前设计", systemImage: "bookmark")
            }
            if !items.isEmpty {
                Section("应用设计") {
                    ForEach(items) { item in
                        Button(item.title) { studio.setRecipe(item.applying(to: studio.recipe)) }
                            .disabled(studio.hasInk)
                    }
                }
                Menu {
                    ForEach(items) { item in
                        Button(item.title, role: .destructive) { deleting = item }
                    }
                } label: {
                    Label("删除预设", systemImage: "trash")
                }
            }
        } label: {
            Label("预设", systemImage: "bookmark").font(.subheadline).frame(minHeight: 44)
        }
        .alert("保存当前设计", isPresented: $naming) {
            TextField("预设名称", text: $title)
            Button("取消", role: .cancel) {}
            Button("保存") {
                store([PaperPreset(trimmed, studio.recipe)] + items)
            }.disabled(trimmed.isEmpty || trimmed.count > 32 || items.contains { $0.title == trimmed })
        } message: {
            Text("请用 1–32 个字符为预设取一个新名称。保存尺寸、边距和纸样，指定页码只留在当前文稿。")
        }
        .alert("删除设计预设？", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting
        ) { item in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { store(items.filter { $0.id != item.id }) }
        } message: { Text($0.title) }
    }

    private func store(_ list: [PaperPreset]) {
        do { saved = try JSONEncoder().encode(list) }
        catch { studio.error = "预设保存失败。" + error.localizedDescription }
    }
}

enum SheetFormat: String, CaseIterable {
    case a3 = "A3", a4 = "A4", a5 = "A5", b5 = "B5", letter = "Letter"
    var dimensions: Paper {
        switch self {
        case .a3: return Paper(width: "297", height: "420")
        case .a4: return Paper()
        case .a5: return Paper(width: "148", height: "210")
        case .b5: return Paper(width: "176", height: "250")
        case .letter: return Paper(width: "215.9", height: "279.4")
        }
    }
}

extension Recipe {
    // Only switch representation. Match the current page, then let the other
    // pages use their own rotated crop bounds for fractional margins.
    mutating func setProportional(_ enabled: Bool, pageSize: CGSize) {
        guard relative != enabled else { return }
        for i in edges.indices {
            let mm = (i.isMultiple(of: 2) ? pageSize.width : pageSize.height) * 25.4 / 72
            guard mm > 0, let value = Self.parse(edges[i]) else { return }
            edges[i] = decimal(enabled ? value / mm : value * mm, enabled ? 8 : 3)
        }
        relative = enabled
    }

    func withTarget(_ target: Paper?) -> Recipe {
        var copy = self
        copy.paper = target
        return copy
    }
}

struct TargetPaperView: View {
    @ObservedObject var studio: MobileStudio
    @State private var draft: Paper
    @Environment(\.dismiss) private var dismiss

    init(studio: MobileStudio) {
        self.studio = studio
        _draft = State(initialValue: studio.recipe.paper ?? Paper())
    }

    private var normalized: Paper? {
        guard let w = Recipe.parse(draft.width), let h = Recipe.parse(draft.height),
              min(w, h) >= 0.01, max(w, h) <= 5080 else { return nil }
        return Paper(width: decimal(w), height: decimal(h))
    }

    private var cropping: Int {
        guard let target = normalized, let rule = try? studio.recipe.withTarget(target).compile(),
              let size = rule.paper else { return 0 }
        return studio.pages.enumerated().reduce(0) { count, item in
            guard rule.matches(item.offset + 1), let source = try? MobileEngine.size(
                item.element, recipe: Recipe(), index: item.offset) else { return count }
            // An A4 source is often rounded to a fraction of a PDF point.
            return count + ((source.width * 25.4 / 72 > size.width + 0.01 ||
                            source.height * 25.4 / 72 > size.height + 0.01) ? 1 : 0)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(SheetFormat.allCases, id: \.self) { format in
                        let page = format.dimensions
                        Button {
                            draft = page
                        } label: {
                            HStack {
                                Text(format.rawValue)
                                Spacer()
                                Text("\(page.width) × \(page.height) mm").foregroundStyle(.secondary)
                                if normalized == page { Image(systemName: "checkmark") }
                            }
                        }.accessibilityLabel(format.rawValue)
                    }
                } header: { Text("成品尺寸") }
                Section {
                    HStack {
                        Text("宽度")
                        TextField("宽度", text: $draft.width)
                            .multilineTextAlignment(.trailing).keyboardType(.decimalPad)
                        Text("mm").foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("高度")
                        TextField("高度", text: $draft.height)
                            .multilineTextAlignment(.trailing).keyboardType(.decimalPad)
                        Text("mm").foregroundStyle(.secondary)
                    }
                    Button {
                        draft = Paper(width: draft.height, height: draft.width)
                    } label: { Label("交换宽高", systemImage: "arrow.triangle.2.circlepath") }
                } header: { Text("自定义") } footer: {
                    Text("原稿居中，不缩放。沿用当前的页面范围，暂停使用四边调整和镜像。")
                }
                if normalized == nil {
                    Text("宽高范围为 0.01 到 5080 毫米。").foregroundStyle(.red)
                } else if cropping > 0 {
                    Label("这会裁切 \(cropping) 页，靠近边缘的内容可能被隐藏。", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                if studio.recipe.paper != nil {
                    Button("恢复四边调整") {
                        dismiss()
                        studio.setRecipe(studio.recipe.withTarget(nil))
                    }
                }
            }
            .navigationTitle("统一尺寸").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") {
                        guard let normalized else { return }
                        dismiss()
                        studio.setRecipe(studio.recipe.withTarget(normalized))
                    }.disabled(normalized == nil)
                }
            }
        }
    }
}
