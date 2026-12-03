import Testing
@testable import MatuPlatform

@Suite("Platform target") struct PlatformTargetTests {
    @Test("Target builds and links") func links() { #expect(Bool(true)) }
}
