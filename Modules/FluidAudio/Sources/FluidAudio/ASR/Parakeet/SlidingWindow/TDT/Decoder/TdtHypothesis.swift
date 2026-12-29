/// What the decoder read in one window. The four arrays are parallel.
struct TdtHypothesis {
    var tokens: [Int] = []
    var timestamps: [Int] = []
    var durations: [Int] = []
    var confidences: [Float] = []
    /// Tokens the decoder consumed but did not emit because they fell before
    /// the caller's emission cutoff (the backfilled start of a final window).
    var suppressedCount = 0

    /// A decode that produced nothing at all — not even tokens suppressed
    /// before a cutoff. A window whose only tokens were suppressed decoded
    /// fine; its new audio simply had no speech.
    var isWholeWindowBlank: Bool { tokens.isEmpty && suppressedCount == 0 }
}
