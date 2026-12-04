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

    var body: some View {
        GeometryReader { geo in
            let tiles = TreemapLayout.layout(Array(node.children.prefix(300)),
                                             in: CGRect(origin: .zero, size: geo.size))
            ZStack(alignment: .topLeading) {
                ForEach(tiles.indices, id: \.self) { index in
                    let child = tiles[index].0
                    let rect = tiles[index].1
                    let selected = selection.contains(child.url)
                    let radius = min(8, min(rect.width, rect.height) / 4)
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(Theme.tileGradient(index))
                        .opacity(child.isDirectory ? 1 : 0.78)
                        .overlay(
                            RoundedRectangle(cornerRadius: radius, style: .continuous)
                                .strokeBorder(selected ? Color.white : Color.white.opacity(0.25),
                                              lineWidth: selected ? 3 : 0.5)
                        )
                        .overlay(alignment: .topLeading) {
                            if rect.width > 70 && rect.height > 34 {
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 3) {
                                        if child.isDirectory { Image(systemName: "folder.fill") }
                                        Text(child.name).lineLimit(1)
                                    }
                                    .font(.caption.weight(.bold))
                                    Text(formatBytes(child.size)).font(.caption2.weight(.medium)).opacity(0.8)
                                }
                                .foregroundStyle(Theme.navyDeep)
                                .padding(6)
                            }
                        }
                        .shadow(color: selected ? .white.opacity(0.6) : .clear, radius: 6)
                        .padding(1.5)
                        .frame(width: max(rect.width, 0), height: max(rect.height, 0))
                        .offset(x: rect.minX, y: rect.minY)
                        .help("\(child.name) — \(formatBytes(child.size))")
                        .onTapGesture(count: 2) { onOpen(child) }
                        .onTapGesture { onSelect(child) }
                }
            }
        }
        .padding(6)
        .background(Theme.night)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(10)
    }
}
