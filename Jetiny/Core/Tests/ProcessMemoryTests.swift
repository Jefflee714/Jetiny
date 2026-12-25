import Testing
import Foundation
@testable import Jetiny

/// Tests for the memory reading the batch runner and the animation outputs act on.
///
/// The amounts are large on purpose: other tests run in the same process at the
/// same time, and what they allocate must not be able to decide the outcome. The
/// two in here would, so they take turns.
@Suite(.serialized)
struct ProcessMemoryTests {

    private static let blockSize = 768 * 1_048_576
    private static let blockMB = 768.0

    /// Memory straight from the system, every page written to so that it counts.
    private func withTouchedBlock(_ body: (UnsafeMutableRawPointer) -> Void) throws {
        let block = mmap(nil, Self.blockSize, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0)
        let pointer = try #require(block != MAP_FAILED ? block : nil)
        defer { munmap(pointer, Self.blockSize) }
        memset(pointer, 1, Self.blockSize)
        body(pointer)
    }

    @Test("Memory in use is counted")
    func usedMemoryIsCounted() throws {
        let before = ProcessMemory.usedMB()
        #expect(before > 0)
        try withTouchedBlock { _ in
            #expect(ProcessMemory.usedMB() - before > Self.blockMB / 2)
        }
    }

    @Test("Memory handed back to the system is no longer counted")
    func returnedMemoryIsNotCounted() throws {
        try withTouchedBlock { pointer in
            let inUse = ProcessMemory.usedMB()
            // What the allocator does with a large block that has been freed: the
            // address range stays, the system may take the pages whenever it likes.
            #expect(madvise(pointer, Self.blockSize, MADV_FREE_REUSABLE) == 0)
            #expect(inUse - ProcessMemory.usedMB() > Self.blockMB / 2)
        }
    }
}
