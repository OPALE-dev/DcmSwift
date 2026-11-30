//
//  DICOMBinaryComparison.swift
//  DcmSwift
//
//  The bytes of two DICOM files, aligned element by element (PS3.5 7.1,
//  7.5, A.4): each file cut into blocks (preamble, DICM, each element,
//  Sequence and Item headers, delimitation items, fragments, bytes no
//  element accounts for), the blocks of one paired with those of the other
//  by their path of tags, and each pair compared byte for byte.
//

import Foundation

/// Two files' bytes, block by block.
public struct DICOMBinaryComparison: Sendable {
    /// What a block of bytes holds.
    public enum Role: String, Sendable, Equatable {
        /// The 128-byte preamble (PS3.10 7.1).
        case preamble
        /// The prefix "DICM".
        case magic
        /// A whole element that is not a Sequence: tag, VR, length, value.
        case element
        /// The tag, VR, and length of a Sequence.
        case sequenceHeader
        /// The tag and length of an Item, or a fragment's.
        case itemHeader
        /// A fragment of encapsulated Pixel Data, the Basic Offset Table included.
        case fragment
        /// An Item or Sequence Delimitation Item.
        case delimiter
        /// A data set compressed by the Deflate transfer syntax, compared as bytes.
        case deflated
        /// Bytes no element accounts for.
        case unparsed
    }

    public enum Kind: String, Sendable, Equatable, CaseIterable {
        /// In both, at the same place in the order, with the same bytes.
        case equal
        /// In both, at the same place, with other bytes.
        case changed
        /// In the second file only.
        case inserted
        /// In the first file only.
        case removed
        /// In both, in another order of the blocks; its bytes may differ too.
        case moved
    }

    /// A block of one file.
    public struct Segment: Sendable, Equatable {
        public let range: Range<Int>
        public let role: Role
        /// From a top-level element; the last step names the block.
        public let path: [DICOMDataSetDifference.Step]
        /// The VR as its two letters, for an element or a Sequence.
        public let vr: String?
        /// The Value Length as read; -1 for an undefined length.
        public let length: Int?
        /// The Sequences above the block.
        public let depth: Int
        /// Its key in the pairing: the path, the role, and the rank of a repeated key.
        let key: String
    }

    /// A block of one file, the other, or both.
    public struct Block: Sendable, Equatable {
        public let kind: Kind
        public let left: Segment?
        public let right: Segment?
        /// For a block in both: the positions where the bytes differ,
        /// relative to the start of each; past the shorter, the rest.
        public let differingBytes: Int
        /// Whether the header (tag, VR, length) or the value differs.
        public let headerChanged: Bool
        public let valueChanged: Bool

        public var path: [DICOMDataSetDifference.Step] { left?.path ?? right?.path ?? [] }
        public var role: Role { left?.role ?? right?.role ?? .unparsed }
        public var depth: Int { left?.depth ?? right?.depth ?? 0 }
        /// Whether it differs in any way.
        public var differs: Bool { kind != .equal }
    }

    /// Bytes equal, modified, inserted, and removed.
    public struct Summary: Sendable, Equatable {
        public var equal = 0
        public var modified = 0
        public var inserted = 0
        public var removed = 0
    }

    /// The blocks in the order of the first file, those of the second only
    /// where they fall between its paired blocks; moved blocks at their
    /// place in the first file.
    public let blocks: [Block]
    public let leftTransferSyntax: String?
    public let rightTransferSyntax: String?
    public let leftSize: Int
    public let rightSize: Int

    public init(left: DataSet, leftBytes: Data, right: DataSet, rightBytes: Data) {
        let a = Self.segments(of: left, bytes: leftBytes)
        let b = Self.segments(of: right, bytes: rightBytes)
        blocks = Self.align(a, leftBytes, b, rightBytes)
        leftTransferSyntax = left.transferSyntax?.tsUID
        rightTransferSyntax = right.transferSyntax?.tsUID
        leftSize = leftBytes.count
        rightSize = rightBytes.count
    }

    /// Reads two files, as tolerantly as `DicomFile` does.
    public init?(leftPath: String, rightPath: String) {
        guard let left = DicomFile(forPath: leftPath)?.dataset, let right = DicomFile(forPath: rightPath)?.dataset,
              let leftBytes = FileManager.default.contents(atPath: leftPath),
              let rightBytes = FileManager.default.contents(atPath: rightPath) else { return nil }
        self.init(left: left, leftBytes: leftBytes, right: right, rightBytes: rightBytes)
    }

    public var summary: Summary {
        var summary = Summary()
        for block in blocks {
            switch block.kind {
            case .inserted: summary.inserted += block.right?.range.count ?? 0
            case .removed: summary.removed += block.left?.range.count ?? 0
            case .equal, .changed, .moved:
                let left = block.left?.range.count ?? 0, right = block.right?.range.count ?? 0
                let common = min(left, right)
                // Past the shorter, the bytes are inserted or removed, not modified.
                let differing = min(block.differingBytes - abs(left - right), common)
                summary.modified += differing
                summary.equal += common - differing
                summary.inserted += max(0, right - left)
                summary.removed += max(0, left - right)
            }
        }
        return summary
    }

    /// The indexes of the blocks that differ, in order.
    public var differences: [Int] { blocks.indices.filter { blocks[$0].differs } }

    /// The block holding a byte of one side.
    public func blockIndex(atLeft offset: Int) -> Int? { blocks.firstIndex { $0.left?.range.contains(offset) == true } }
    public func blockIndex(atRight offset: Int) -> Int? { blocks.firstIndex { $0.right?.range.contains(offset) == true } }

    /// The block of an element by its path, as DICOMDataSetComparison
    /// gives it: the element, else the header of its Sequence or Item.
    public func blockIndex(of path: [DICOMDataSetDifference.Step]) -> Int? {
        let roles: [Role] = [.element, .sequenceHeader, .itemHeader]
        for role in roles {
            if let index = blocks.firstIndex(where: { $0.path == path && $0.role == role }) { return index }
        }
        return nil
    }

    // MARK: Segments

    static func segments(of dataSet: DataSet, bytes: Data) -> [Segment] {
        let size = bytes.count
        var found: [Segment] = []
        var counts: [String: Int] = [:]
        func add(_ range: Range<Int>, _ role: Role, _ path: [DICOMDataSetDifference.Step], vr: String? = nil, length: Int? = nil, depth: Int) {
            guard range.lowerBound >= 0, range.upperBound <= size, !range.isEmpty else { return }
            let base = path.map(\.description).joined(separator: ">") + "|" + role.rawValue
            let rank = counts[base, default: 0]
            counts[base] = rank + 1
            found.append(Segment(range: range, role: role, path: path, vr: vr, length: length, depth: depth,
                                 key: rank == 0 ? base : "\(base)#\(rank)"))
        }
        if dataSet.hasPreamble, size >= 132 {
            add(0..<128, .preamble, [], depth: 0)
            add(128..<132, .magic, [], depth: 0)
        }
        let deflated = dataSet.transferSyntax.map { TransferSyntax.deflatesDataSet($0.tsUID) } ?? false
        func tag(_ element: DataElement) -> String { element.tag.code.uppercased() }

        func visit(_ element: DataElement, parent: [DICOMDataSetDifference.Step], depth: Int) {
            guard depth < 64, element.startOffset >= 0, element.endOffset > element.startOffset, element.endOffset <= size else { return }
            let path = parent + [DICOMDataSetDifference.Step(tag: tag(element))]
            guard let sequence = element as? DataSequence else {
                add(element.startOffset..<element.endOffset, .element, path, vr: "\(element.vr)", length: element.length, depth: depth)
                return
            }
            let headerEnd = min(max(element.dataOffset, element.startOffset), element.endOffset)
            add(element.startOffset..<headerEnd, .sequenceHeader, path, vr: "\(element.vr)", length: element.length, depth: depth)
            var position = headerEnd
            for (index, item) in sequence.items.enumerated() {
                let itemPath = parent + [DICOMDataSetDifference.Step(tag: tag(element), item: index)]
                guard item.startOffset >= position, item.endOffset > item.startOffset, item.endOffset <= element.endOffset else { continue }
                let itemHeaderEnd = min(max(item.dataOffset, item.startOffset), item.endOffset)
                add(item.startOffset..<itemHeaderEnd, .itemHeader, itemPath, length: item.length, depth: depth + 1)
                if item.elements.isEmpty {
                    add(itemHeaderEnd..<item.endOffset, sequence.tag.code.lowercased() == "7fe00010" || element.vr != .SQ ? .fragment : .element,
                        itemPath, length: item.length, depth: depth + 1)
                } else {
                    var inner = itemHeaderEnd
                    for child in item.elements where child.startOffset >= inner {
                        visit(child, parent: itemPath, depth: depth + 1)
                        inner = max(inner, child.endOffset)
                    }
                    // An Item Delimitation Item ends an item of undefined length.
                    if item.endOffset - inner == 8 { add(inner..<item.endOffset, .delimiter, itemPath, depth: depth + 1) }
                }
                position = item.endOffset
            }
            if element.endOffset - position == 8 { add(position..<element.endOffset, .delimiter, path, depth: depth) }
        }

        for item in deflated ? dataSet.metaInformationHeaderElements : dataSet.allElements {
            visit(item, parent: [], depth: 0)
        }
        if deflated, let end = dataSet.metaInformationHeaderElements.map(\.endOffset).max(), end < size {
            add(end..<size, .deflated, [], depth: 0)
        }
        // In order, without overlaps; the gaps, unparsed, named after the block before them.
        var result: [Segment] = []
        var position = 0
        for segment in found.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) where segment.range.lowerBound >= position {
            if segment.range.lowerBound > position {
                result.append(Segment(range: position..<segment.range.lowerBound, role: .unparsed, path: result.last?.path ?? [],
                                      vr: nil, length: nil, depth: result.last?.depth ?? 0,
                                      key: "gap after " + (result.last?.key ?? "start")))
            }
            result.append(segment)
            position = segment.range.upperBound
        }
        if position < size {
            result.append(Segment(range: position..<size, role: .unparsed, path: result.last?.path ?? [], vr: nil, length: nil,
                                  depth: result.last?.depth ?? 0, key: "gap after " + (result.last?.key ?? "start")))
        }
        return result
    }

    // MARK: Alignment

    /// Pairs the segments by key; the longest run of pairs in the same
    /// order on both sides stays in place, the other pairs are moved.
    static func align(_ a: [Segment], _ aBytes: Data, _ b: [Segment], _ bBytes: Data) -> [Block] {
        var bIndex: [String: Int] = [:]
        for (index, segment) in b.enumerated() { bIndex[segment.key] = index }
        // The pairs in the order of the first file.
        let pairs: [(Int, Int)] = a.enumerated().compactMap { index, segment in bIndex[segment.key].map { (index, $0) } }
        let inPlace = Set(longestIncreasing(pairs.map(\.1)).map { pairs[$0].0 })
        let pairedB = Dictionary(uniqueKeysWithValues: pairs.map { ($0.0, $0.1) })
        let bPaired = Set(pairs.map(\.1))

        func compared(_ kind: Kind, _ left: Segment, _ right: Segment) -> Block {
            let l: Data = aBytes.subdata(in: left.range), r: Data = bBytes.subdata(in: right.range)
            let common = min(l.count, r.count)
            var differing = abs(l.count - r.count)
            l.withUnsafeBytes { (lb: UnsafeRawBufferPointer) in
                r.withUnsafeBytes { (rb: UnsafeRawBufferPointer) in
                    for i in 0..<common where lb[i] != rb[i] { differing += 1 }
                }
            }
            // The header: up to the value, as long as both headers are.
            let header = { (segment: Segment) -> Int in
                switch segment.role {
                case .element: max(0, segment.range.count - max(0, segment.length ?? 0))
                case .sequenceHeader, .itemHeader, .delimiter: segment.range.count
                default: 0
                }
            }
            let lh = header(left), rh = header(right)
            let headerChanged = lh != rh || l.prefix(lh) != r.prefix(rh)
            let valueChanged = l.dropFirst(lh) != r.dropFirst(rh)
            let resolved: Kind = kind == .moved ? .moved : (differing == 0 ? .equal : .changed)
            return Block(kind: resolved, left: left, right: right, differingBytes: differing,
                         headerChanged: headerChanged, valueChanged: valueChanged)
        }

        var blocks: [Block] = []
        var nextB = 0
        /// The blocks of the second file only, up to a position in it.
        func insertions(upTo end: Int) {
            while nextB < end {
                if !bPaired.contains(nextB) {
                    blocks.append(Block(kind: .inserted, left: nil, right: b[nextB], differingBytes: b[nextB].range.count,
                                        headerChanged: false, valueChanged: false))
                }
                nextB += 1
            }
        }
        for (index, segment) in a.enumerated() {
            if let other = pairedB[index] {
                if inPlace.contains(index) {
                    insertions(upTo: other)
                    blocks.append(compared(.equal, segment, b[other]))
                    nextB = max(nextB, other + 1)
                } else {
                    blocks.append(compared(.moved, segment, b[other]))
                }
            } else {
                blocks.append(Block(kind: .removed, left: segment, right: nil, differingBytes: segment.range.count,
                                    headerChanged: false, valueChanged: false))
            }
        }
        insertions(upTo: b.count)
        return blocks
    }

    /// The indexes of a longest strictly increasing subsequence.
    static func longestIncreasing(_ values: [Int]) -> [Int] {
        var tails: [Int] = [], previous = [Int](repeating: -1, count: values.count)
        for (index, value) in values.enumerated() {
            var low = 0, high = tails.count
            while low < high {
                let middle = (low + high) / 2
                if values[tails[middle]] < value { low = middle + 1 } else { high = middle }
            }
            if low > 0 { previous[index] = tails[low - 1] }
            if low == tails.count { tails.append(index) } else { tails[low] = index }
        }
        var result: [Int] = []
        var current = tails.last ?? -1
        while current >= 0 { result.append(current); current = previous[current] }
        return result.reversed()
    }
}
