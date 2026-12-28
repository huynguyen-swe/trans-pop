import Foundation
import Synchronization
import Testing
@testable import TransPop

/// Real `translate-pa` answers recorded on 2026-12-10, trimmed.
enum TranslatePaFixtures {
    static let sentence = #"""
    {"translation":"Công ty Apple","detectedLanguages":{"srclangs":["en"],"srclangsConfidences":[1],"extendedSrclangs":["en"]},"sourceLanguage":"en"}
    """#

    static let word = #"""
    {"translation":"chạy","bilingualDictionary":[{"pos":"động từ","entry":[{"word":"đâm xuyên qua","reverseTranslation":["run"],"score":6.109228e-05},{"word":"bay màu","reverseTranslation":["decolour","run"]}],"baseForm":"run","posEnum":2},{"pos":"danh từ","entry":[{"word":"lạch","reverseTranslation":["run"]}],"baseForm":"run","posEnum":1}],"detectedLanguages":{"srclangs":["en"]},"sourceLanguage":"en","sourceTransliteration":"rən","definitions":[{"pos":"động từ","entry":[{"gloss":"move at a speed faster than a walk, never having both or all the feet on the ground at the same time.","definitionId":"m_en_gbus0888500.013","example":"the dog ran across the road"}],"baseForm":"run","posEnum":2},{"pos":"danh từ","entry":[{"gloss":"an act or spell of running.","definitionId":"m_en_gbus0888500.088","example":"I usually go for a run in the morning"},{"gloss":"a journey accomplished or route taken by a vehicle, aircraft, or boat, especially on a regular basis.","definitionId":"m_en_gbus0888500.096"}],"baseForm":"run","posEnum":1}],"sourceExamples":{"example":[{"text":"the dog <b>ran</b> across the road","sourceType":3}]}}
    """#

    /// Recorded on 2026-12-28.
    static let phrase = #"""
    {"translation":"đèn giao thông","bilingualDictionary":[{"pos":"danh từ","entry":[{"word":"đèn đường","reverseTranslation":["traffic light"]},{"word":"đèn giao thông","reverseTranslation":["traffic light"]}],"baseForm":"traffic light","posEnum":1}],"detectedLanguages":{"srclangs":["en"]},"sourceLanguage":"en","sourceTransliteration":"ˈtrafik ˌlīt","definitions":[{"pos":"danh từ","entry":[{"gloss":"a set of automatically operated colored lights, typically red, amber, and green, for controlling traffic at road junctions and crosswalks.","definitionId":"m_en_gbus1067560.007"}],"baseForm":"traffic light","posEnum":1}]}
    """#

    static let wordWithoutDictionary = #"""
    {"translation":"qwzx","detectedLanguages":{"srclangs":["en"],"srclangsConfidences":[0.5547764],"extendedSrclangs":["en"]},"sourceLanguage":"en"}
    """#

    static let phonetic = #"""
    {"detectedLanguages":{"srclangs":["en"]},"sourceLanguage":"en","sourceTransliteration":"flôr"}
    """#

    static let invalidKey = #"""
    {"error":{"code":400,"message":"API key not valid. Please pass a valid API key.","status":"INVALID_ARGUMENT","details":[{"@type":"type.googleapis.com/google.rpc.ErrorInfo","reason":"API_KEY_INVALID","domain":"googleapis.com"}]}}
    """#

    static let invalidParameter = #"""
    {"error":{"code":400,"message":"Invalid value at 'data_types' (type.googleapis.com/translating.frontend.TranslateDataType), \"EXAMPLES\"","status":"INVALID_ARGUMENT"}}
    """#
}

struct TranslatePaEndpointTests {
    private static let key = "test-key"

    private func endpoint(_ body: String, status: Int = 200) -> TranslatePaEndpoint {
        TranslatePaEndpoint(client: StubHTTPClient(body: body, status: status), key: Self.key)
    }

    private func fields(_ request: URLRequest) throws -> [String] {
        try #require(request.httpBody.flatMap { String(data: $0, encoding: .utf8) }).components(separatedBy: "&")
    }

    // MARK: Request

    @Test func sendsTheTextInTheBodyAndTheKeyInAHeader() throws {
        let request = TranslatePaEndpoint.makeRequest(text: "C++ & Rust", from: "auto", to: "vi", timeout: 6, key: Self.key)
        #expect(request.url == TranslatePaEndpoint.url)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "X-HTTP-Method-Override") == "GET")
        #expect(request.value(forHTTPHeaderField: "X-Goog-Api-Key") == Self.key)
        #expect(request.value(forHTTPHeaderField: "User-Agent")?.hasPrefix("Mozilla/5.0") == true)
        #expect(request.timeoutInterval == 6)
        #expect(try fields(request) == ["params.client=gtx", "query.source_language=auto", "query.target_language=vi",
                                        "data_types=TRANSLATION", "query.text=C%2B%2B%20%26%20Rust"])
    }

    @Test func asksForDictionaryDataWhenWanted() throws {
        let request = TranslatePaEndpoint.makeRequest(text: "traffic light", from: "en", to: "vi", timeout: 6, key: Self.key,
                                                      dictionary: true)
        let fields = try fields(request)
        for field in ["data_types=TRANSLATION", "query.display_language=vi", "data_types=BILINGUAL_DICTIONARY_FULL",
                      "data_types=MONOLINGUAL_DEFINITIONS", "data_types=EXAMPLE_SENTENCES_SOURCE", "data_types=ROMANIZATION_SOURCE"] {
            #expect(fields.contains(field))
        }
    }

    @Test func phoneticRequestAsksOnlyForTheTransliteration() throws {
        let request = TranslatePaEndpoint.makeRequest(text: "floor", from: "auto", to: "vi", timeout: 6, key: Self.key, phoneticOnly: true)
        #expect(try fields(request).filter { $0.hasPrefix("data_types=") } == ["data_types=ROMANIZATION_SOURCE"])
    }

    // MARK: Response

    @Test func readsTheTranslationAndSource() async throws {
        let translation = try await endpoint(TranslatePaFixtures.sentence).translate("Apple company", from: "auto", to: "vi")
        #expect(translation == Translation(text: "Công ty Apple", detectedSource: "en", word: nil))
    }

    @Test func readsDictionaryDataForAWord() async throws {
        let translation = try await endpoint(TranslatePaFixtures.word).translate("run", from: "en", to: "vi")
        #expect(translation.text == "chạy")
        let word = try #require(translation.word)
        #expect(word.source == "run")
        #expect(word.phonetic == "rən")
        #expect(word.alternatives.count == 3)
        #expect(word.alternatives[1] == .init(term: "bay màu", partOfSpeech: "động từ", backTranslations: ["decolour", "run"]))
        #expect(word.alternatives[2].partOfSpeech == "danh từ")
        #expect(word.definitions.count == 3)
        #expect(word.definitions[0].example == "the dog ran across the road")
        #expect(word.definitions[2].example == nil)
    }

    @Test func readsDictionaryDataForAPhrase() async throws {
        let translation = try await endpoint(TranslatePaFixtures.phrase).translate("traffic light", from: "en", to: "vi")
        let word = try #require(translation.word)
        #expect(word.source == "traffic light")
        #expect(word.phonetic == "ˈtrafik ˌlīt")
        #expect(word.alternatives.map(\.term) == ["đèn đường", "đèn giao thông"])
        #expect(word.definitions.count == 1)
    }

    /// A Japanese sentence comes with its romanization only: nothing for a dictionary view.
    @Test func romanizationAloneIsNoDictionary() async throws {
        let body = #"{"translation":"Hôm nay thời tiết đẹp.","sourceLanguage":"ja","sourceTransliteration":"Kyō wa tenki ga īdesu."}"#
        #expect(try await endpoint(body).translate("今日は天気がいいです。", from: "ja", to: "vi").word == nil)
    }

    @Test func wordWithoutDictionaryDataHasNoWordInfo() async throws {
        let translation = try await endpoint(TranslatePaFixtures.wordWithoutDictionary).translate("qwzx", from: "auto", to: "vi")
        #expect(translation.text == "qwzx")
        #expect(translation.word == nil)
    }

    @Test func readsPhonetics() async {
        #expect(await endpoint(TranslatePaFixtures.phonetic).phonetic(of: "floor", from: "auto", to: "vi") == "flôr")
        #expect(await endpoint("", status: 503).phonetic(of: "floor", from: "auto", to: "vi") == nil)
    }

    @Test func emptyOrMissingTranslationIsUnexpected() async {
        for body in [#"{"sourceLanguage":"en"}"#, #"{"translation":"  "}"#, "not json"] {
            await #expect(throws: TranslationError.unexpectedResponse) {
                try await endpoint(body).translate("hello", from: "en", to: "vi")
            }
        }
    }

    @Test func keepsTheSourceLineBreaks() {
        let source = "Steps:\n1. Open the app.\n2. Press the key.\n\nThen wait."
        let translated = "Các bước:\n1. Mở ứng dụng.\n\n2. Nhấn phím.\n\nSau đó chờ."
        #expect(TranslatePaResponse.keepingLineBreaks(of: source, in: translated)
                == "Các bước:\n1. Mở ứng dụng.\n2. Nhấn phím.\n\nSau đó chờ.")
    }

    @Test func leavesLineBreaksAloneWhenTheLinesDontMatch() {
        #expect(TranslatePaResponse.keepingLineBreaks(of: "One.\nTwo.", in: "Một. Hai.") == "Một. Hai.")
        #expect(TranslatePaResponse.keepingLineBreaks(of: "One.", in: "Một.\n\nHai.") == "Một.\n\nHai.")
    }

    // MARK: Errors

    @Test func rejectedKeyIsItsOwnError() async {
        for (body, status) in [(TranslatePaFixtures.invalidKey, 400), ("", 401), ("", 403)] {
            await #expect(throws: TranslatePaError.keyRejected) {
                try await endpoint(body, status: status).translate("hello", from: "en", to: "vi")
            }
        }
    }

    @Test func otherStatusesAreReported() async {
        let cases: [(String, Int, TranslationError)] = [
            (TranslatePaFixtures.invalidParameter, 400, .httpStatus(400)), ("", 429, .rateLimited), ("", 503, .httpStatus(503)),
        ]
        for (body, status, expected) in cases {
            await #expect(throws: expected) {
                try await endpoint(body, status: status).translate("hello", from: "en", to: "vi")
            }
        }
    }

    @Test func mapsNetworkErrors() async {
        let offline = TranslatePaEndpoint(client: StubHTTPClient(error: .notConnectedToInternet), key: Self.key)
        await #expect(throws: TranslationError.offline) {
            try await offline.translate("hello", from: "en", to: "vi")
        }
        let cancelled = TranslatePaEndpoint(client: StubHTTPClient(error: .cancelled), key: Self.key)
        await #expect(throws: CancellationError.self) {
            try await cancelled.translate("hello", from: "en", to: "vi")
        }
    }
}

/// An endpoint answering from a closure, counting its calls.
final class StubEndpoint: GoogleEndpoint {
    let kind: GoogleEndpointKind
    private let answer: (String) throws -> Translation
    private let phoneticAnswer: String?
    private(set) var calls: [String] = []
    private(set) var phoneticCalls: [String] = []
    private(set) var dictionaryCalls: [Bool] = []

    init(_ kind: GoogleEndpointKind, phonetic: String? = nil, answer: @escaping (String) throws -> Translation) {
        self.kind = kind
        self.phoneticAnswer = phonetic
        self.answer = answer
    }

    func translate(_ text: String, from: String, to: String, dictionary: Bool) async throws -> Translation {
        calls.append(text)
        dictionaryCalls.append(dictionary)
        return try answer(text)
    }

    func phonetic(of word: String, from: String, to: String) async -> String? {
        phoneticCalls.append(word)
        return phoneticAnswer
    }
}

/// A clock the test moves by hand.
nonisolated final class TestClock: @unchecked Sendable {
    var date = Date(timeIntervalSince1970: 1_800_000_000)
}

struct GoogleEngineTests {
    private static let word = WordInfo(source: "run", phonetic: nil,
                                       alternatives: [.init(term: "chạy", partOfSpeech: "động từ", backTranslations: ["run"])],
                                       definitions: [])

    private func answering(_ kind: GoogleEndpointKind, phonetic: String? = nil) -> StubEndpoint {
        StubEndpoint(kind, phonetic: phonetic) { text in
            Translation(text: "\(kind.rawValue): \(text)", detectedSource: "en",
                        word: Self.word)
        }
    }

    private func failing(_ error: Error) -> StubEndpoint {
        StubEndpoint(.translatePa) { _ in throw error }
    }

    private func engine(_ translatePa: StubEndpoint, _ gtx: StubEndpoint,
                        state: GoogleEndpointState = GoogleEndpointState(), clock: TestClock = TestClock(),
                        onKeyRejected: @escaping @Sendable () -> Void = {}) -> GoogleEngine {
        GoogleEngine(translatePa: translatePa, gtx: gtx, state: state, now: { clock.date }, onKeyRejected: onKeyRejected)
    }

    @Test func translatePaAnswersWhenItWorks() async throws {
        let gtx = answering(.gtx)
        let result = try await engine(answering(.translatePa), gtx).translateReportingEndpoint("Apple company", from: "auto", to: "vi")
        #expect(result.translation.text == "translate-pa: Apple company")
        #expect(result.endpoint == .translatePa)
        #expect(gtx.calls.isEmpty)
    }

    @Test func failuresAtGoogleFallBackToGtx() async throws {
        let errors: [Error] = [TranslationError.rateLimited, TranslationError.httpStatus(500),
                               TranslationError.unexpectedResponse, TranslationError.networkFailure]
        for error in errors {
            let state = GoogleEndpointState()
            let engine = engine(failing(error), answering(.gtx), state: state)
            let result = try await engine.translateReportingEndpoint("Apple company", from: "auto", to: "vi")
            #expect(result.translation.text == "gtx: Apple company")
            #expect(result.endpoint == .gtx)
            #expect(state.usesTranslatePa(at: TestClock().date))
        }
    }

    @Test func offlineTimeoutAndCancellationDontTryGtx() async {
        let errors: [Error] = [TranslationError.offline, TranslationError.timedOut, CancellationError()]
        for error in errors {
            let gtx = answering(.gtx)
            await #expect(throws: (any Error).self) {
                try await engine(failing(error), gtx).translate("Apple company", from: "auto", to: "vi")
            }
            #expect(gtx.calls.isEmpty)
        }
    }

    @Test func whenBothFailGtxsErrorIsShown() async {
        let gtx = StubEndpoint(.gtx) { _ in throw TranslationError.httpStatus(503) }
        await #expect(throws: TranslationError.httpStatus(503)) {
            try await engine(failing(TranslationError.rateLimited), gtx).translate("Apple company", from: "auto", to: "vi")
        }
    }

    @Test func rejectedKeyMeansGtxForAWeek() async throws {
        let clock = TestClock()
        let translatePa = failing(TranslatePaError.keyRejected)
        let engine = engine(translatePa, answering(.gtx), clock: clock)

        #expect(try await engine.translateReportingEndpoint("one", from: "auto", to: "vi").endpoint == .gtx)
        clock.date += GoogleEndpointState.gtxOnlyAfterRejectedKey - 1
        #expect(try await engine.translateReportingEndpoint("two", from: "auto", to: "vi").endpoint == .gtx)
        #expect(translatePa.calls == ["one"])

        clock.date += 1
        _ = try await engine.translate("three", from: "auto", to: "vi")
        #expect(translatePa.calls == ["one", "three"])
    }

    /// The app checks for updates when the key is rejected: once, not on every translation of the gtx week.
    @Test func aRejectedKeyIsReportedOncePerGtxWeek() async throws {
        let clock = TestClock()
        let reports = Mutex(0)
        let engine = engine(failing(TranslatePaError.keyRejected), answering(.gtx), clock: clock,
                            onKeyRejected: { reports.withLock { $0 += 1 } })
        _ = try await engine.translate("one", from: "auto", to: "vi")
        _ = try await engine.translate("two", from: "auto", to: "vi")
        #expect(reports.withLock { $0 } == 1)
        // After the week translate-pa is tried again; rejected again, it is reported again.
        clock.date += GoogleEndpointState.gtxOnlyAfterRejectedKey
        _ = try await engine.translate("three", from: "auto", to: "vi")
        #expect(reports.withLock { $0 } == 2)
    }

    @Test func otherFailuresAreNotReportedAsARejectedKey() async throws {
        let reports = Mutex(0)
        let engine = engine(failing(TranslationError.httpStatus(500)), answering(.gtx),
                            onKeyRejected: { reports.withLock { $0 += 1 } })
        _ = try await engine.translate("one", from: "auto", to: "vi")
        #expect(reports.withLock { $0 } == 0)
    }

    /// Requests in flight together can all be rejected; only the first starts the week.
    @Test func onlyTheFirstOfSeveralRejectionsStartsTheWeek() {
        let state = GoogleEndpointState()
        let date = TestClock().date
        #expect(state.keyRejected(at: date))
        #expect(!state.keyRejected(at: date + 1))
        #expect(!state.usesTranslatePa(at: date + 2))
    }

    @Test func capitalizedWordGetsPhoneticsFromTheSameEndpoint() async throws {
        let translatePa = answering(.translatePa, phonetic: "flôr")
        let gtx = answering(.gtx, phonetic: "gtx")
        let translation = try await engine(translatePa, gtx).translate("Floor", from: "auto", to: "vi")
        #expect(translation.word?.phonetic == "flôr")
        #expect(translatePa.phoneticCalls == ["floor"])
        #expect(gtx.calls.isEmpty && gtx.phoneticCalls.isEmpty)

        let fallback = answering(.gtx, phonetic: "flôr")
        let fromGtx = try await engine(failing(TranslationError.rateLimited), fallback).translate("Floor", from: "auto", to: "vi")
        #expect(fromGtx.word?.phonetic == "flôr")
        #expect(fallback.phoneticCalls == ["floor"])
    }

    @Test func lowercaseWordNeedsOnlyOneRequest() async throws {
        let translatePa = answering(.translatePa, phonetic: "rən")
        _ = try await engine(translatePa, answering(.gtx)).translate("run", from: "en", to: "vi")
        #expect(translatePa.calls == ["run"])
        #expect(translatePa.phoneticCalls.isEmpty)
    }

    /// Phrases stay at one request, capitalized or not (plan 17).
    @Test func capitalizedPhraseNeedsOnlyOneRequest() async throws {
        let translatePa = answering(.translatePa, phonetic: "ˈtrafik ˌlīt")
        let translation = try await engine(translatePa, answering(.gtx)).translate("Traffic light", from: "en", to: "vi")
        #expect(translation.word != nil)
        #expect(translatePa.calls == ["Traffic light"])
        #expect(translatePa.phoneticCalls.isEmpty)
    }

    @Test func bothEndpointsAreAskedForTheDictionaryOnlyWhenWanted() async throws {
        for dictionary in [true, false] {
            let refused = failing(TranslationError.rateLimited), gtx = answering(.gtx)
            _ = try await engine(refused, gtx).translate("hello world", from: "en", to: "vi", dictionary: dictionary)
            #expect(refused.dictionaryCalls == [dictionary])
            #expect(gtx.dictionaryCalls == [dictionary])
        }
    }

    @Test func dictionaryGoesThroughTheSameEndpoints() async throws {
        #expect(try await engine(answering(.translatePa), answering(.gtx)).dictionary(for: "run", from: "en", to: "vi") == Self.word)
        let gtx = answering(.gtx)
        #expect(try await engine(failing(TranslationError.rateLimited), gtx).dictionary(for: "run", from: "en", to: "vi") == Self.word)
        #expect(gtx.calls == ["run"])
    }
}
