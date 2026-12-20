import SwiftUI

struct GridState {
    var tiles: [Tile]
    var selected = Set<UUID>()
    var anchor: UUID?
    var past = [[Tile]](), future = [[Tile]]()
    init(_ count: Int = 0, _ start: Int = 0) {
        tiles = (0..<count).map { Tile($0) }
        if tiles.indices.contains(start) { select(tiles[start].id) }
    }
    mutating func select(_ id: UUID, extend: Bool = false, toggle: Bool = false) {
        if extend, let a = tiles.firstIndex(where: { $0.id == anchor }),
            let b = tiles.firstIndex(where: { $0.id == id })
        {
            selected = Set(tiles[min(a, b)...max(a, b)].map(\.id))
            return
        }
        anchor = id
        if toggle {
            if !selected.insert(id).inserted { selected.remove(id) }
        } else {
            selected = [id]
        }
    }
    mutating func replace(_ items: [Tile]) {
        guard items != tiles, !items.isEmpty else { return }
        past.append(tiles)
        if past.count > 16 { past.removeFirst() }
        future = []
        tiles = items
        selected.formIntersection(tiles.map(\.id))
    }
    mutating func history(_ redo: Bool) {
        if redo, let next = future.popLast() {
            past.append(tiles)
            tiles = next
        } else if !redo, let prior = past.popLast() {
            future.append(tiles)
            tiles = prior
        }
        selected.formIntersection(tiles.map(\.id))
    }
    mutating func move(_ id: UUID, before target: UUID?) -> Bool {
        guard tiles.contains(where: { $0.id == id }) else { return false }
        if !selected.contains(id) { select(id) }
        if let target, selected.contains(target) { return false }
        var rest = tiles.filter { !selected.contains($0.id) }
        let position = rest.firstIndex(where: { $0.id == target }) ?? rest.count
        rest.insert(contentsOf: tiles.filter { selected.contains($0.id) }, at: position)
        replace(rest)
        return true
    }
    mutating func insert(blank: Bool) {
        guard let index = tiles.lastIndex(where: { selected.contains($0.id) }) else { return }
        guard tiles.count + (blank ? 1 : selected.count) <= 100000 else { return }
        let item = tiles[index]
        var page = Tile(item.source, blank: true)
        page.turn = item.turn
        let new = blank ? [page] : tiles.filter { selected.contains($0.id) }.map { $0.copy() }
        var list = tiles
        list.insert(contentsOf: new, at: index + 1)
        replace(list)
        selected = Set(new.map(\.id))
        anchor = new.first?.id
    }
    mutating func rotate() {
        var list = tiles
        for i in list.indices where selected.contains(list[i].id) { list[i].turn = (list[i].turn + 90) % 360 }
        replace(list)
    }
    mutating func remove() { replace(tiles.filter { !selected.contains($0.id) }) }
}

actor ThumbnailStore {
    let renderer: Renderer
    let cache = NSCache<NSNumber, CGImage>()
    init(_ file: Source, megabytes: Int = 32) {
        renderer = Renderer(file, includeAnnotations: true)
        cache.totalCostLimit = megabytes * 1024 * 1024
    }
    func thumbnail(_ index: Int) -> CGImage? {
        if Task.isCancelled { return nil }
        let key = NSNumber(value: index)
        if let hit = cache.object(forKey: key) { return hit }
        if abs(renderer.anchor - index) >= 64 {
            renderer.pdf = nil
            renderer.anchor = index
        }
        let image = autoreleasepool { renderer.raster(index, 320) }
        if let image { cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height) }
        return image
    }
}

struct TileImage: View {
    let store: ThumbnailStore, tile: Tile, page: PageSpec, size: Double
    @State private var image: CGImage?
    @State private var failed = false
    var body: some View {
        let k = size / max(page.width, page.height)
        ZStack {
            Color.white
            if !tile.blank {
                if let image {
                    Image(decorative: image, scale: 2).resizable()
                } else if failed {
                    Text("无法预览").foregroundStyle(.gray)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
        }.frame(width: page.width * k, height: page.height * k)
            .rotationEffect(.degrees(Double(tile.turn))).shadow(color: .black.opacity(0.16), radius: 2)
            .frame(width: size, height: size)
            .task {
                if !tile.blank {
                    let result = await store.thumbnail(tile.source)
                    if !Task.isCancelled {
                        image = result
                        failed = result == nil
                    }
                }
            }.onDisappear { image = nil }
    }
}

struct PageGrid: View {
    let file: Source
    @Binding var state: GridState
    let review: ([Tile]) -> Void
    @State private var size = 120.0
    @State private var store: ThumbnailStore?
    @State private var drop: UUID?
    private var actions: some View {
        Group {
            Button("旋转") { state.rotate() }
            Button("复制") { state.insert(blank: false) }
            Button("插空白页") { state.insert(blank: true) }
            Button("删除") { state.remove() }.disabled(state.selected.count == state.tiles.count)
        }.disabled(state.selected.isEmpty)
    }
    private func cell(_ store: ThumbnailStore, _ item: Tile, _ index: Int) -> some View {
        let active = state.selected.contains(item.id)
        return VStack(spacing: 5) {
            TileImage(store: store, tile: item, page: file.pages[item.source], size: size)
            Text("\(index+1) · " + (item.blank ? "空白" : "原 \(item.source+1)")).font(.caption.monospacedDigit())
        }.padding(8).frame(maxWidth: .infinity)
            .background(active ? Color.accentColor.opacity(0.17) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(active ? Color.accentColor : .clear))
            .overlay(alignment: .leading) {
                if drop == item.id { Rectangle().fill(Color.accentColor).frame(width: 4) }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                let flags = NSEvent.modifierFlags
                state.select(item.id, extend: flags.contains(.shift), toggle: flags.contains(.command))
            }
            .draggable(item.id.uuidString)
            .dropDestination(for: String.self) { strings, _ in
                guard let raw = strings.first, let id = UUID(uuidString: raw) else { return false }
                return state.move(id, before: item.id)
            } isTargeted: { over in
                if over { drop = item.id } else if drop == item.id { drop = nil }
            }
            .contextMenu {
                Button("仅选此页") { state.select(item.id) }
                Button("旋转此页") {
                    state.select(item.id)
                    state.rotate()
                }
                Button("复制此页") {
                    state.select(item.id)
                    state.insert(blank: false)
                }
                Button("在后面插空白页") {
                    state.select(item.id)
                    state.insert(blank: true)
                }
                Button("删除此页") {
                    state.select(item.id)
                    state.remove()
                }.disabled(state.tiles.count == 1)
            }
    }
    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Menu("选择") {
                    Button("全部") { state.selected = Set(state.tiles.map(\.id)) }
                    Button("奇数页") {
                        state.selected = Set(state.tiles.indices.filter { $0 % 2 == 0 }.map { state.tiles[$0].id })
                    }
                    Button("偶数页") {
                        state.selected = Set(state.tiles.indices.filter { $0 % 2 == 1 }.map { state.tiles[$0].id })
                    }
                    Button("取消选择") { state.selected = [] }
                }.fixedSize()
                actions
                Spacer()
                Button("撤销") { state.history(false) }.disabled(state.past.isEmpty)
                Button("重做") { state.history(true) }.disabled(state.future.isEmpty)
                Slider(value: $size, in: 90...190, step: 10).frame(width: 80).help("缩略图大小")
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: size + 18), spacing: 9)], spacing: 9) {
                        if let store {
                            ForEach(Array(state.tiles.enumerated()), id: \.element.id) { index, item in
                                cell(store, item, index)
                            }
                        }
                    }.padding(10)
                    Text("拖到这里移至末尾").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(10)
                        .contentShape(Rectangle()).dropDestination(for: String.self) { strings, _ in
                            guard let raw = strings.first, let id = UUID(uuidString: raw) else { return false }
                            return state.move(id, before: nil)
                        }
                }.background(Color(nsColor: .underPageBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    .onAppear {
                        store = ThumbnailStore(file)
                        DispatchQueue.main.async {
                            if let id = state.anchor { proxy.scrollTo(id, anchor: .center) }
                        }
                    }
            }
            HStack {
                Text("已选 \(state.selected.count) / \(state.tiles.count) 页").monospacedDigit()
                Text("⌘ 多选，⇧ 连选，拖到目标页前。").foregroundStyle(.secondary)
                Spacer()
                Button("仅提取选中页") { review(state.tiles.filter { state.selected.contains($0.id) }) }.disabled(
                    state.selected.isEmpty)
                Button("预览全部修改") { review(state.tiles) }.buttonStyle(.borderedProminent)
            }
        }.padding(16)
    }
}
