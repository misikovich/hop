import Testing
@testable import FreefallCore

/// The on-device speech fallback sends nothing, so it never adds a company.
@Suite struct OnDeviceSpeechDisclosureTests {
    @Test func appleSpeechIsNeverARecipient() {
        #expect(!Disclosure.recipients(provider: "OpenAI", model: nil, liveProvider: nil, openAIKey: true).contains("Apple"))
    }
}
