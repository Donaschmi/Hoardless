import SwiftUI

/// Squarified treemap layout (Bruls, Huizing & van Wijk).
enum TreemapLayout {
    static func layout(_ nodes: [FileNode], in bounds: CGRect) -> [(FileNode, CGRect)] {
        let items = nodes.filter { $0.size > 0 }
        let total = items.reduce(0.0) { $0 + Double($1.size) }
        guard total > 0, bounds.width > 0, bounds.height > 0 else { return [] }
        let scale = Double(bounds.width * bounds.height) / total

        var result: [(FileNode, CGRect)] = []
        var rect = bounds
        var remaining = items.map { ($0, Double($0.size) * scale) }[...]

        while !remaining.isEmpty {
            let side = Double(min(rect.width, rect.height))
            guard side > 0 else { break }
            var row: [(FileNode, Double)] = []
            var rowSum = 0.0
            var best = Double.infinity

            while let next = remaining.first {
                let newSum = rowSum + next.1
                let candidate = worst(row.map(\.1) + [next.1], sum: newSum, side: side)
                if row.isEmpty || candidate <= best {
                    row.append(next)
                    rowSum = newSum
                    best = candidate
                    remaining.removeFirst()
                } else {
                    break
                }
            }

            let thickness = CGFloat(rowSum / side)
            if rect.width >= rect.height {
                // Lay the row out as a column on the left.
                var y = rect.minY
                for (node, area) in row {
                    let h = CGFloat(area) / thickness
                    result.append((node, CGRect(x: rect.minX, y: y, width: thickness, height: h)))
                    y += h
                }
                rect = CGRect(x: rect.minX + thickness, y: rect.minY,
                              width: max(0, rect.width - thickness), height: rect.height)
            } else {
                // Lay the row out along the top.
                var x = rect.minX
                for (node, area) in row {
                    let w = CGFloat(area) / thickness
                    result.append((node, CGRect(x: x, y: rect.minY, width: w, height: thickness)))
                    x += w
                }
                rect = CGRect(x: rect.minX, y: rect.minY + thickness,
                              width: rect.width, height: max(0, rect.height - thickness))
            }
        }
        return result
    }

    private static func worst(_ areas: [Double], sum: Double, side: Double) -> Double {
        let s2 = sum * sum
        let w2 = side * side
        return areas.reduce(0) { acc, a in max(acc, max(w2 * a / s2, s2 / (w2 * a))) }
    }
}

struct TreemapView: View {
    let node: FileNode
    let selection: Set<URL>
    let onSelect: (FileNode) -> Void
    let onOpen: (FileNode) -> Void

    /// Most tiles drawn; the rest are too small to see or click anyway.
    static let maxTiles = 2000

    @State private var hovered: URL?

    var body: some View {
        GeometryReader { geo in
            let tiles = TreemapLayout.layout(Array(node.children.prefix(Self.maxTiles)),
                                             in: CGRect(origin: .zero, size: geo.size))
            // One Canvas draws every tile, which stays smooth with thousands of them
            // (a SwiftUI view per tile does not).
            Canvas { context, _ in
                for (index, (child, rect)) in tiles.enumerated() {
                    draw(child, in: rect, index: index, context: &context)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2, coordinateSpace: .local) { point in
                if let child = Self.tile(at: point, in: tiles) { onOpen(child) }
            }
            .onTapGesture(count: 1, coordinateSpace: .local) { point in
                if let child = Self.tile(at: point, in: tiles) { onSelect(child) }
            }
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let point): hovered = Self.tile(at: point, in: tiles)?.url
                case .ended: hovered = nil
                }
            }
            .overlay(alignment: .bottomLeading) {
                if let hovered, let child = tiles.first(where: { $0.0.url == hovered })?.0 {
                    HStack(spacing: 4) {
                        Image(systemName: child.isDirectory ? "folder.fill" : "doc.fill")
                        Text(child.name).lineLimit(1).truncationMode(.middle)
                        Text(formatBytes(child.size)).foregroundStyle(.secondary)
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.regularMaterial, in: Capsule())
                    .padding(8)
                    .allowsHitTesting(false)
                }
            }
        }
        .padding(6)
        .background(Theme.night)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(10)
    }

    static func tile(at point: CGPoint, in tiles: [(FileNode, CGRect)]) -> FileNode? {
        tiles.first { $0.1.contains(point) }?.0
    }

    private func draw(_ child: FileNode, in rect: CGRect, index: Int, context: inout GraphicsContext) {
        let inset = rect.insetBy(dx: 1.5, dy: 1.5)
        guard inset.width >= 1, inset.height >= 1 else { return }
        let selected = selection.contains(child.url)
        let isHovered = hovered == child.url
        let radius = min(8, min(inset.width, inset.height) / 4)
        let shape = Path(roundedRect: inset, cornerRadius: radius, style: .continuous)
        let pair = Theme.palette[index % Theme.palette.count]

        var tile = context
        tile.opacity = child.isDirectory ? 1 : 0.78
        if selected { tile.addFilter(.shadow(color: .white.opacity(0.6), radius: 6)) }
        tile.fill(shape, with: .linearGradient(Gradient(colors: [pair.0, pair.1]),
                                               startPoint: CGPoint(x: inset.midX, y: inset.minY),
                                               endPoint: CGPoint(x: inset.midX, y: inset.maxY)))
        if isHovered { tile.fill(shape, with: .color(.white.opacity(0.18))) }

        let border = selected ? 3.0 : 0.5
        context.stroke(Path(roundedRect: inset.insetBy(dx: border / 2, dy: border / 2),
                            cornerRadius: max(radius - border / 2, 0), style: .continuous),
                       with: .color(selected ? .white : .white.opacity(0.25)), lineWidth: border)

        guard inset.width > 70 && inset.height > 34 else { return }
        let name = (child.isDirectory ? Text("\(Image(systemName: "folder.fill")) \(child.name)") : Text(verbatim: child.name))
            .font(.caption.weight(.bold))
            .foregroundColor(Theme.navyDeep)
        let size = Text(formatBytes(child.size))
            .font(.caption2.weight(.medium))
            .foregroundColor(Theme.navyDeep.opacity(0.8))
        let textArea = inset.insetBy(dx: 6, dy: 6)
        var clipped = context
        clipped.clip(to: Path(textArea))
        clipped.draw(name, in: CGRect(x: textArea.minX, y: textArea.minY, width: textArea.width, height: 16))
        clipped.draw(size, at: CGPoint(x: textArea.minX, y: textArea.minY + 16), anchor: .topLeading)
    }
}
