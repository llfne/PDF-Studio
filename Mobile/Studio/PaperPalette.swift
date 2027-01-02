import SwiftUI

struct PaperSample: View {
    let note: NotePaper
    var body: some View {
        Canvas { graphics, size in
            graphics.withCGContext { ctx in
                ctx.setFillColor(NotePaper.color(note.background))
                ctx.fill(CGRect(origin: .zero, size: size))
                ctx.scaleBy(x: 2, y: 2)
                try? note.draw(ctx, size: CGSize(width: size.width / 2, height: size.height / 2), original: .null)
            }
        }.clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

struct PaperPalette: View {
    @ObservedObject var studio: MobileStudio
    @Environment(\.dismiss) private var dismiss
    @State private var draft: NotePaper
    @State private var side: Int
    @State private var tab: Int
    private let labels = ["左侧", "上方", "右侧", "下方"]

    init(studio: MobileStudio, initialTab: Int, initialSide: Int? = nil) {
        self.studio = studio
        _draft = State(initialValue: studio.recipe.note ?? NotePaper())
        _tab = State(initialValue: initialTab)
        let widths = studio.recipe.edges.map { Recipe.parse($0) ?? 0 }
        _side = State(initialValue: initialSide ?? widths.firstIndex(where: { $0 > 0 }) ?? 2)
    }

    private var style: NotePaper {
        draft.divided ? draft.zones![side] : draft.single
    }

    private func change(_ update: (inout NotePaper) -> Void) {
        if draft.divided { update(&draft.zones![side]) }
        else { update(&draft) }
    }

    private func value<T>(_ path: WritableKeyPath<NotePaper, T?>, _ fallback: T) -> Binding<T> {
        Binding(get: { style[keyPath: path] ?? fallback }, set: { new in change { $0[keyPath: path] = new } })
    }

    private func color(_ path: WritableKeyPath<NotePaper, Int?>, _ fallback: Int) -> Binding<Color> {
        Binding(
            get: { Color(cgColor: NotePaper.color(style[keyPath: path] ?? fallback)) },
            set: { new in
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, alpha: CGFloat = 1
                guard UIColor(new).getRed(&r, green: &g, blue: &b, alpha: &alpha) else { return }
                func byte(_ c: CGFloat) -> Int { Int((min(1, max(0, c)) * 255).rounded()) }
                let rgb = (byte(r) << 16) | (byte(g) << 8) | byte(b)
                change { $0[keyPath: path] = rgb }
            })
    }

    private var previewDesign: Recipe {
        var recipe = studio.recipe
        recipe.note = draft
        return recipe
    }

    private var selection: Binding<Bool> {
        Binding(get: { draft.divided }, set: { draft.divide($0) })
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    if let page = studio.current {
                        EditorPreview(page: page, index: studio.index, recipe: previewDesign, pixels: 540)
                            .frame(width: 128, height: 108)
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        Text("\(style.pattern.rawValue) · \(style.stock.label)").font(.headline)
                        PaperSample(note: style).frame(height: 50)
                        Text("仅铺在新增留白处").font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.horizontal)
                Toggle("分开设置四边", isOn: selection).font(.subheadline).padding(.horizontal)
                if draft.divided {
                    Picker("当前区域", selection: $side) {
                        ForEach(0..<4, id: \.self) { i in Text(labels[i]).tag(i) }
                    }.pickerStyle(.segmented).padding(.horizontal)
                }
                Picker("纸张设计", selection: $tab) {
                    Text("纸样").tag(0)
                    Text("材质").tag(1)
                    Text("参数").tag(2)
                }.pickerStyle(.segmented).padding(.horizontal)
                ScrollView {
                    VStack(alignment: .leading, spacing: 15) {
                        if tab == 0 { patterns }
                        else if tab == 1 { stocks }
                        else { parameters }
                        if draft.divided {
                            Button("将\(labels[side])的设置用于四边") {
                                draft.zones = Array(repeating: style, count: 4)
                            }
                            Text("上、下两栏覆盖四角。左右栏随纸面定位，镜像时按成品上的实际位置铺设。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }.padding()
                }.id(tab)
            }
            .navigationTitle("笔记纸").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") {
                        var recipe = studio.recipe
                        recipe.note = draft
                        dismiss()
                        studio.setRecipe(recipe)
                    }
                }
            }
        }.presentationDetents([.large])
    }

    private func option(_ label: String, note: NotePaper, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                PaperSample(note: note).frame(height: 49)
                    .overlay(RoundedRectangle(cornerRadius: 8)
                        .stroke(selected ? Color.accentColor : .secondary.opacity(0.25), lineWidth: selected ? 2 : 1))
                Text(label).font(.caption).foregroundStyle(selected ? Color.accentColor : .primary)
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
        }.accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var patterns: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 69), spacing: 10)], spacing: 14) {
            ForEach(MobilePattern.allCases, id: \.self) { pattern in
                let sample = NotePaper(pattern: pattern, gap: pattern == .music ? 2 : 4, base: 0xfffaef,
                                       strength: 85, stroke: 0.28)
                option(pattern.rawValue, note: sample, selected: pattern == style.pattern) {
                    change {
                        $0.pattern = pattern
                        $0.major = nil
                        if pattern == .iso { $0.horizontalGap = nil }
                    }
                }
            }
        }
    }

    private var stocks: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 69), spacing: 10)], spacing: 14) {
            ForEach(MobileStock.allCases, id: \.self) { stock in
                option(stock.label, note: NotePaper(stock: stock), selected: stock == style.stock) {
                    change {
                        $0.stock = stock
                        $0.base = nil
                        if $0.texture == 0 { $0.texture = 100 }
                    }
                }
            }
        }
    }

    private var parameters: some View {
        VStack(alignment: .leading, spacing: 14) {
            ColorPicker("纸面颜色", selection: color(\.base, style.stock.tint), supportsOpacity: false)
            if style.stock != .white {
                Stepper("纹理强度  \(Int(style.texture ?? 100))%", value: value(\.texture, 100),
                        in: 0...100, step: 5)
            }
            if style.pattern != .plain {
                Divider()
                ColorPicker("线条颜色", selection: color(\.ink, 0x587786), supportsOpacity: false)
                Stepper("线条浓度  \(Int(style.strength ?? 55))%", value: value(\.strength, 55),
                        in: 0...100, step: 5)
                Stepper("间距  \(decimal(style.gap)) mm", value: Binding(
                    get: { style.gap }, set: { v in change { $0.gap = v } }), in: 2...18, step: 0.5)
                if ![.lines, .music, .english, .cornell, .iso].contains(style.pattern) {
                    Toggle("横纵间距独立", isOn: Binding(
                        get: { style.horizontalGap != nil },
                        set: { new in change { $0.horizontalGap = new ? $0.gap : nil } }))
                    if let dx = style.horizontalGap {
                        Stepper("水平间距  \(decimal(dx)) mm", value: value(\.horizontalGap, style.gap),
                                in: 2...18, step: 0.5)
                    }
                }
                if style.pattern == .dots {
                    Stepper("点径  \(decimal(style.diameter ?? 0.52)) mm", value: value(\.diameter, 0.52),
                            in: 0.1...2, step: 0.02)
                } else {
                    Stepper("线宽  \(decimal(style.stroke ?? 0.17)) mm", value: value(\.stroke, 0.17),
                            in: 0.03...1, step: 0.02)
                }
                if style.pattern == .mixed || style.pattern == .engineering {
                    let every = style.pattern == .mixed ? 2 : 5
                    Stepper("每 \(style.major ?? every) 格加粗", value: value(\.major, every), in: 2...12)
                }
                Stepper("距原稿  \(decimal(style.inset ?? 0)) mm", value: value(\.inset, 0),
                        in: 0...50, step: 0.5)
            }
            Button("还原颜色和参数") {
                change { paper in
                    var reset = NotePaper(pattern: paper.pattern, stock: paper.stock)
                    reset.useZones = paper.useZones
                    reset.zones = paper.zones
                    paper = reset
                }
            }
        }.font(.subheadline.monospacedDigit())
    }
}
