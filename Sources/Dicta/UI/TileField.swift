import SwiftUI

/// Decorative tiles that fade out from the top right corner and get a
/// little stronger around the pointer.
struct TileField: View {
    @State private var pointer: CGPoint?

    private static let count = 10
    private static let tileSize: CGFloat = 14
    private static let step: CGFloat = 18
    private static let reach: CGFloat = 58
    private static let size = step * CGFloat(count) - (step - tileSize)

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<Self.count * Self.count, id: \.self) { index in
                let column = index % Self.count
                let row = index / Self.count
                let presence = Self.presence(column: column, row: row)
                if presence > 0 {
                    tile(column: column, row: row, presence: presence)
                }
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
    }

    private func tile(column: Int, row: Int, presence: Double) -> some View {
        let glow = glow(column: column, row: row)
        return RoundedRectangle(cornerRadius: 3)
            .fill(Color.dictaLavender.opacity(presence * 0.42 + glow * 0.18))
            .frame(width: Self.tileSize, height: Self.tileSize)
            .offset(x: CGFloat(column) * Self.step, y: CGFloat(row) * Self.step)
            // Reacts at once but fades slowly, so the pointer leaves a faint trail.
            .animation(.easeOut(duration: glow > 0 ? 0.12 : 0.7), value: glow)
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
