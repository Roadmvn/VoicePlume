import Foundation

/// A pair of matching elements in two sequences.
struct SequenceMatch {
    let leftStartIndex: Int
    let rightStartIndex: Int
}

/// Matches the tokens two overlapping windows both decoded, for `ChunkProcessor`.
enum SequenceMatcher<Element> {

    // MARK: - Longest Common Subsequence

    /// Find longest common subsequence using dynamic programming.
    ///
    /// Returns all matching positions found via LCS algorithm. This allows
    /// non-contiguous matches and is useful when sequences might have
    /// insertions or deletions.
    ///
    /// - Parameters:
    ///   - left: The first sequence
    ///   - right: The second sequence
    ///   - matcher: Closure to determine if two elements match
    /// - Returns: Array of single-element matches
    static func findLongestCommonSubsequence(
        left: [Element],
        right: [Element],
        matcher: (Element, Element) -> Bool
    ) -> [SequenceMatch] {
        let leftCount = left.count
        let rightCount = right.count

        var dp = Array(repeating: Array(repeating: 0, count: rightCount + 1), count: leftCount + 1)

        // Build DP table
        for i in 1...leftCount {
            for j in 1...rightCount {
                if matcher(left[i - 1], right[j - 1]) {
                    dp[i][j] = dp[i - 1][j - 1] + 1
                } else {
                    dp[i][j] = max(dp[i - 1][j], dp[i][j - 1])
                }
            }
        }

        // Backtrack to find matches
        var matches: [SequenceMatch] = []
        var i = leftCount
        var j = rightCount

        while i > 0 && j > 0 {
            if matcher(left[i - 1], right[j - 1]) {
                // Match found - create single-element match
                matches.append(
                    SequenceMatch(
                        leftStartIndex: i - 1,
                        rightStartIndex: j - 1
                    ))
                i -= 1
                j -= 1
            } else if dp[i - 1][j] > dp[i][j - 1] {
                i -= 1
            } else {
                j -= 1
            }
        }

        return matches.reversed()
    }

    // MARK: - Contiguous Matching

    /// Find longest contiguous matching sequence.
    ///
    /// Searches for the longest run of consecutive matches between two sequences.
    /// Unlike LCS, this requires matches to be adjacent in both sequences.
    ///
    /// - Parameters:
    ///   - left: The first sequence
    ///   - right: The second sequence
    ///   - matcher: Closure to determine if two elements match
    /// - Returns: Array of single-element matches forming the longest contiguous run
    static func findContiguousMatches(
        left: [Element],
        right: [Element],
        matcher: (Element, Element) -> Bool
    ) -> [SequenceMatch] {
        var best: [SequenceMatch] = []

        for i in 0..<left.count {
            for j in 0..<right.count {
                if matcher(left[i], right[j]) {
                    var current: [SequenceMatch] = []
                    var k = i
                    var l = j

                    while k < left.count && l < right.count {
                        if matcher(left[k], right[l]) {
                            current.append(
                                SequenceMatch(
                                    leftStartIndex: k,
                                    rightStartIndex: l
                                ))
                            k += 1
                            l += 1
                        } else {
                            break
                        }
                    }

                    if current.count > best.count {
                        best = current
                    }
                }
            }
        }

        return best
    }
}
