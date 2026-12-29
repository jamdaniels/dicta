import SwiftUI

/// Decorative tiles that fade out from the top right corner and get a
/// little stronger around the pointer, and now and then by themselves.
struct TileField: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pointer: CGPoint?
    /// The tiles that are lighting up by themselves.
    @State private var twinkling: Set<Int> = []

    private static let count = 10
    private static let tileSize: CGFloat = 14
    private static let step: CGFloat = 18
    private static let reach: CGFloat = 58
    private static let size = step * CGFloat(count) - (step - tileSize)

    private static let visible = (0..<count * count).filter { presence(column: $0 % count, row: $0 / count) > 0 }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Self.visible, id: \.self) { index in
                tile(column: index % Self.count, row: index / Self.count, isTwinkling: twinkling.contains(index))
            }
        }
        .frame(width: Self.size, height: Self.size, alignment: .topLeading)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            switch phase {
            case let .active(location): pointer = location
            case .ended: pointer = nil
            }
        }
        .accessibilityHidden(true)
        .task(id: reduceMotion) {
            twinkling = []
            while !reduceMotion, !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(.random(in: 0.8...2)))
                } catch {
                    break
                }
                // The next pick replaces this one, so these fade out as others come up.
                twinkling = Set(Self.visible.shuffled().prefix(.random(in: 1...4)))
            }
        }
    }

    private func tile(column: Int, row: Int, isTwinkling: Bool) -> some View {
        let presence = Self.presence(column: column, row: row)
        let glow = glow(column: column, row: row)
        return RoundedRectangle(cornerRadius: 3)
            .fill(Color.dictaLavender.opacity(presence * 0.42 + glow * 0.18))
            // Reacts at once but fades slowly, so the pointer leaves a faint trail.
            .animation(.easeOut(duration: glow > 0 ? 0.12 : 0.7), value: glow)
            .overlay {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.dictaLavender.opacity(isTwinkling ? 0.16 : 0))
                    .animation(.easeInOut(duration: 1.4), value: isTwinkling)
            }
            .frame(width: Self.tileSize, height: Self.tileSize)
            .offset(x: CGFloat(column) * Self.step, y: CGFloat(row) * Self.step)
    }

    /// 0 to 1, by how close the pointer is to the tile.
    private func glow(column: Int, row: Int) -> Double {
        guard let pointer else { return 0 }
        let x = CGFloat(column) * Self.step + Self.tileSize / 2
        let y = CGFloat(row) * Self.step + Self.tileSize / 2
        let closeness = max(0, 1 - hypot(pointer.x - x, pointer.y - y) / Self.reach)
        return closeness * closeness * (3 - 2 * closeness)
    }

    /// How visible a tile is at rest: strongest in the top right corner, gone
    /// before it reaches the numbers, and slightly uneven in between.
    private static func presence(column: Int, row: Int) -> Double {
        let distance = hypot(Double(count - 1 - column), Double(row)) / Double(count)
        let fade = 1 - distance
        guard fade > 0.15 else { return 0 }
        let variation = Double((column * 7 + row * 13 + column * row * 5) % 11) / 10
        return fade * (0.35 + 0.65 * variation)
    }
}
