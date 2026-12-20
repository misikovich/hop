import Foundation
import Testing
@testable import FreefallApp
@testable import FreefallClient
@testable import FreefallCore

/// Nothing is captured or sent before the disclosure. The agent page used to
/// offer a dry-run first look ("scroll down") on the scripted Demo model, the
/// one session allowed before the consent; both are gone from the UI, so no
/// session at all starts before it.

@MainActor
private func firstRunState() -> (AppState, () -> [String]) {
    let s = onboardingState()
    s.consent = Disclosure.Consent()  // a first run: nothing accepted yet
    s.autoStartBrain = true
    s.brainURL = "ws://127.0.0.1:8765/v1/session"
    var specs: [String] = []
    s.ensureBrain = { [unowned s] _, _ in specs.append(s.brainProviderSpec) }  // never answers: no real brain
    return (s, { specs })
}

@MainActor @Test func everyConnectBeforeTheDisclosureWaitsForIt() {
    let (s, specs) = firstRunState()
    var disclosures = 0
    s.showDisclosure = { disclosures += 1 }
    s.connect()
    #expect(disclosures == 1)
    #expect(s.needsDisclosure)
    #expect(specs().isEmpty)
}

@MainActor @Test func theSelfTestSessionCapturesNothing() {
    var base = SessionConfig()
    base.captureEnabled = true
    base.inputTap = true
    base.flyToTargets = true
    base.speakLive = true
    base.speechKey = { "not-a-key" }
    let quiet = AppState.withoutCapture(base)
    #expect(!quiet.captureEnabled)
    #expect(quiet.blankFrames, "plain gray frames: no screen and no Screen Recording permission")
    #expect(!quiet.inputTap, "no Input Monitoring")
    #expect(!quiet.speakLive)
    #expect(quiet.speech == nil)
    #expect(quiet.speechKey() == nil)
    #expect(!quiet.flyToTargets, "the self-test draws nothing")
}

/// Review of e425cd6c: a brain still running before the consent restarted on a
/// model change and called connect(), which asked for the disclosure, and
/// "I understand" then started a capturing session before the permissions page.
@MainActor @Test func pickingAModelBeforeTheConsentNeitherConnectsNorAsksForTheDisclosure() {
    let (s, specs) = firstRunState()
    var stops = 0
    var running = true
    s.brainIsRunning = { running }
    s.stopOwnBrain = { stops += 1; running = false }
    var disclosures = 0
    s.showDisclosure = { disclosures += 1 }
    s.chooseModel("Anthropic")
    #expect(s.provider == "Anthropic")
    #expect(!s.needsDisclosure)
    #expect(disclosures == 0)
    #expect(specs().isEmpty, "no brain start for the new model before the consent")
    #expect(stops == 1, "a brain left running stops instead")
    #expect(s.session == nil)
}

@MainActor @Test func theAgentPageOffersNoDemoAndNoDryRun() async {
    let (s, _) = firstRunState()
    let entries = await spoken(.agent, s)
    #expect(!entries.contains { $0.label.hasPrefix("See it work first") })
    #expect(!entries.contains { $0.label.contains("Demo") })
}
