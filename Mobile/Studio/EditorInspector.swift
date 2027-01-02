import SwiftUI

struct EditorInspector: View {
    @ObservedObject var studio: MobileStudio
    let compact: Bool
    let close: () -> Void
    @State private var tab = 0
    @State private var palette: PaletteTab?
    @State private var chooseSize = false
    @State private var initialSide: Int?
    private enum PaletteTab: Int, Identifiable {
        case pattern, stock, settings
        var id: Int { rawValue }
    }
    private var unit: String { design.relative ? "%" : "mm" }
    @State private var editing = false
    @State private var fieldIndex = 0
    @State private var fieldText = ""
    @State private var showRange = false
    @State private var rangeText = ""
    private let labels = ["左侧", "上方", "右侧", "下方"]
    private let symbols = ["arrow.left", "arrow.up", "arrow.right", "arrow.down"]
    private var design: Recipe { studio.recipe }
    private var note: NotePaper { design.note ?? NotePaper() }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("页面设计").font(.headline)
                Spacer()
                PaperPresetMenu(studio: studio)
                Button(action: close) {
                    if compact {
                        Text("完成").fontWeight(.medium).frame(minHeight: 44)
                    } else {
                        Image(systemName: "sidebar.right").frame(width: 44, height: 44)
                    }
                }
                .accessibilityLabel(compact ? "完成" : "收起设计面板")
            }
            .padding(.leading, 16).padding(.trailing, compact ? 16 : 3).padding(.top, compact ? 10 : 0)
            if compact {
                Picker("设计选项", selection: $tab) {
                    Text("边距").tag(0)
                    Text("笔记纸").tag(1)
                    Text("应用范围").tag(2)
                }
                .pickerStyle(.segmented).padding(.horizontal, 16).padding(.bottom, 10)
                previewSummary
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !compact || tab == 0 { margins }
                    if !compact { Divider() }
                    if !compact || tab == 1 { paper }
                    if !compact { Divider() }
                    if !compact || tab == 2 { pageScope }
                    if studio.hasInk {
                        Label("文稿有手写标记。请先在手写工具中清空相关页面的笔迹，再调整纸面尺寸。", systemImage: "pencil.tip")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(tab)
        }
        .sheet(item: $palette, onDismiss: { initialSide = nil }) { page in
            PaperPalette(studio: studio, initialTab: page.rawValue, initialSide: initialSide)
        }
        .sheet(isPresented: $chooseSize) { TargetPaperView(studio: studio) }
        .alert("调整\(labels[fieldIndex])边距", isPresented: $editing) {
            TextField(unit, text: $fieldText).keyboardType(.numbersAndPunctuation)
            Button("取消", role: .cancel) {}
            Button("应用") {
                if let value = Recipe.parse(fieldText) { setEdge(fieldIndex, value) }
            }.disabled(!validMeasurement)
        } message: {
            Text(design.relative ? "左右相对宽度，上下相对高度。30 表示增加 30%。" : "单位为毫米。正数留白，负数裁切。")
        }
        .alert("应用到指定页面", isPresented: $showRange) {
            TextField("例如 1, 3-5", text: $rangeText).keyboardType(.numbersAndPunctuation)
            Button("取消", role: .cancel) {}
            Button("应用") {
                change {
                    $0.scope = .range
                    $0.range = rangeText
                }
            }.disabled(!validRange)
        } message: {
            Text("输入第 1 至 \(studio.pages.count) 页内的页码，多个页段用逗号分隔。")
        }
    }

    private var validMeasurement: Bool {
        guard !fieldText.isEmpty, let value = Recipe.parse(fieldText) else { return false }
        return design.relative ? (-100...500).contains(value) : (-500...500).contains(value)
    }

    private var validRange: Bool {
        guard let rule = try? Recipe(scope: .range, range: rangeText).compile() else { return false }
        return rule.selection.allSatisfy { $0.upperBound <= studio.pages.count }
    }

    @ViewBuilder private var previewSummary: some View {
        if let page = studio.current, let size = try? MobileEngine.size(page, recipe: design, index: studio.index)
        {
            HStack(spacing: 14) {
                EditorPreview(page: page, index: studio.index, recipe: design, pixels: 320)
                    .frame(width: 78, height: 66)
                VStack(alignment: .leading, spacing: 4) {
                    Text("第 \(studio.index + 1) 页 · 成品").font(.caption).foregroundStyle(.secondary)
                    Text("\(decimal(size.width * 25.4 / 72, 1)) × \(decimal(size.height * 25.4 / 72, 1)) mm")
                        .font(.subheadline.monospacedDigit().weight(.medium))
                }
                Spacer()
                Button {
                    studio.undo()
                } label: {
                    Image(systemName: "arrow.uturn.backward").frame(width: 44, height: 44)
                }
                .disabled(!studio.canUndo).accessibilityLabel("撤销")
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(Color(uiColor: .secondarySystemBackground))
        }
    }

    private func change(_ edit: (inout Recipe) -> Void) {
        var recipe = design
        edit(&recipe)
        if recipe != design { studio.setRecipe(recipe) }
    }

    private func changeNote(_ edit: (inout NotePaper) -> Void) {
        var value = note
        edit(&value)
        change { $0.note = value }
    }

    private func setEdge(_ side: Int, _ value: Double) {
        change { $0.edges[side] = $0.relative ? decimal(value / 100, 6) : decimal(value) }
    }

    private func displayedEdge(_ side: Int) -> Double {
        (Recipe.parse(design.edges[side]) ?? 0) * (design.relative ? 100 : 1)
    }

    private func proportional(_ enabled: Bool) {
        guard let page = studio.current, let size = try? MobileEngine.size(
            page, recipe: Recipe(), index: studio.index) else { return }
        change { $0.setProportional(enabled, pageSize: size) }
    }

    private var margins: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let target = design.paper {
                Button {
                    chooseSize = true
                } label: {
                    LabeledContent("统一尺寸") {
                        Text("\(target.width) × \(target.height) mm")
                    }
                }
                Text("原稿居中，过大的页面将裁切。").font(.footnote).foregroundStyle(.secondary)
                Button("恢复四边调整") { change { $0.paper = nil } }
            } else {
                edgeControls
                Button { chooseSize = true } label: {
                    Label("统一成品尺寸", systemImage: "rectangle.expand.vertical")
                        .font(.subheadline).frame(minHeight: 36)
                }
            }
        }.disabled(studio.hasInk)
    }

    private var edgeControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("四边调整 · \(unit)").font(.subheadline.weight(.semibold))
                Spacer()
                Button("归零") { change { $0.edges = ["0", "0", "0", "0"] } }.font(.subheadline)
            }
            HStack(spacing: 8) {
                if design.relative {
                    preset("右侧 +30%", [0, 0, 30, 0])
                    preset("下方 +15%", [0, 0, 0, 15])
                    preset("四边 +5%", [5, 5, 5, 5])
                } else {
                    preset("右侧 +60", [0, 0, 60, 0])
                    preset("下方 +40", [0, 0, 0, 40])
                    preset("四边 +10", [10, 10, 10, 10])
                }
            }
            ForEach(0..<4, id: \.self) { i in
                HStack(spacing: 5) {
                    Image(systemName: symbols[i]).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(labels[i]).font(.subheadline)
                    Spacer(minLength: 0)
                    Button {
                        fieldIndex = i
                        fieldText = decimal(displayedEdge(i))
                        editing = true
                    } label: {
                        Text(decimal(displayedEdge(i))).font(.body.monospacedDigit().weight(.medium)).lineLimit(1)
                            .minimumScaleFactor(0.65).frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("\(labels[i])边距 \(decimal(displayedEdge(i))) \(unit)，点按修改")
                    Stepper(
                        "\(labels[i])边距",
                        value: Binding(
                            get: { displayedEdge(i) },
                            set: { setEdge(i, $0) }), in: (design.relative ? -100 : -500)...500, step: 1
                    ).labelsHidden()
                }
            }
            Text("点按数值精确输入，负数向内裁切。").font(.footnote).foregroundStyle(.secondary)
            Toggle("按原页比例调整", isOn: Binding(get: { design.relative }, set: proportional))
                .font(.subheadline)
            Toggle(
                "偶数页左右镜像", isOn: Binding(get: { design.mirror }, set: { value in change { $0.mirror = value } })
            )
            .font(.subheadline)
        }
        .disabled(studio.hasInk)
    }

    private func preset(_ name: String, _ edges: [Int]) -> some View {
        Button {
            change { recipe in
                recipe.edges = edges.map { recipe.relative ? decimal(Double($0) / 100, 6) : String($0) }
            }
        } label: {
            Text(name).font(.footnote.weight(.medium)).lineLimit(1).minimumScaleFactor(0.72)
                .frame(maxWidth: .infinity, minHeight: 38)
                .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
        }
    }

    private var paper: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("笔记纸").font(.subheadline.weight(.semibold))
                Spacer()
                Button("编辑纸样") { palette = .pattern }.font(.subheadline)
            }
            if note.divided, let zones = note.zones {
                HStack(spacing: 6) {
                    ForEach(0..<4, id: \.self) { i in
                        Button { initialSide = i; palette = .pattern } label: {
                            VStack(spacing: 4) {
                                PaperSample(note: zones[i]).frame(height: 43)
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(.secondary.opacity(0.23)))
                                Text(labels[i]).font(.caption)
                            }
                        }
                    }
                }
            } else {
                HStack(spacing: 10) {
                    Button { palette = .pattern } label: {
                        PaperSample(note: note).frame(width: 73, height: 73)
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.secondary.opacity(0.23)))
                    }.accessibilityLabel("选择纸样")
                    VStack(alignment: .leading, spacing: 0) {
                        Button { palette = .pattern } label: {
                            LabeledContent("纸样") { Text(note.pattern.rawValue) }
                                .frame(minHeight: 38).contentShape(Rectangle())
                        }
                        Button { palette = .stock } label: {
                            LabeledContent("材质") { Text(note.stock.label) }
                                .frame(minHeight: 38).contentShape(Rectangle())
                        }
                    }.font(.subheadline)
                }
                if note.pattern != .plain {
                    Stepper(
                        "间距  \(decimal(note.gap, 1)) mm",
                        value: Binding(
                            get: { note.gap }, set: { value in changeNote { $0.gap = value } }), in: 2...18, step: 0.5
                    ).font(.subheadline.monospacedDigit())
                }
            }
            Button { palette = .settings } label: {
                Label("颜色、参数与分区", systemImage: "slider.horizontal.3")
                    .frame(minHeight: 35).font(.subheadline)
            }
            Text("纸样只绘制在新增的留白区。").font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var pageScope: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("应用范围").font(.subheadline.weight(.semibold))
            ForEach(Scope.allCases, id: \.self) { scope in
                Button {
                    if scope == .range {
                        rangeText = design.range
                        showRange = true
                    } else {
                        change { $0.scope = scope }
                    }
                } label: {
                    HStack {
                        Image(systemName: design.scope == scope ? "checkmark.circle.fill" : "circle")
                        Text(scope.rawValue).foregroundStyle(.primary)
                        Spacer()
                        if scope == .range {
                            Text(design.range).lineLimit(1).foregroundStyle(.secondary)
                            Image(systemName: "chevron.right")
                        }
                    }
                    .font(.subheadline).frame(minHeight: 36).contentShape(Rectangle())
                }
                .accessibilityAddTraits(design.scope == scope ? .isSelected : [])
            }
        }.disabled(studio.hasInk)
    }
}
