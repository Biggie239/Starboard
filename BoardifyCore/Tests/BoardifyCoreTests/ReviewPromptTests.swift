import Foundation
import Testing
@testable import BoardifyCore

@MainActor
struct ReviewPromptTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let day: TimeInterval = 24 * 60 * 60

    private func controller(
        store: MemoryReviewPromptStore,
        version: String = "1.1",
        at date: Date
    ) -> ReviewPromptController {
        ReviewPromptController(store: store, appVersion: version, now: { date })
    }

    @Test("the first use is remembered once and not moved by a later start")
    func firstUseIsKept() {
        let store = MemoryReviewPromptStore()
        _ = controller(store: store, at: start)
        _ = controller(store: store, at: start.addingTimeInterval(10 * day))
        #expect(store.state.firstUseAt == start)
    }

    @Test("five completions after three days ask once")
    func asksAfterFiveCompletionsAndThreeDays() {
        let store = MemoryReviewPromptStore(state: ReviewPromptState(firstUseAt: start, firstUseVersion: "1.1"))
        let prompt = controller(store: store, at: start.addingTimeInterval(3 * day))
        for _ in 1..<ReviewPromptPolicy.completionsBeforeRequest {
            prompt.taskWasCompleted()
            #expect(prompt.isRequestPending == false)
        }
        prompt.taskWasCompleted()
        #expect(prompt.isRequestPending)
        #expect(store.state.lastRequestedVersion == "1.1")
        #expect(store.state.completionsSinceRequest == 0)
    }

    @Test("in the first three days no request, but the completions count")
    func waitsForTheFirstDays() {
        let store = MemoryReviewPromptStore(state: ReviewPromptState(firstUseAt: start, firstUseVersion: "1.1"))
        let early = controller(store: store, at: start.addingTimeInterval(3 * day - 1))
        for _ in 0..<8 { early.taskWasCompleted() }
        #expect(early.isRequestPending == false)
        #expect(store.state.completionsSinceRequest == 8)

        let later = controller(store: store, at: start.addingTimeInterval(3 * day))
        later.taskWasCompleted()
        #expect(later.isRequestPending)
    }

    @Test("the same version never asks twice")
    func oncePerVersion() {
        let store = MemoryReviewPromptStore(state: ReviewPromptState(
            firstUseAt: start, firstUseVersion: "1.1", lastRequestedVersion: "1.1"
        ))
        let same = controller(store: store, at: start.addingTimeInterval(30 * day))
        for _ in 0..<20 { same.taskWasCompleted() }
        #expect(same.isRequestPending == false)
    }

    @Test("a new version waits its own three days, even with enough completions")
    func newVersionStartsItsOwnWait() {
        let updateDay = start.addingTimeInterval(30 * day)
        for lastRequested in ["1.1", nil] as [String?] {
            let store = MemoryReviewPromptStore(state: ReviewPromptState(
                firstUseAt: start, firstUseVersion: "1.1",
                completionsSinceRequest: 7, lastRequestedVersion: lastRequested
            ))
            let updated = controller(store: store, version: "1.2", at: updateDay)
            #expect(store.state.firstUseAt == updateDay)
            #expect(store.state.firstUseVersion == "1.2")
            updated.taskWasCompleted()
            #expect(updated.isRequestPending == false)

            let almost = controller(store: store, version: "1.2", at: updateDay.addingTimeInterval(3 * day - 1))
            #expect(store.state.firstUseAt == updateDay)
            almost.taskWasCompleted()
            #expect(almost.isRequestPending == false)

            let after = controller(store: store, version: "1.2", at: updateDay.addingTimeInterval(3 * day))
            after.taskWasCompleted()
            #expect(after.isRequestPending)
        }
    }

    @Test("a handled request is no longer pending")
    func handledRequestEnds() {
        let store = MemoryReviewPromptStore(state: ReviewPromptState(firstUseAt: start, firstUseVersion: "1.1", completionsSinceRequest: 4))
        let prompt = controller(store: store, at: start.addingTimeInterval(5 * day))
        prompt.taskWasCompleted()
        #expect(prompt.isRequestPending)
        prompt.requestWasHandled()
        #expect(prompt.isRequestPending == false)
        prompt.taskWasCompleted()
        #expect(prompt.isRequestPending == false)
    }

    @Test("the defaults store keeps all four values")
    func defaultsRoundTrip() throws {
        let suite = "ReviewPromptTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = UserDefaultsReviewPromptStore(defaults: defaults)
        #expect(store.state == ReviewPromptState())

        let state = ReviewPromptState(firstUseAt: start, firstUseVersion: "1.1", completionsSinceRequest: 3, lastRequestedVersion: "1.1")
        store.state = state
        #expect(UserDefaultsReviewPromptStore(defaults: defaults).state == state)
    }
}
