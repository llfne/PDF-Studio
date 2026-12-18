import Foundation

@main struct Tests {
    static func main() throws {
        var recipe = Recipe(relative: true, edges: ["1", "-0.1", "0.5", "0"], mirror: true)
        for r in [0, 90, 180, 270] {
            let page = PageSpec(x: 12, y: -10, w: 120, h: 80, rotation: r, unit: 2)
            let rule = try recipe.compile()
            let paper = try Recipe(paper: Paper()).compile()
            let mm = paper.margins(page, 1)
            precondition(
                abs(page.width + mm.left + mm.right - 210) < 0.0001
                    && abs(page.height + mm.top + mm.bottom - 297) < 0.0001)
            let first = rule.margins(page, 1)
            let even = rule.margins(page, 2)
            precondition(even.right == first.left && even.left == first.right)
            let box = page.box(first)
            let expected: [Double] = [
                0: [-108, -10, 192, 62],
                90: [24, -90, 132, 110],
                180: [-48, -2, 252, 70],
                270: [12, -50, 120, 150],
            ][r]!
            for i in 0...3 { precondition(abs(box[i] - expected[i]) < 0.000001) }
        }
        recipe.scope = .range
        recipe.range = "1, 3-6，9"
        let rule = try recipe.compile()
        precondition((1...10).filter(rule.matches) == [1, 3, 4, 5, 6, 9])
        recipe.range = "2-1"
        precondition((try? recipe.compile()) == nil)
        let p = PageSpec(x: 0, y: 0, w: 72, h: 144, rotation: 0, unit: 1)
        recipe = Recipe(edges: ["-25.4", "0", "0", "0"])
        let crop = try recipe.compile()
        precondition(crop.validate(p, 1) != nil)
        precondition(decimal(210) == "210" && decimal(0) == "0" && decimal(-0.25) == "-0.25")
        let custom = try splitGroups("1-3, 5, 8-10", count: 10, custom: true)
        let regular = try splitGroups("3", count: 5, custom: false)
        precondition(custom == [0..<3, 4..<5, 7..<10] && regular == [0..<3, 3..<5])
        precondition((try? splitGroups("1-4", count: 3, custom: true)) == nil)
        print("PASS: four rotations, relative margins, mirroring, range parsing, invalid crop, mm formatting")
    }
}
