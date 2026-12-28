import Foundation
import Testing
@testable import TransPop

/// Returns a canned response and records the request it was given.
final class StubHTTPClient: HTTPClient {
    var result: Result<(Data, Int), URLError>
    private(set) var lastRequest: URLRequest?

    init(body: String, status: Int = 200) {
        result = .success((Data(body.utf8), status))
    }

    init(error: URLError.Code) {
        result = .failure(URLError(error))
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        lastRequest = request
        let (data, status) = try result.get()
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (data, response)
    }
}

/// Answers each request with a body chosen by `route`, and records the request bodies.
final class RoutingHTTPClient: HTTPClient {
    private let route: (URLRequest) -> String
    private(set) var requestBodies: [String] = []

    init(route: @escaping (URLRequest) -> String) {
        self.route = route
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        requestBodies.append(String(data: request.httpBody ?? Data(), encoding: .utf8) ?? "")
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        return (Data(route(request).utf8), response)
    }
}

/// Real `dj=1` responses recorded on 2026-11-29, trimmed.
enum GtxFixtures {
    static let sentences = #"""
    {"sentences":[{"trans":"C++ & Rust: nhanh. ","orig":"C++ & Rust: fast. ","backend":3},{"trans":"Xin chào thế giới.","orig":"Hello world.","backend":3}],"src":"en","confidence":0.96539634,"spell":{},"ld_result":{"srclangs":["en"]}}
    """#

    static let word = #"""
    {"sentences": [{"trans": "chạy", "orig": "run", "backend": 10}, {"src_translit": "rən"}], "dict": [{"pos": "động từ", "terms": ["đâm xuyên qua", "kinh doanh"], "entry": [{"word": "đâm xuyên qua", "reverse_translation": ["run"], "score": 6.109228e-05}, {"word": "bay màu", "reverse_translation": ["decolour", "run"]}], "base_form": "run", "pos_enum": 2}, {"pos": "danh từ", "terms": ["lạch"], "entry": [{"word": "lạch", "reverse_translation": ["run"]}], "base_form": "run", "pos_enum": 1}], "src": "en", "confidence": 1.0, "definitions": [{"pos": "động từ", "entry": [{"gloss": "move at a speed faster than a walk, never having both or all the feet on the ground at the same time.", "example": "the dog ran across the road"}]}, {"pos": "danh từ", "entry": [{"gloss": "an act or spell of running.", "example": "I usually go for a run in the morning"}, {"gloss": "a journey accomplished or route taken by a vehicle, aircraft, or boat, especially on a regular basis."}]}]}
    """#

    /// Recorded on 2026-12-28.
    static let phrase = #"""
    {"sentences":[{"trans":"đèn giao thông","orig":"traffic light","backend":3},{"src_translit":"ˈtrafik ˌlīt"}],"dict":[{"pos":"danh từ","terms":["đèn đường","đèn giao thông"],"entry":[{"word":"đèn đường","reverse_translation":["traffic light"]},{"word":"đèn giao thông","reverse_translation":["traffic light"]}],"base_form":"traffic light","pos_enum":1}],"src":"en","confidence":1.0,"definitions":[{"pos":"danh từ","entry":[{"gloss":"a set of automatically operated colored lights, typically red, amber, and green, for controlling traffic at road junctions and crosswalks.","definition_id":"m_en_gbus1067560.007"}],"base_form":"traffic light","pos_enum":1}]}
    """#

    static let wordWithoutDictionary = #"""
    {"sentences":[{"trans":"Xin chào","orig":"hello","backend":10},{"src_translit":""}],"src":"en"}
    """#

    static let captcha = """

    <html><head><title>Sorry...</title></head><body>unusual traffic</body></html>
    """
}

struct GtxEndpointTests {
    // MARK: Request

    @Test func sendsTextInFormEncodedPostBody() throws {
        let request = GtxEndpoint.makeRequest(text: "C++ & Rust", from: "auto", to: "vi", timeout: 6)
        #expect(request.httpMethod == "POST")
        #expect(String(data: try #require(request.httpBody), encoding: .utf8) == "q=C%2B%2B%20%26%20Rust")
        #expect(request.value(forHTTPHeaderField: "User-Agent")?.hasPrefix("Mozilla/5.0") == true)
        #expect(request.timeoutInterval == 6)

        let url = try #require(request.url)
        let query = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(query.contains(URLQueryItem(name: "client", value: "gtx")))
        #expect(query.contains(URLQueryItem(name: "sl", value: "auto")))
        #expect(query.contains(URLQueryItem(name: "tl", value: "vi")))
        #expect(query.contains(URLQueryItem(name: "dj", value: "1")))
        #expect(!query.contains(URLQueryItem(name: "dt", value: "bd")))
    }

    @Test func requestsDictionaryDataWhenAsked() throws {
        let request = GtxEndpoint.makeRequest(text: "traffic light", from: "en", to: "vi", timeout: 6, dictionary: true)
        let url = try #require(request.url)
        let query = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        for dt in ["t", "bd", "md", "ex", "rm"] {
            #expect(query.contains(URLQueryItem(name: "dt", value: dt)))
        }
        #expect(query.contains(URLQueryItem(name: "hl", value: "vi")))
    }

    @Test func encodesVietnameseAndReservedCharacters() {
        #expect(GoogleHTTP.formEncode("chạy = a+b?") == "ch%E1%BA%A1y%20%3D%20a%2Bb%3F")
    }

    @Test func detectsSingleWords() {
        #expect(GoogleEngine.isSingleWord("hello"))
        #expect(GoogleEngine.isSingleWord("  chạy \n"))
        #expect(!GoogleEngine.isSingleWord("hello world"))
        #expect(!GoogleEngine.isSingleWord("123"))
        #expect(!GoogleEngine.isSingleWord(String(repeating: "a", count: 41)))
    }

    // MARK: Parsing

    @Test func joinsSentencesAndReportsSource() async throws {
        let translator = GtxEndpoint(client: StubHTTPClient(body: GtxFixtures.sentences))
        let translation = try await translator.translate("C++ & Rust: fast. Hello world.", from: "auto", to: "vi")
        #expect(translation.text == "C++ & Rust: nhanh. Xin chào thế giới.")
        #expect(translation.detectedSource == "en")
        #expect(translation.word == nil)
    }

    @Test func parsesDictionaryDataForAWord() async throws {
        let translator = GtxEndpoint(client: StubHTTPClient(body: GtxFixtures.word))
        let translation = try await translator.translate("run", from: "en", to: "vi")
        // The phonetic element has no `trans` and must not leak into the text.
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

    @Test func parsesDictionaryDataForAPhrase() async throws {
        let translation = try await GtxEndpoint(client: StubHTTPClient(body: GtxFixtures.phrase))
            .translate(" traffic light\n", from: "en", to: "vi")
        let word = try #require(translation.word)
        #expect(word.source == "traffic light")
        #expect(word.phonetic == "ˈtrafik ˌlīt")
        #expect(word.alternatives.map(\.term) == ["đèn đường", "đèn giao thông"])
    }

    /// A Japanese sentence comes with its romanization only: nothing for a dictionary view.
    @Test func romanizationAloneIsNoDictionary() async throws {
        let body = #"{"sentences":[{"trans":"Hôm nay thời tiết đẹp.","orig":"今日は天気がいいです。"},{"src_translit":"Kyō wa tenki ga īdesu."}],"src":"ja"}"#
        let translation = try await GtxEndpoint(client: StubHTTPClient(body: body)).translate("今日は天気がいいです。", from: "ja", to: "vi")
        #expect(translation.word == nil)
    }

    @Test func wordWithoutDictionaryDataHasNoWordInfo() async throws {
        let translator = GtxEndpoint(client: StubHTTPClient(body: GtxFixtures.wordWithoutDictionary))
        let translation = try await translator.translate("hello", from: "en", to: "vi")
        #expect(translation.text == "Xin chào")
        #expect(translation.word == nil)
    }

    // MARK: Errors

    @Test func captchaPageMeansRateLimited() async {
        let translator = GtxEndpoint(client: StubHTTPClient(body: GtxFixtures.captcha))
        await #expect(throws: TranslationError.rateLimited) {
            try await translator.translate("hello", from: "en", to: "vi")
        }
    }

    @Test func status429MeansRateLimited() async {
        let translator = GtxEndpoint(client: StubHTTPClient(body: "", status: 429))
        await #expect(throws: TranslationError.rateLimited) {
            try await translator.translate("hello", from: "en", to: "vi")
        }
    }

    @Test func otherHTTPErrorsAreReported() async {
        let translator = GtxEndpoint(client: StubHTTPClient(body: "", status: 503))
        await #expect(throws: TranslationError.httpStatus(503)) {
            try await translator.translate("hello", from: "en", to: "vi")
        }
    }

    @Test func unexpectedJSONIsReported() async {
        for body in [#"[[["Xin chào","hello"]]]"#, #"{"sentences":[]}"#, "not json"] {
            let translator = GtxEndpoint(client: StubHTTPClient(body: body))
            await #expect(throws: TranslationError.unexpectedResponse) {
                try await translator.translate("hello", from: "en", to: "vi")
            }
        }
    }

    @Test func mapsNetworkErrors() async {
        let cases: [(URLError.Code, TranslationError)] = [
            (.notConnectedToInternet, .offline),
            (.timedOut, .timedOut),
            (.cannotFindHost, .networkFailure),
        ]
        for (code, expected) in cases {
            let translator = GtxEndpoint(client: StubHTTPClient(error: code))
            await #expect(throws: expected) {
                try await translator.translate("hello", from: "en", to: "vi")
            }
        }
    }

    @Test func cancellationIsNotReportedAsAnError() async {
        let translator = GtxEndpoint(client: StubHTTPClient(error: .cancelled))
        await #expect(throws: CancellationError.self) {
            try await translator.translate("hello", from: "en", to: "vi")
        }
    }
}
