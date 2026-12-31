import SwiftUI

/// A table of text cells with fixed column widths. It has no control of the system inside,
/// so an image can be made from it with no window.
struct PlainTable: View {
    struct Column {
        var title: String
        /// Nil gives the column the width that stays.
        var width: CGFloat?
        var alignment = Alignment.leading
    }

    struct Row: Identifiable {
        var id: Int
        var cells: [String]
    }

    let columns: [Column]
    let rows: [Row]
    /// With a selection, a click on a row selects it.
    var selection: Binding<Int?>?
    /// The row that shows as selected when the selection is nil.
    var defaultSelection: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            line(columns.map(\.title))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.vertical, 4)
            Divider()
            ForEach(rows) { row in
                let isSelected = selection != nil && (selection?.wrappedValue ?? defaultSelection) == row.id
                line(row.cells)
                    .monospacedDigit()
                    .padding(.vertical, 3)
                    .background(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
                    .contentShape(Rectangle())
                    .onTapGesture { selection?.wrappedValue = row.id }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private func line(_ cells: [String]) -> some View {
        HStack(spacing: 8) {
            ForEach(Array(zip(columns, cells).enumerated()), id: \.offset) { _, pair in
                Text(pair.1)
                    .lineLimit(1)
                    .frame(width: pair.0.width, alignment: pair.0.alignment)
                    .frame(maxWidth: pair.0.width == nil ? .infinity : nil, alignment: pair.0.alignment)
            }
        }
        .padding(.horizontal, 6)
    }
}
