import Foundation
import MeetingProbeCore
import Testing

@Suite("AudioRingBuffer")
struct AudioRingBufferTests {
    @Test("Preserves FIFO order across wrap-around")
    func wrapAroundOrder() {
        let ring = AudioRingBuffer(capacity: 8, sampleRate: 16_000)
        ring.push([1, 2, 3, 4, 5], hostTimeNs: 1_000)
        let first = ring.pop(maxCount: 3)
        #expect(first?.samples == [1, 2, 3])
        #expect(first?.startHostTimeNs == 1_000)

        // Wraps around the end of the internal 8-sample array.
        ring.push([6, 7, 8, 9, 10], hostTimeNs: 2_000)
        let second = ring.pop()
        #expect(second?.samples == [4, 5, 6, 7, 8, 9, 10])
        #expect(ring.stats().availableSamples == 0)
        #expect(ring.stats().overflowSamples == 0)
    }

    @Test("Drops oldest samples on overflow and counts them explicitly")
    func overflowDropsOldest() {
        let ring = AudioRingBuffer(capacity: 5, sampleRate: 1_000) // 1 ms per sample
        let dropped1 = ring.push([10, 20, 30], hostTimeNs: 10_000_000)
        #expect(dropped1 == 0)

        let dropped2 = ring.push([40, 50, 60, 70], hostTimeNs: 13_000_000)
        #expect(dropped2 == 2)

        let stats = ring.stats()
        #expect(stats.availableSamples == 5)
        #expect(stats.overflowSamples == 2)
        #expect(stats.overflowEvents == 1)

        let popped = ring.pop()
        #expect(popped?.samples == [30, 40, 50, 60, 70])
        #expect(popped?.droppedBeforeThisPop == 2)
        // Oldest sample timestamp advanced by 2 ms (2_000_000 ns).
        #expect(popped?.startHostTimeNs == 12_000_000)
    }

    @Test("Handles single push larger than capacity")
    func pushLargerThanCapacity() {
        let ring = AudioRingBuffer(capacity: 4, sampleRate: 1_000)
        ring.push([1, 2], hostTimeNs: 1_000_000)
        let dropped = ring.push([10, 20, 30, 40, 50, 60], hostTimeNs: 5_000_000)
        #expect(dropped == 4) // 2 previously queued + 2 skipped from new push

        let popped = ring.pop()
        #expect(popped?.samples == [30, 40, 50, 60])
        #expect(popped?.startHostTimeNs == 7_000_000)
    }

    @Test("Empty pop returns nil and stats stay bounded")
    func emptyPop() {
        let ring = AudioRingBuffer(capacity: 16, sampleRate: 16_000)
        #expect(ring.pop() == nil)
        #expect(ring.stats().availableSamples == 0)
        #expect(ring.stats().capacity == 16)
    }
}
