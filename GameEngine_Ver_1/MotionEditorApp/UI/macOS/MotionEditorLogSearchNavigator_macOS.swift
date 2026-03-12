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
                oldMatchRanges: oldMatchRanges,
                oldActiveMatchIndex: oldActiveMatchIndex,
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

    // Live log updates are append-only with optional head trimming, so the
    // best-effort remap aligns the surviving old suffix with the new prefix.
    private static func remapActiveMatchIndexAfterLogUpdate(
        oldMatchRanges: [NSRange],
        oldActiveMatchIndex: Int?,
        newMatchRanges: [NSRange]
    ) -> Int? {
        guard !newMatchRanges.isEmpty else { return nil }
        guard let oldActiveMatchIndex,
              oldMatchRanges.indices.contains(oldActiveMatchIndex) else {
            return nil
        }
        guard let removedPrefixMatchCount = removedPrefixMatchCountAfterLogUpdate(
            oldMatchRanges: oldMatchRanges,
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
        oldMatchRanges: [NSRange],
        newMatchRanges: [NSRange]
    ) -> Int? {
        guard !oldMatchRanges.isEmpty else { return 0 }

        var bestRemovedCount: Int? = nil
        var bestOverlapCount: Int = -1

        for removedCount in 0...oldMatchRanges.count {
            let overlapCount = oldMatchRanges.count - removedCount
            if overlapCount == 0 {
                if bestRemovedCount == nil {
                    bestRemovedCount = removedCount
                    bestOverlapCount = 0
                }
                continue
            }
            guard overlapCount <= newMatchRanges.count else { continue }

            let delta = newMatchRanges[0].location - oldMatchRanges[removedCount].location
            var isValidOverlap = true
            for offset in 0..<overlapCount {
                let oldRange = oldMatchRanges[removedCount + offset]
                let newRange = newMatchRanges[offset]
                if oldRange.length != newRange.length ||
                    (oldRange.location + delta) != newRange.location {
                    isValidOverlap = false
                    break
                }
            }

            if isValidOverlap && overlapCount > bestOverlapCount {
                bestRemovedCount = removedCount
                bestOverlapCount = overlapCount
            }
        }

        return bestRemovedCount
    }
}

#endif
