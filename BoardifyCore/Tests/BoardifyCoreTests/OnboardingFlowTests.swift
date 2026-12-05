import Foundation
import Testing
@testable import BoardifyCore

struct OnboardingFlowTests {
    @Test("the onboarding starts on the welcome page without a way back")
    func startsOnWelcome() {
        let flow = OnboardingFlow()

        #expect(flow.page == .welcome)
        #expect(flow.pageNumber == 1)
        #expect(flow.pageCount == 5)
        #expect(flow.canGoBack == false)
        #expect(flow.canSkip)
        #expect(flow.isLastPage == false)
    }

    @Test("next walks through all five pages and stops on the profile page")
    func nextStopsOnTheProfilePage() {
        var flow = OnboardingFlow()
        var visited = [flow.page]
        for _ in 0..<6 {
            flow.next()
            visited.append(flow.page)
        }

        #expect(visited.prefix(5) == [.welcome, .projects, .today, .notesAndCalendar, .profile])
        #expect(flow.page == .profile)
        #expect(flow.isLastPage)
        #expect(flow.canSkip == false)
    }

    @Test("back returns one page and stops on the welcome page")
    func backStopsOnWelcome() {
        var flow = OnboardingFlow(page: .today)

        flow.back()
        #expect(flow.page == .projects)
        flow.back()
        flow.back()
        #expect(flow.page == .welcome)
    }

    @Test("skipping leads to the profile page, never past it")
    func skipLeadsToTheProfilePage() {
        var flow = OnboardingFlow(page: .projects)

        flow.skip()

        #expect(flow.page == .profile)
        #expect(flow.canGoBack)
    }

    @Test("the reset argument forgets the completion, and only when it says YES")
    func resetArgumentForgetsTheCompletion() throws {
        let suite = "OnboardingFlowTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: OnboardingFlow.completedDefaultsKey)

        OnboardingFlow.resetIfRequested(arguments: ["app"], defaults: defaults)
        OnboardingFlow.resetIfRequested(arguments: ["app", "-BoardifyResetOnboarding", "NO"], defaults: defaults)
        OnboardingFlow.resetIfRequested(arguments: ["app", "-BoardifyResetOnboarding"], defaults: defaults)
        #expect(defaults.bool(forKey: OnboardingFlow.completedDefaultsKey))

        OnboardingFlow.resetIfRequested(arguments: ["app", "-BoardifyResetOnboarding", "YES"], defaults: defaults)
        #expect(defaults.object(forKey: OnboardingFlow.completedDefaultsKey) == nil)
    }
}
