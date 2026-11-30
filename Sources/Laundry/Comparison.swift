import Foundation

struct ComparisonText: Decodable, Sendable {
    let before: String
    let after: String
}

struct DiffCell: Sendable {
    let number: Int?
    let text: String
    let emphasis: [Range<String.Index>]
}

struct DiffRow: Identifiable, Sendable {
    let id: Int
    let left: DiffCell?
    let right: DiffCell?
    let changed: Bool
}

struct FileDiff: Sendable {
    let rows: [DiffRow]
    let hunks: [Int]

    init(_ text: ComparisonText) throws {
        func lines(_ text: String) -> [Substring] {
            guard !text.isEmpty else { return [] }
            return text.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r" || $0 == "\r\n" }
        }
        let a = lines(text.before), b = lines(text.after)
        var rows = [DiffRow](), hunks = [Int]()

        func append(_ i: Int?, _ j: Int?) throws {
            try Task.checkCancellation()
            let left = i.map { a[$0] }, right = j.map { b[$0] }
            let changed = left != right
            let highlights = changed ? Self.highlights(left ?? "", right ?? "") : ([], [])
            let lhs = i.map { Self.cells(a[$0], number: $0 + 1, marks: highlights.0) } ?? []
            let rhs = j.map { Self.cells(b[$0], number: $0 + 1, marks: highlights.1) } ?? []
            for n in 0..<max(lhs.count, rhs.count) {
                let leftCell = n < lhs.count ? lhs[n] : nil, rightCell = n < rhs.count ? rhs[n] : nil
                let rowChanged = changed && leftCell?.text != rightCell?.text
                if rowChanged && rows.last?.changed != true { hunks.append(rows.count) }
                rows.append(DiffRow(id: rows.count, left: leftCell, right: rightCell, changed: rowChanged))
            }
        }

        func paired(_ x: Range<Int>, _ y: Range<Int>) throws {
            for k in 0..<max(x.count, y.count) {
                try append(k < x.count ? x.lowerBound + k : nil, k < y.count ? y.lowerBound + k : nil)
            }
        }
        func align(_ x: Range<Int>, _ y: Range<Int>, findAnchors: Bool) throws {
            var i = x.lowerBound, j = y.lowerBound, endA = x.upperBound, endB = y.upperBound
            while i < endA && j < endB && a[i] == b[j] { try append(i, j); i += 1; j += 1 }
            while i < endA && j < endB && a[endA-1] == b[endB-1] { endA -= 1; endB -= 1 }
            let lhs = a[i..<endA], rhs = b[j..<endB]
            if lhs.isEmpty || rhs.isEmpty {
                try paired(i..<endA, j..<endB)
            } else if lhs.count + rhs.count <= 1200 {
                let changes = rhs.difference(from: lhs)
                var removed = Set<Int>(), added = Set<Int>()
                for change in changes {
                    switch change {
                    case let .remove(offset, _, _): removed.insert(i + offset)
                    case let .insert(offset, _, _): added.insert(j + offset)
                    }
                }
                while i < endA || j < endB {
                    let startA = i, startB = j
                    while removed.contains(i) { i += 1 }
                    while added.contains(j) { j += 1 }
                    try paired(startA..<i, startB..<j)
                    if i < endA && j < endB { try append(i, j); i += 1; j += 1 }
                }
            } else {
                // Patience anchors keep large documents bounded even when every line changes.
                if findAnchors {
                    for (nextA, nextB) in Self.anchors(lhs, rhs) {
                        try align(i..<nextA, j..<nextB, findAnchors: false)
                        try append(nextA, nextB)
                        i = nextA + 1; j = nextB + 1
                    }
                }
                try paired(i..<endA, j..<endB)
            }
            for k in 0..<(x.upperBound-endA) { try append(endA + k, endB + k) }
        }
        try align(a.indices, b.indices, findAnchors: true)
        self.rows = rows
        self.hunks = hunks
    }

    // Longest increasing sequence of lines that occur once on each side.
    private static func anchors(_ a: ArraySlice<Substring>, _ b: ArraySlice<Substring>) -> [(Int, Int)] {
        var right = [Substring: Int]()
        for j in b.indices { right[b[j]] = right[b[j]] == nil ? j : -1 }
        var seen = Set<Substring>(), repeated = Set<Substring>()
        for line in a where !seen.insert(line).inserted { repeated.insert(line) }
        var matches = [(Int, Int)](), tails = [Int](), predecessors = [Int]()
        for i in a.indices {
            guard let j = right[a[i]], j >= 0, !repeated.contains(a[i]) else { continue }
            var lo = 0, hi = tails.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if matches[tails[mid]].1 < j { lo = mid + 1 } else { hi = mid }
            }
            predecessors.append(lo == 0 ? -1 : tails[lo-1])
            if lo == tails.count { tails.append(matches.count) } else { tails[lo] = matches.count }
            matches.append((i, j))
        }
        var ordered = [(Int, Int)](), index = tails.last ?? -1
        while index >= 0 { ordered.append(matches[index]); index = predecessors[index] }
        return ordered.reversed()
    }

    private static func highlights(_ left: Substring, _ right: Substring) -> ([Range<Int>], [Range<Int>]) {
        let a = Array(left), b = Array(right)
        var start = 0, endA = a.count, endB = b.count
        while start < min(endA, endB) && a[start] == b[start] { start += 1 }
        while endA > start && endB > start && a[endA-1] == b[endB-1] { endA -= 1; endB -= 1 }
        guard endA > start, endB > start, endA + endB - 2 * start <= 384 else {
            return ([start..<endA], [start..<endB])
        }
        let changes = b[start..<endB].difference(from: a[start..<endA])
        func ranges(_ offsets: [Int]) -> [Range<Int>] {
            var result = [Range<Int>]()
            for pos in offsets.sorted() {
                if let last = result.last, last.upperBound == pos { result[result.count-1] = last.lowerBound..<pos+1 }
                else { result.append(pos..<pos+1) }
            }
            return result
        }
        return (ranges(changes.removals.map { $0.offset + start }), ranges(changes.insertions.map { $0.offset + start }))
    }

    // Soft-wrap very long logical lines into bounded cells for native text layout.
    private static func cells(_ line: Substring, number: Int, marks: [Range<Int>]) -> [DiffCell] {
        var result = [DiffCell](), start = line.startIndex, offset = 0
        repeat {
            let end = line.index(start, offsetBy: 220, limitedBy: line.endIndex) ?? line.endIndex
            let text = String(line[start..<end]), limit = offset + text.count
            let emphasis = marks.compactMap { range -> Range<String.Index>? in
                let lo = max(offset, range.lowerBound), hi = min(limit, range.upperBound)
                guard lo < hi else { return nil }
                return text.index(text.startIndex, offsetBy: lo-offset)..<text.index(text.startIndex, offsetBy: hi-offset)
            }
            result.append(DiffCell(number: result.isEmpty ? number : nil, text: text, emphasis: emphasis))
            offset = limit; start = end
        } while start < line.endIndex
        return result
    }
}

private extension CollectionDifference.Change {
    var offset: Int {
        switch self {
        case let .remove(offset, _, _), let .insert(offset, _, _): return offset
        }
    }
}
