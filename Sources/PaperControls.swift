import SwiftUI

extension Color {
    static let sea = Color(red: 0.05, green: 0.47, blue: 0.44)
}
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
    var paper: NotePaper { model.recipe.note ?? NotePaper() }
    func edit(_ change: (inout NotePaper) -> Void) {
        var style = paper
        change(&style)
        var r = model.recipe
        if r.paper == nil && r.edges.allSatisfy({ Recipe.parse($0) == 0 }) {
            r.edges[2] = r.relative ? "0.33" : "70"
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
                    RoundedRectangle(cornerRadius: 6).stroke(selected ? Color.sea : .clear, lineWidth: 2))
                Text(text).font(.caption).foregroundStyle(selected ? Color.sea : .secondary)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).help(text)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("笔记纸").font(.headline)
                Spacer()
                ColorPicker("底色", selection: tint(\.base), supportsOpacity: false).fixedSize()
            }
            HStack(spacing: 7) {
                ForEach(Ruling.allCases, id: \.self) { pattern in
                    chip(
                        pattern.rawValue,
                        NotePaper(pattern: pattern, gap: 4, base: paper.base, ink: paper.ink, strength: 95),
                        paper.pattern == pattern
                    ) {
                        edit { $0.pattern = pattern }
                    }
                }
            }
            if paper.pattern != .plain {
                HStack {
                    Text("间距")
                    Slider(
                        value: Binding(get: { paper.gap }, set: { v in edit { $0.gap = v } }), in: 2...18,
                        step: 0.5, onEditingChanged: model.editingSlider)
                    Text("\(decimal(paper.gap,1)) mm").monospacedDigit().frame(width: 56)
                }
            }
            Text("纸张质感").font(.headline).padding(.top, 4)
            HStack(spacing: 6) {
                ForEach(Stock.allCases, id: \.self) { stock in
                    chip(stock.rawValue, NotePaper(stock: stock, base: stock.tint), paper.stock == stock) {
                        edit {
                            $0.stock = stock
                            $0.base = stock.tint
                        }
                    }
                }
            }
            if paper.pattern != .plain {
                HStack {
                    ColorPicker("线色", selection: tint(\.ink), supportsOpacity: false).fixedSize()
                    Spacer()
                    Text("浓度")
                    Slider(
                        value: Binding(get: { paper.strength }, set: { v in edit { $0.strength = v } }),
                        in: 10...100, onEditingChanged: model.editingSlider
                    ).frame(width: 82)
                    Text("\(Int(paper.strength))%").monospacedDigit()
                }
            }
            if let p = model.spec, let rule = model.rule, !rule.margins(p, model.number + 1).expands {
                Text(
                    model.recipe.paper == nil && model.recipe.edges.allSatisfy({ Recipe.parse($0) == 0 })
                        ? "选一种纸样，自动在右侧留出笔记栏。" : "纸样只显示在扩展区域，当前页没有扩边。"
                ).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
