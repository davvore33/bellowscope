import SwiftUI

/// Zebratura sulle zone bruciate: righe diagonali solo sopra i blocchi della griglia di analisi
/// che superano la soglia di luminanza. Disegnata con Canvas per restare leggera anche con molti
/// blocchi accesi.
struct ZebraOverlayView: View {
    let cells: [Bool]
    let cols: Int
    let rows: Int

    var body: some View {
        GeometryReader { geo in
            Canvas { context, size in
                guard cols > 0, rows > 0, cells.count == cols * rows else { return }
                let cellWidth = size.width / CGFloat(cols)
                let cellHeight = size.height / CGFloat(rows)

                // Una diagonale per blocco: affiancate tra blocchi "bruciati" adiacenti,
                // disegnano un pattern a righe diagonali senza bisogno di ritagliare il contesto.
                for row in 0..<rows {
                    for col in 0..<cols {
                        guard cells[row * cols + col] else { continue }
                        let rect = CGRect(x: CGFloat(col) * cellWidth, y: CGFloat(row) * cellHeight, width: cellWidth, height: cellHeight)
                        context.fill(Path(rect), with: .color(.black.opacity(0.25)))
                        var diagonal = Path()
                        diagonal.move(to: CGPoint(x: rect.minX, y: rect.maxY))
                        diagonal.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
                        context.stroke(diagonal, with: .color(.yellow.opacity(0.9)), lineWidth: 1.2)
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }
}
