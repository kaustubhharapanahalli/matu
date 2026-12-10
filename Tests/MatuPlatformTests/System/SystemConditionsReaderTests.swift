import Foundation
import Testing
@testable import MatuPlatform

@Suite("System conditions reader")
struct SystemConditionsReaderTests {
    @Test("Free memory counts free, inactive, speculative and purgeable pages, and nothing else")
    func arithmetic() {
        let pages = MemoryPages(free: 10, inactive: 20, speculative: 3, purgeable: 7, pageSize: 16_384)
        #expect(pages.availableBytes == 40 * 16_384)
    }

    @Test("Guard: counts are added in 64 bits, so a large Mac never overflows")
    func noOverflow() {
        let pages = MemoryPages(free: .max, inactive: .max, speculative: 0, purgeable: 0, pageSize: 16_384)
        #expect(pages.availableBytes == 2 * UInt64(UInt32.max) * 16_384)
    }

    @Test("Functional: this Mac reports free memory between zero and its physical memory, and an idle time")
    func live() throws {
        let reader = SystemConditionsReader()
        let available = try #require(reader.availableMemory())
        #expect(available > 0)
        #expect(available <= ProcessInfo.processInfo.physicalMemory)
        #expect(reader.idleSeconds() >= 0)
    }
}
