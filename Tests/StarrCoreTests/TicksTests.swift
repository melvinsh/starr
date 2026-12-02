import Testing
@testable import StarrCore

struct TicksTests {
  @Test func fromSeconds() {
    #expect(Ticks.FromSeconds(0) == 0)
    #expect(Ticks.FromSeconds(1.5) == 15_000_000)
    #expect(Ticks.FromSeconds(-2) == 0)
  }

  @Test func toSeconds() {
    #expect(Ticks.ToSeconds(15_000_000) == 1.5)
    #expect(Ticks.ToSeconds(-1) == 0)
  }
}
