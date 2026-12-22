import Foundation

// Full-screen agents redraw rows instead of adding them to Ghostty scrollback.
// Keep the rows crossed by this drag, indexed relative to the original screen.
struct TerminalDrag {
    // One wheel step per tick. Never queue catch-up steps after a slow redraw.
    static func scrollInterval(held:TimeInterval, outside:CGFloat) -> TimeInterval {
        if held >= 1 || outside >= 64 { return 0.04 }
        if held >= 0.4 || outside >= 24 { return 0.06 }
        return 0.08
    }

    private var previous: [String]
    private var rows: [Int:String]
    private var moving: ClosedRange<Int>?
    private var offset = 0
    private let anchorRow: Int
    private let anchorColumn: Int

    // The first wheel step may be waiting on the agent or already at a limit.
    private var selectableRows: ClosedRange<Int> { moving ?? 0...max(0,previous.count-1) }

    func visibleCells(row:Int, column:Int, columns:Int) -> Range<Int>? {
        let moving = selectableRows
        let anchor = (anchorRow-offset)*columns + anchorColumn
        let cursor = row*columns + column
        let start = max(moving.lowerBound*columns,min(anchor,cursor))
        let end = min((moving.upperBound+1)*columns,max(anchor,cursor)+1)
        return start < end ? start..<end : nil
    }

    init(screen:String, row:Int, column:Int) {
        previous = screen.components(separatedBy:"\n")
        rows = Dictionary(uniqueKeysWithValues:previous.enumerated().map { ($0.offset,$0.element) })
        anchorRow = row
        anchorColumn = column
    }

    mutating func update(_ screen:String, upwards:Bool) {
        let next = screen.components(separatedBy:"\n")
        guard next.count == previous.count, next != previous else { return }
        // Ignore stationary toolbars, blank lines and ambiguous repeated rows.
        var positions = [String:Int]()
        for (i,line) in previous.enumerated() where !line.isEmpty {
            positions[line] = positions[line] == nil ? i : -1
        }
        var votes = [Int:Int]()
        for (i,line) in next.enumerated() where line != previous[i] {
            guard let old = positions[line], old >= 0 else { continue }
            let shift = old - i
            if (shift < 0) == upwards { votes[shift,default:0] += 1 }
        }
        guard let (shift,count) = votes.max(by:{ $0.value < $1.value }), count >= 2,
              !votes.contains(where:{ $0.key != shift && $0.value == count }) else { return }

        let matches = next.indices.filter { i in
            previous.indices.contains(i+shift) && next[i] == previous[i+shift] && next[i] != previous[i]
        }
        guard let first = matches.first, let last = matches.last else { return }
        let region = min(first,first+shift)...max(last,last+shift)
        guard region.contains(anchorRow) || moving != nil else { return }
        moving = region
        offset += shift
        // Refresh only the scrolling region. A pinned prompt must never replace
        // a selected row when it moves below the visible conversation.
        for i in region { rows[offset+i] = next[i] }
        previous = next
    }

    func text(row:Int,column:Int) -> String? {
        let moving = selectableRows
        let end = min(moving.upperBound,max(moving.lowerBound,row)) + offset
        let start = min(anchorRow,end), finish = max(anchorRow,end)
        let reversed = end < anchorRow || (end == anchorRow && column < anchorColumn)
        let left = reversed ? (row < moving.lowerBound ? 0 : column) : anchorColumn
        let right = reversed ? anchorColumn : column
        guard let first = rows[start], let last = rows[finish] else { return nil }
        let locale = newlocale(LC_CTYPE_MASK,"UTF-8",nil)
        let old = uselocale(locale)
        defer { uselocale(old); if let locale { freelocale(locale) } }
        func index(_ line:String, cell:Int) -> String.Index {
            var width = 0
            for i in line.indices {
                if width >= cell { return i }
                width += TerminalLink.width(line[i...i])
            }
            return line.endIndex
        }
        if start == finish {
            return String(first[index(first,cell:left)..<index(first,cell:right+1)])
        }
        var result = [String(first[index(first,cell:left)...])]
        for i in (start+1)..<finish {
            guard let line = rows[i] else { return nil }
            result.append(line)
        }
        let wholeLastRow = end > anchorRow && row > moving.upperBound
        result.append(wholeLastRow ? last : String(last[..<index(last,cell:right+1)]))
        return result.joined(separator:"\n")
    }
}
