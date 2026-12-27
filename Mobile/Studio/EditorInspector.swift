import SwiftUI

struct EditorInspector: View {
    @ObservedObject var studio: MobileStudio
    let compact: Bool
    let close: () -> Void
    @State private var tab = 0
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
        .alert("调整\(labels[fieldIndex])边距", isPresented: $editing) {
            TextField("毫米", text: $fieldText).keyboardType(.numbersAndPunctuation)
            Button("取消", role: .cancel) {}
            Button("应用") {
                if let value = Recipe.parse(fieldText) { setEdge(fieldIndex, value) }
            }.disabled(!validMeasurement)
        } message: {
            Text("单位为毫米。正数留白，负数裁切。")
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
        return (-500...500).contains(value)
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
        change { $0.edges[side] = decimal(value) }
    }

    private var margins: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("四边调整 · mm").font(.subheadline.weight(.semibold))
                Spacer()
                Button("归零") { change { $0.edges = ["0", "0", "0", "0"] } }.font(.subheadline)
            }
            HStack(spacing: 8) {
                preset("右侧 +60", [0, 0, 60, 0])
                preset("下方 +40", [0, 0, 0, 40])
                preset("四边 +10", [10, 10, 10, 10])
            }
            ForEach(0..<4, id: \.self) { i in
                HStack(spacing: 5) {
                    Image(systemName: symbols[i]).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(labels[i]).font(.subheadline)
                    Spacer(minLength: 0)
                    Button {
                        fieldIndex = i
                        fieldText = design.edges[i]
                        editing = true
                    } label: {
                        Text(design.edges[i]).font(.body.monospacedDigit().weight(.medium)).lineLimit(1)
                            .minimumScaleFactor(0.65).frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("\(labels[i])边距 \(design.edges[i]) 毫米，点按修改")
                    Stepper(
                        "\(labels[i])边距",
                        value: Binding(
                            get: { Recipe.parse(design.edges[i]) ?? 0 },
                            set: { setEdge(i, $0) }), in: -500...500, step: 1
                    ).labelsHidden()
                }
            }
            Text("点按数值精确输入，负数向内裁切。").font(.footnote).foregroundStyle(.secondary)
            Toggle(
                "偶数页左右镜像", isOn: Binding(get: { design.mirror }, set: { value in change { $0.mirror = value } })
            )
            .font(.subheadline)
        }
        .disabled(studio.hasInk)
    }

    private func preset(_ name: String, _ edges: [Int]) -> some View {
        Button {
            change { $0.edges = edges.map(String.init) }
        } label: {
            Text(name).font(.footnote.weight(.medium)).lineLimit(1).minimumScaleFactor(0.72)
                .frame(maxWidth: .infinity, minHeight: 38)
                .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
        }
    }

    private var paper: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("笔记纸样").font(.subheadline.weight(.semibold))
            HStack(spacing: 4) {
                ForEach(MobilePattern.allCases, id: \.self) { pattern in
                    let active = note.pattern == pattern
                    Button {
                        changeNote { $0.pattern = pattern }
                    } label: {
                        VStack(spacing: 5) {
                            swatch(pattern)
                                .frame(height: 44)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7)
                                        .stroke(
                                            active ? Color.accentColor : .secondary.opacity(0.24),
                                            lineWidth: active ? 2 : 1))
                            Text(pattern.rawValue).font(.caption).foregroundStyle(
                                active ? Color.accentColor : .primary)
                        }
                    }.accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            if note.pattern != .plain {
                Stepper(
                    "间距   \(decimal(note.gap, 1)) mm",
                    value: Binding(
                        get: { note.gap }, set: { value in changeNote { $0.gap = value } }), in: 2...18, step: 0.5
                )
                .font(.subheadline.monospacedDigit())
            }
            Text("纸张底色").font(.subheadline.weight(.semibold)).padding(.top, 4)
            HStack(spacing: 7) {
                ForEach(MobileStock.allCases, id: \.self) { stock in
                    let active = note.stock == stock
                    Button {
                        changeNote { $0.stock = stock }
                    } label: {
                        VStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 7).fill(color(stock))
                                .frame(height: 36)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7)
                                        .stroke(
                                            active ? Color.accentColor : .secondary.opacity(0.24),
                                            lineWidth: active ? 2 : 1))
                            Text(stock.rawValue).font(.caption).foregroundStyle(
                                active ? Color.accentColor : .primary)
                        }
                    }.accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            Text("纸样只绘制在新增的留白区。").font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func color(_ stock: MobileStock) -> Color {
        Color(
            red: Double(stock.rgb >> 16) / 255, green: Double(stock.rgb >> 8 & 255) / 255,
            blue: Double(stock.rgb & 255) / 255)
    }

    private func swatch(_ pattern: MobilePattern) -> some View {
        Canvas { ctx, size in
            let line = GraphicsContext.Shading.color(Color(red: 0.38, green: 0.5, blue: 0.66).opacity(0.7))
            var path = Path()
            let xs = stride(from: CGFloat(5), to: size.width, by: 8)
            let ys = stride(from: CGFloat(5), to: size.height, by: 8)
            if pattern == .squares || pattern == .lines {
                for y in ys {
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: size.width, y: y))
                }
                if pattern == .squares {
                    for x in xs {
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x, y: size.height))
                    }
                }
            } else if pattern != .plain {
                for y in ys {
                    for x in xs {
                        if pattern == .dots {
                            path.addEllipse(in: CGRect(x: x - 0.8, y: y - 0.8, width: 1.6, height: 1.6))
                        } else {
                            path.move(to: CGPoint(x: x - 2, y: y))
                            path.addLine(to: CGPoint(x: x + 2, y: y))
                            path.move(to: CGPoint(x: x, y: y - 2))
                            path.addLine(to: CGPoint(x: x, y: y + 2))
                        }
                    }
                }
            }
            if pattern == .dots {
                ctx.fill(path, with: line)
            } else {
                ctx.stroke(path, with: line, lineWidth: 0.7)
            }
        }
        .background(color(note.stock)).clipShape(RoundedRectangle(cornerRadius: 7))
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
