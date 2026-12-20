import SwiftUI
import UniformTypeIdentifiers

struct PaperChip: View {
    let value: NotePaper
    var body: some View {
        Canvas { ctx, size in
            ctx.withCGContext { c in
                c.scaleBy(x: 2.1, y: 2.1)
                value.draw(c, size: CGSize(width: size.width / 2.1, height: size.height / 2.1), original: .null)
            }
        }.frame(height: 33).clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.22)))
    }
}
struct PaperControls: View {
    @ObservedObject var model: Studio
    @State var zone = 2
    @State var expanded = false
    @State var showAll = false
    var design: NotePaper { model.recipe.note ?? NotePaper() }
    var paper: NotePaper { design.divided ? design.zones![zone] : design.single }
    func edit(_ change: (inout NotePaper) -> Void) {
        var style = design
        if style.divided { change(&style.zones![zone]) } else { change(&style) }
        var r = model.recipe
        if model.prefs.autoExtend && r.paper == nil && r.edges.allSatisfy({ Recipe.parse($0) == 0 }) {
            let side = style.divided ? zone : 2
            let n = side % 2 == 0 ? model.spec?.width : model.spec?.height
            r.edges[side] = r.relative ? decimal(70 / (n ?? 210), 8) : "70"
        }
        r.note = style
        model.recipe = r
        if model.viewMode == .original { model.viewMode = .guides }
    }
    func tint(_ key: WritableKeyPath<NotePaper, Int>) -> Binding<Color> {
        Binding(
            get: { Color(cgColor: NotePaper.color(paper[keyPath: key])) },
            set: { new in
                guard let rgb = NSColor(new).usingColorSpace(.sRGB) else { return }
                let value = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].reduce(0) {
                    $0 * 256 + Int(($1 * 255).rounded())
                }
                edit { $0[keyPath: key] = value }
            })
    }
    func chip(_ text: String, _ style: NotePaper, _ selected: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                PaperChip(value: style).overlay(
                    RoundedRectangle(cornerRadius: 6).stroke(selected ? model.prefs.tint : .clear, lineWidth: 2))
                Text(LocalizedStringKey(text)).lineLimit(1).minimumScaleFactor(0.7).font(.caption).foregroundStyle(
                    selected ? model.prefs.tint : .secondary)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).help(text)
    }
    func slider(
        _ label: String, _ key: WritableKeyPath<NotePaper, Double?>, _ initial: Double,
        _ range: ClosedRange<Double>, _ step: Double
    ) -> some View {
        HStack {
            Text(label).font(.callout)
            Slider(
                value: Binding(
                    get: { paper[keyPath: key] ?? initial }, set: { v in edit { $0[keyPath: key] = v } }),
                in: range, step: step, onEditingChanged: model.editingSlider)
            Text(decimal(paper[keyPath: key] ?? initial)).font(.caption).monospacedDigit().frame(width: 36)
        }
    }
    func pickPhoto() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.png, .jpeg, .heic, .tiff]
        guard p.runModal() == .OK, let url = p.url else { return }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
            let img = CGImageSourceCreateThumbnailAtIndex(
                src, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1200,
                ] as CFDictionary),
            let data = NSBitmapImageRep(cgImage: img).representation(
                using: .jpeg, properties: [.compressionFactor: 0.82]),
            data.count <= 2_000_000
        else {
            model.notice = "背景图片读取失败，请换一张较小的图片"
            return
        }
        edit { $0.picture = data }
    }
    var advanced: some View {
        VStack(spacing: 10) {
            slider("纹理 %", \.texture, 100, 0...100, 1)
            slider("距原页 mm", \.inset, 0, 0...50, 0.5)
            if paper.pattern != .plain {
                if paper.pattern == .dots {
                    slider("点径 mm", \.diameter, 0.52, 0.1...2, 0.02)
                } else {
                    slider("线宽 mm", \.stroke, 0.17, 0.03...1, 0.01)
                }
                if ![.lines, .music, .english, .iso, .cornell].contains(paper.pattern) {
                    Toggle(
                        "横纵间距独立",
                        isOn: Binding(
                            get: { paper.horizontalGap != nil },
                            set: { v in edit { $0.horizontalGap = v ? $0.gap : nil } }))
                    if paper.horizontalGap != nil { slider("横距 mm", \.horizontalGap, paper.gap, 2...18, 0.5) }
                }
                if [.engineering, .mixed].contains(paper.pattern) {
                    let stride = paper.major ?? (paper.pattern == .mixed ? 2 : 5)
                    Stepper(
                        "每 \(stride) 格加粗", value: Binding(get: { stride }, set: { v in edit { $0.major = v } }),
                        in: 2...12)
                }
            }
            Toggle("更换材质时保留自选底色", isOn: $model.prefs.keepTint)
            Button("使用材质原色") { edit { $0.base = $0.stock.tint } }
            HStack {
                Button("背景图片…") { pickPhoto() }
                if paper.picture != nil { Button("移除") { edit { $0.picture = nil } } }
            }
            Text("背景图按区域铺满并嵌入预设。颜色选择器中可输入 RGB 和十六进制。").font(.caption).foregroundStyle(.secondary)
        }.padding(.top, 8)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Toggle(
                "四边分别设计",
                isOn: Binding(
                    get: { design.divided },
                    set: { v in
                        var p = design
                        if v && p.zones == nil { p.zones = Array(repeating: p.single, count: 4) }
                        p.useZones = v
                        model.recipe.note = p
                    }))
            if design.divided {
                Picker("区域", selection: $zone) {
                    Text("左").tag(0)
                    Text("上").tag(1)
                    Text("右").tag(2)
                    Text("下").tag(3)
                }.pickerStyle(.segmented).labelsHidden()
                Text("上下边覆盖四角，左右边铺在中间。").font(.caption).foregroundStyle(.secondary)
            }
            if let p = model.spec, let m = model.rule?.margins(p, model.number + 1),
                !m.expands || (design.divided && [m.left, m.top, m.right, m.bottom][zone] <= 0)
            {
                Text("选中区域还没有留白，纸样仅在扩边处显示。").font(.callout).foregroundStyle(.secondary)
                if model.recipe.paper == nil {
                    Button("添加 70 mm 留白") {
                        let i = design.divided ? zone : 2
                        model.setEdge(
                            i, model.recipe.relative ? decimal(70 / (i % 2 == 0 ? p.width : p.height), 8) : "70",
                            link: 0)
                    }.disabled(!((model.rule?.matches(model.number + 1)) ?? false))
                }
            }
            HStack {
                Text("纸样").font(.headline)
                Spacer()
                ColorPicker("底色", selection: tint(\.base), supportsOpacity: false).fixedSize()
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 4), spacing: 9) {
                ForEach(Ruling.allCases, id: \.self) { r in
                    chip(
                        r.rawValue,
                        NotePaper(
                            pattern: r, gap: r == .english || r == .music ? 2 : 4, base: paper.base,
                            ink: paper.ink, strength: 95), paper.pattern == r
                    ) { edit { $0.pattern = r } }
                }
            }.font(.caption)
            if paper.pattern != .plain {
                HStack {
                    Text("间距")
                    Slider(
                        value: Binding(get: { paper.gap }, set: { v in edit { $0.gap = v } }), in: 2...18,
                        step: 0.5, onEditingChanged: model.editingSlider)
                    Text("\(decimal(paper.gap,1)) mm").monospacedDigit()
                }
                HStack {
                    ColorPicker("线色", selection: tint(\.ink), supportsOpacity: false).fixedSize()
                    Slider(
                        value: Binding(get: { paper.strength }, set: { v in edit { $0.strength = v } }),
                        in: 10...100, step: 1, onEditingChanged: model.editingSlider)
                    Text("\(Int(paper.strength))%").monospacedDigit()
                }
            }
            HStack {
                Text("纸张质感").font(.headline)
                Spacer()
                Button(showAll ? "收起" : "全部 14 种") { showAll.toggle() }.buttonStyle(.link)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 4), spacing: 9) {
                ForEach(
                    Stock.allCases.filter {
                        showAll || Stock.allCases.prefix(7).contains($0) || paper.stock == $0
                    }, id: \.self
                ) { stock in
                    chip(stock.rawValue, NotePaper(stock: stock, base: stock.tint), paper.stock == stock) {
                        edit {
                            if !model.prefs.keepTint || $0.base == $0.stock.tint { $0.base = stock.tint }
                            $0.stock = stock
                        }
                    }
                }
            }.font(.caption)
            DisclosureGroup("纹理、线条与背景", isExpanded: $expanded) { advanced }
        }
    }
}
