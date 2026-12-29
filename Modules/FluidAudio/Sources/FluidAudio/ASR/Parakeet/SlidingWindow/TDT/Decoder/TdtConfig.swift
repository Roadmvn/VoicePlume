/// Decoding constants of Parakeet TDT v3.
enum TdtConfig {
    static let maxSymbolsPerStep = 10
    /// Encoder frames to advance for each output of the duration head.
    static let durationBins = [0, 1, 2, 3, 4]
    /// 8192 regular tokens, then the blank token.
    static let blankId = 8192
    /// Maximum tokens decoded per window (prevents runaway decoding).
    static let maxTokensPerChunk = 150
    /// Number of consecutive blanks that ends the pending-token flush.
    static let consecutiveBlankLimit = 5
}
