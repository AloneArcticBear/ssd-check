//claude
import CoreGraphics

/// Teilt die Fläche nach Größen auf, möglichst in Rechtecke, die nicht zu schmal sind.
/// sizes muss absteigend sortiert sein. Die Reihenfolge der Rechtecke entspricht der von sizes.
func treemap(_ sizes: [Double], in area: CGRect) -> [CGRect] {
    let total = sizes.reduce(0, +)
    guard total > 0, area.width > 0, area.height > 0 else { return sizes.map { _ in .zero } }
    let scale = Double(area.width * area.height) / total
    var result: [CGRect] = []
    var rest = area
    var start = 0
    /// Schlechtestes Seitenverhältnis in einer Reihe an der Kante side.
    func worst(_ sum: Double, _ biggest: Double, _ smallest: Double, _ side: Double) -> Double {
        smallest <= 0 ? .infinity : max(side * side * biggest / (sum * sum), sum * sum / (side * side * smallest))
    }
    while start < sizes.count {
        let side = Double(min(rest.width, rest.height))
        var end = start + 1
        var sum = sizes[start] * scale
        while end < sizes.count {
            let next = sum + sizes[end] * scale
            if worst(next, sizes[start] * scale, sizes[end] * scale, side) > worst(sum, sizes[start] * scale, sizes[end - 1] * scale, side) { break }
            sum = next
            end += 1
        }
        let thick = side > 0 ? sum / side : 0
        var offset = 0.0
        for index in start..<end {
            let long = thick > 0 ? sizes[index] * scale / thick : 0
            result.append(rest.width >= rest.height
                ? CGRect(x: rest.minX, y: rest.minY + offset, width: thick, height: long)
                : CGRect(x: rest.minX + offset, y: rest.minY, width: long, height: thick))
            offset += long
        }
        if rest.width >= rest.height {
            rest = CGRect(x: rest.minX + thick, y: rest.minY, width: max(0, rest.width - thick), height: rest.height)
        } else {
            rest = CGRect(x: rest.minX, y: rest.minY + thick, width: rest.width, height: max(0, rest.height - thick))
        }
        start = end
    }
    return result
}
