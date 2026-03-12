#if os(macOS)
import Foundation

final class MotionEditorLogSearchNavigator_macOS {
    struct Snapshot {
        let text: String
        let query: String
        let matchRanges: [NSRange]
        let activeMatchIndex: Int?

        var activeRange: NSRange? {
            guard let activeMatchIndex,
                  matchRanges.indices.contains(activeMatchIndex) else {
                return nil
            }
            return matchRanges[activeMatchIndex]
        }

        var countText: String {
            let count = matchRanges.count
            if count > 0, let activeMatchIndex {
                return "\(activeMatchIndex + 1) / \(count)"
            }
            return count == 1 ? "1 match" : "\(count) matches"
        }

        var canMovePrevious: Bool {
            guard let activeMatchIndex else { return false }
            return activeMatchIndex > 0
        }

        var canMoveNext: Bool {
            guard let activeMatchIndex else { return false }
            return activeMatchIndex < (matchRanges.count - 1)
        }

        var preferredScrollRange: NSRange? {
            activeRange
        }
    }

    private(set) var text: String
    private(set) var query: String
    private(set) var matchRanges: [NSRange]
    private(set) var activeMatchIndex: Int?

    var snapshot: Snapshot {
        Snapshot(
            text: text,
            query: query,
            matchRanges: matchRanges,
            activeMatchIndex: activeMatchIndex
        )
    }

    var activeRange: NSRange? { snapshot.activeRange }
    var countText: String { snapshot.countText }
    var canMovePrevious: Bool { snapshot.canMovePrevious }
    var canMoveNext: Bool { snapshot.canMoveNext }
    var isSearchActive: Bool { !query.isEmpty }

    init(text: String = "", query: String = "") {
        self.text = text
        self.query = query
        self.matchRanges = Self.matchRanges(in: text, query: query)
        self.activeMatchIndex = query.isEmpty ? nil : 0
        clampAfterTextChange()
    }

    func setText(_ text: String, preserveActiveMatch: Bool = true) {
        let oldText = self.text
        let oldMatchRanges = matchRanges
        let oldActiveMatchIndex = activeMatchIndex

        self.text = text
        matchRanges = Self.matchRanges(in: text, query: query)

        guard !query.isEmpty else {
            activeMatchIndex = nil
            return
        }

        if preserveActiveMatch {
            activeMatchIndex = Self.remapActiveMatchIndexAfterLogUpdate(
                oldText: oldText,
                oldMatchRanges: oldMatchRanges,
                oldActiveMatchIndex: oldActiveMatchIndex,
                newText: text,
                newMatchRanges: matchRanges
            )
        }
        clampAfterTextChange()
    }

    func setQuery(_ query: String) {
        self.query = query
        matchRanges = Self.matchRanges(in: text, query: query)
        activeMatchIndex = query.isEmpty ? nil : 0
        clampAfterTextChange()
    }

    func clampAfterTextChange() {
        guard !matchRanges.isEmpty else {
            activeMatchIndex = nil
            return
        }

        if let activeMatchIndex {
            self.activeMatchIndex = min(max(activeMatchIndex, 0), matchRanges.count - 1)
        } else if !query.isEmpty {
            activeMatchIndex = 0
        }
    }

    @discardableResult
    func movePrevious() -> Bool {
        guard let activeMatchIndex, activeMatchIndex > 0 else { return false }
        self.activeMatchIndex = activeMatchIndex - 1
        return true
    }

    @discardableResult
    func moveNext() -> Bool {
        guard let activeMatchIndex,
              activeMatchIndex < (matchRanges.count - 1) else { return false }
        self.activeMatchIndex = activeMatchIndex + 1
        return true
    }

    private static func matchRanges(in text: String, query: String) -> [NSRange] {
        guard !query.isEmpty else { return [] }

        let nsText = text as NSString
        var searchRange = NSRange(location: 0, length: nsText.length)
        var ranges: [NSRange] = []

        while searchRange.length > 0 {
            let found = nsText.range(
                of: query,
                options: [.caseInsensitive, .literal],
                range: searchRange
            )
            if found.location == NSNotFound { break }
            ranges.append(found)

            let nextLocation = found.location + max(found.length, 1)
            if nextLocation >= nsText.length { break }
            searchRange = NSRange(location: nextLocation, length: nsText.length - nextLocation)
        }

        return ranges
    }

    // Live log updates are append-only with optional head trimming. To keep
    // the active match stable, first infer the surviving text overlap between
    // the old suffix and new prefix, then translate that removed prefix
    // length into how many old matches were trimmed away.
    private static func remapActiveMatchIndexAfterLogUpdate(
        oldText: String,
        oldMatchRanges: [NSRange],
        oldActiveMatchIndex: Int?,
        newText: String,
        newMatchRanges: [NSRange]
    ) -> Int? {
        guard !newMatchRanges.isEmpty else { return nil }
        guard let oldActiveMatchIndex,
              oldMatchRanges.indices.contains(oldActiveMatchIndex) else {
            return nil
        }
        guard let removedPrefixMatchCount = removedPrefixMatchCountAfterLogUpdate(
            oldText: oldText,
            oldMatchRanges: oldMatchRanges,
            newText: newText,
            newMatchRanges: newMatchRanges
        ) else {
            return min(max(oldActiveMatchIndex, 0), newMatchRanges.count - 1)
        }

        if oldActiveMatchIndex < removedPrefixMatchCount {
            return 0
        }

        let remappedIndex = oldActiveMatchIndex - removedPrefixMatchCount
        if newMatchRanges.indices.contains(remappedIndex) {
            return remappedIndex
        }
        return min(max(remappedIndex, 0), newMatchRanges.count - 1)
    }

    private static func removedPrefixMatchCountAfterLogUpdate(
        oldText: String,
        oldMatchRanges: [NSRange],
        newText: String,
        newMatchRanges: [NSRange]
    ) -> Int? {
        guard !oldMatchRanges.isEmpty else { return 0 }
        guard let removedPrefixUTF16Length = removedPrefixUTF16LengthAfterLogUpdate(
            oldText: oldText,
            newText: newText
        ) else {
            return nil
        }

        let removedPrefixMatchCount = oldMatchRanges.prefix {
            $0.location < removedPrefixUTF16Length
        }.count
        guard removedPrefixMatchCount <= newMatchRanges.count else {
            return nil
        }
        return removedPrefixMatchCount
    }

    private static func removedPrefixUTF16LengthAfterLogUpdate(
        oldText: String,
        newText: String
    ) -> Int? {
        let oldNSString = oldText as NSString
        let newNSString = newText as NSString
        let oldLength = oldNSString.length
        let newLength = newNSString.length
        let maxOverlapLength = min(oldLength, newLength)

        for overlapLength in stride(from: maxOverlapLength, through: 1, by: -1) {
            let oldRange = NSRange(location: oldLength - overlapLength, length: overlapLength)
            let newRange = NSRange(location: 0, length: overlapLength)
            if oldNSString.substring(with: oldRange) == newNSString.substring(with: newRange) {
                return oldLength - overlapLength
            }
        }

        if oldLength == 0 {
            return 0
        }
        return nil
    }
}

#endif
