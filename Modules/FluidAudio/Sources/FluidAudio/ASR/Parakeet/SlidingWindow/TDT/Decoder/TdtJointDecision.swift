/// Joint model decision for a single encoder/decoder step: the next token, its probability,
/// and how many audio frames to skip.
struct TdtJointDecision {
    /// Predicted token ID from vocabulary
    let token: Int

    /// Full-vocab softmax probability for `token`, clamped to [0, 1].
    /// See `topKLogits` — the two scales are not directly comparable.
    let probability: Float

    /// Duration bin index (maps to number of encoder frames to skip)
    let durationBin: Int

    /// Top-K candidate token IDs, only when the caller asked for them.
    /// Parallel to `topKLogits`.
    let topKIds: [Int]?

    /// Top-K candidate logits.
    ///
    /// NOTE: These are **raw logits**, not probabilities. A softmax over these
    /// K values is not equal to `probability`: `probability` is the full-vocab
    /// argmax softmax (denominator ≈ vocab-size), whereas `softmax(topKLogits)`
    /// has denominator of only K terms and is systematically larger. Consumers
    /// that want a comparable probability should go through
    /// `TokenLanguageFilter.filterTopK`, which returns the top-K softmax
    /// explicitly.
    let topKLogits: [Float]?
}
