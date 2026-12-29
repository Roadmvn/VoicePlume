import CoreML
import Darwin
import Foundation

/// Arrays laid out the way the Neural Engine reads them fastest.
enum ANEMemoryUtils {

    /// ANE requires 64-byte alignment for optimal DMA transfers
    private static let aneAlignment = 64

    /// ANE tile size for matrix operations
    private static let aneTileSize = 16

    struct AllocationFailed: Error {}

    /// Create a zero-filled, ANE-aligned Float32 MLMultiArray. The innermost dimension is padded to a whole
    /// number of tiles, so only it can be read without looking at the strides.
    static func createAlignedArray(shape: [NSNumber]) throws -> MLMultiArray {
        var strides: [NSNumber] = []
        var elementCount = 1
        for (index, dimension) in shape.enumerated().reversed() {
            strides.insert(NSNumber(value: elementCount), at: 0)
            let size = dimension.intValue
            elementCount *= index == shape.count - 1 ? (size + aneTileSize - 1) / aneTileSize * aneTileSize : size
        }
        let byteCount = elementCount * MemoryLayout<Float>.stride

        var pointer: UnsafeMutableRawPointer?
        guard posix_memalign(&pointer, aneAlignment, byteCount) == 0, let pointer else { throw AllocationFailed() }
        memset(pointer, 0, byteCount)

        // `posix_memalign` requires `free` for cleanup; `deallocate()` would trap.
        return try MLMultiArray(
            dataPointer: pointer, shape: shape, dataType: .float32, strides: strides, deallocator: { free($0) })
    }
}
