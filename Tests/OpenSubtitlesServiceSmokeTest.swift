import Foundation

@main
struct OpenSubtitlesServiceSmokeTest {
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("AirCiller-OpenSubtitles-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        for (title, language, suffix) in [
            ("Example", "spa", ".es.srt"),
            (String(repeating: "한글자막입니다", count: 17), "kor", ".ko.srt"),
            (String(repeating: "🇪🇸", count: 87), "es", ".es.srt"),
            ("A title", "unknown language", ".und.srt"),
        ] {
            let name = OpenSubtitlesService.cachedFileName(
                responseName: title + ".srt", fallbackName: "", fileID: 456, language: language, requestedFormat: "srt")
            precondition(name.decomposedStringWithCanonicalMapping.utf16.count <= 255)
            precondition(name.hasPrefix("online-456-") && name.hasSuffix(suffix))
            let retained = name.dropFirst("online-456-".count).dropLast(suffix.count)
            precondition(!retained.isEmpty && title.hasPrefix(retained))
            if title.count < 50 { precondition(retained == title) }
            try Data("Subtitle".utf8).write(to: root.appendingPathComponent(name), options: .atomic)
        }

        let movie = root.appendingPathComponent("Movie.mkv")
        var data = Data(capacity: OpenSubtitlesFileHasher.minimumFileSize)
        let word = Data([1, 0, 0, 0, 0, 0, 0, 0])
        for _ in 0..<(OpenSubtitlesFileHasher.minimumFileSize / word.count) {
            data.append(word)
        }
        try data.write(to: movie)
        let identity = try OpenSubtitlesFileHasher.identity(for: movie)
        guard
            identity
                == OpenSubtitlesFileIdentity(
                    hash: "0000000000024000",
                    size: UInt64(OpenSubtitlesFileHasher.minimumFileSize)
                )
        else {
            throw NSError(domain: "OpenSubtitlesServiceSmokeTest.Hash", code: 1)
        }

        let search = try OpenSubtitlesService.searchRequest(
            apiKey: "test-key",
            token: "test-token",
            parameters: [
                "query": "My Movie",
                "languages": "es",
                "moviehash": identity.hash,
            ]
        )
        guard
            search.httpMethod == "GET",
            search.value(forHTTPHeaderField: "Api-Key") == "test-key",
            search.value(forHTTPHeaderField: "Authorization") == "Bearer test-token",
            search.value(forHTTPHeaderField: "User-Agent")?.hasPrefix("AirCiller v") == true,
            search.url?.absoluteString.contains("languages=es") == true,
            search.url?.absoluteString.contains("moviehash=0000000000024000") == true,
            search.url?.absoluteString.contains("query=My+Movie") == true
        else {
            throw NSError(domain: "OpenSubtitlesServiceSmokeTest.SearchRequest", code: 2)
        }

        for title in ["A+B", "A B", "2+2 = 4", "A&B + C", "Night Trains S02E03", "Café + té 50%?", "C++", "a%2Bb"] {
            let request = try OpenSubtitlesService.searchRequest(apiKey: "test-key", parameters: ["query": title])
            guard let url = request.url,
                let raw = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery,
                raw.hasPrefix("query="), !raw.contains("&"),
                String(raw.dropFirst("query=".count)).replacingOccurrences(of: "+", with: " ").removingPercentEncoding
                    == title
            else { throw NSError(domain: "OpenSubtitlesServiceSmokeTest.TitleEncoding", code: 10) }
        }

        let download = try OpenSubtitlesService.downloadRequest(
            apiKey: "test-key",
            fileID: 123,
            format: "ass"
        )
        let body = try JSONSerialization.jsonObject(with: download.httpBody ?? Data()) as? [String: Any]
        guard
            download.httpMethod == "POST",
            download.value(forHTTPHeaderField: "Content-Type") == "application/json",
            body?["file_id"] as? Int == 123,
            body?["sub_format"] as? String == "ass"
        else {
            throw NSError(domain: "OpenSubtitlesServiceSmokeTest.DownloadRequest", code: 3)
        }

        let response = Data(
            """
            {
              "data": [
                {
                  "id": "456",
                  "attributes": {
                    "language": "es",
                    "download_count": 900,
                    "hearing_impaired": true,
                    "ratings": 8.5,
                    "from_trusted": true,
                    "foreign_parts_only": false,
                    "ai_translated": null,
                    "machine_translated": false,
                    "release": "Example.WEB-DL",
                    "feature_details": { "title": "Example", "year": 2026 },
                    "files": [
                      { "file_id": 789, "file_name": "Example.es.ass" }
                    ]
                  }
                }
              ]
            }
            """.utf8
        )
        let decoded = try OpenSubtitlesService.decodeSearchResults(
            from: response,
            exactFileMatch: true
        )
        guard
            decoded.count == 1,
            decoded[0].fileID == 789,
            decoded[0].format == "ASS",
            decoded[0].isExactFileMatch,
            decoded[0].isTrusted,
            decoded[0].isHearingImpaired,
            decoded[0].release == "Example.WEB-DL"
        else {
            throw NSError(domain: "OpenSubtitlesServiceSmokeTest.Decode", code: 4)
        }

        let missingSubtitleExtension = OpenSubtitlesSearchResult(
            subtitleID: "456",
            fileID: 790,
            fileName: "Example.1080p.BluRay.x264",
            language: "en",
            title: "Example",
            year: 2026,
            release: "Example.1080p.BluRay.x264",
            downloadCount: 1,
            rating: 0,
            isTrusted: false,
            isHearingImpaired: false,
            isForced: false,
            isMachineTranslated: false,
            isAITranslated: false,
            isExactFileMatch: false
        )
        guard missingSubtitleExtension.format == "SRT",
            missingSubtitleExtension.trackName == "Example.1080p.BluRay.x264"
        else {
            throw NSError(domain: "OpenSubtitlesServiceSmokeTest.UnknownExtension", code: 5)
        }

        let nested = try OpenSubtitlesService.decodeSearchResults(
            from: Data(
                #"""
                {"data":[{"id":"7","attributes":{"files":[
                    {"file_id":1,"file_name":"dir\\subfolder\\Signs\nOnly.VTT"},
                    {"file_id":2,"file_name":"../Caption.ass"},
                    {"file_id":3,"file_name":""}
                ]}}]}
                """#.utf8), exactFileMatch: true)
        precondition(nested.first { $0.fileID == 1 }?.displayFileName == "Signs Only.VTT")
        precondition(nested.first { $0.fileID == 1 }?.format == "VTT")
        precondition(nested.first { $0.fileID == 2 }?.trackName == "Caption")
        precondition(nested.first { $0.fileID == 3 }?.trackName == "OpenSubtitles")

        let unusualResponse = Data(
            """
            {"data":[{"id":"1","attributes":{"ratings":1e100,"download_count":-50,
            "files":[{"file_id":1,"file_name":"A.srt"},{"file_id":1,"file_name":"A.srt"},
            {"file_id":2,"file_name":"B.srt"}]}}]}
            """.utf8
        )
        let unusual = try OpenSubtitlesService.decodeSearchResults(from: unusualResponse, exactFileMatch: false)
        guard unusual.map(\.id) == ["1-1", "1-2"] else {
            throw NSError(domain: "OpenSubtitlesServiceSmokeTest.DuplicateOrExtremeRating", code: 6)
        }

        let filters = OpenSubtitlesSearchPage.Filters("Example", language: "eng")
        let another = OpenSubtitlesSearchPage.Filters("Other", language: "eng")
        let translated = OpenSubtitlesSearchPage.Filters("Example", language: "spa")
        var page = OpenSubtitlesSearchPage(filters: filters, content: .loading(exactFirst: true))
        precondition(page.isObsoleteSearch(for: another) && page.isObsoleteSearch(for: translated))
        precondition(!page.isObsoleteSearch(for: .init(" Example ", language: "eng")))
        let second = unusual[1]
        precondition(page.selection(second.id, for: filters) == nil)
        page.content = .results(.init(results: unusual, usedExactFileMatch: false))
        precondition(!page.isObsoleteSearch(for: another))
        precondition(page.selection(second.id, for: filters) == second)
        precondition(page.selection(nil, for: filters) == nil)
        precondition(page.selection("missing", for: filters) == nil)
        precondition(page.selection(second.id, for: another) == nil)
        precondition(page.selection(second.id, for: translated) == nil)
        precondition(page.selection(second.id, for: .init(" Example ", language: "eng")) == second)
        page.content = .failed("Offline", needsConfiguration: false)
        guard case .idle = page.visible(for: translated), case .failed = page.visible(for: filters) else {
            throw NSError(domain: "OpenSubtitlesServiceSmokeTest.StaleError", code: 7)
        }
        try await checkConfiguration(movie: movie)
        print("OpenSubtitles file hash, requests, results, scoped selection and verified settings: OK")
    }

    private static func checkConfiguration(movie: URL) async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ConfigurationProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let backend = InMemoryConfiguration()
        let service = OpenSubtitlesService(
            credentialStore: OpenSubtitlesCredentialStore(backend: backend), session: session)
        func account(_ key: String, password: String = "fixture") -> OpenSubtitlesCredentials {
            .init(apiKey: key, username: "test", password: password)
        }
        let saved = account("valid")
        let allowance = try await service.checkAndSave(account(" valid "))
        precondition(allowance == 8 && backend.credentials() == saved)
        for draft in [
            account("valid", password: "changed"), account("missing-token"), account("empty"),
            account("backend-error"), account("incomplete", password: ""),
        ] {
            do {
                _ = try await service.checkAndSave(draft)
                preconditionFailure("An unverified configuration replaced the saved one")
            } catch is OpenSubtitlesError {}
            precondition(backend.credentials() == saved)
        }
        let guest = OpenSubtitlesCredentials(apiKey: "guest", username: "", password: "")
        let guestAllowance = try await service.checkAndSave(guest)
        precondition(guestAllowance == nil && backend.credentials() == guest)
        // A matched fingerprint must never send the local filename. Only
        // the title fallback and an explicit Search receive the edited text.
        let exact = try await service.search(videoURL: movie, query: "Private", preferredLanguage: "spa")
        precondition(exact.usedExactFileMatch && exact.results.first?.fileID == 7)
        let query = " Night Trains + S02E03 "
        let fallback = try await service.search(videoURL: movie, query: query, preferredLanguage: "eng")
        let manual = try await service.searchByName(query: query, preferredLanguage: "eng")
        precondition(!fallback.usedExactFileMatch && fallback.results.first?.fileID == 7 && manual == fallback)
        try await service.removeCredentials()
        precondition(backend.credentials() == nil)
    }
}

private final class InMemoryConfiguration: OpenSubtitlesCredentialBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var value: OpenSubtitlesCredentials?

    func credentials() -> OpenSubtitlesCredentials? { lock.withLock { value } }
    func storeCredentials(_ credentials: OpenSubtitlesCredentials) { lock.withLock { value = credentials } }
    func removeCredentials() { lock.withLock { value = nil } }
}

private final class ConfigurationProtocol: URLProtocol, @unchecked Sendable {
    static let successfulLogin = FirstLogin()

    final class FirstLogin: @unchecked Sendable {
        private let lock = NSLock()
        private var attempted = false
        func consume() -> Bool {
            lock.withLock {
                defer { attempted = true }
                return !attempted
            }
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let key = request.value(forHTTPHeaderField: "Api-Key") else {
            preconditionFailure("Unexpected request")
        }
        let login = url.path.hasSuffix("/login")
        precondition(key != "incomplete" && !(key == "guest" && login))
        // The second login with the same account has an invalid replacement password.
        let denied = login ? (key == "valid" && !Self.successfulLogin.consume()) : key == "backend-error"
        let status = denied ? 401 : 200
        let body: String
        if url.lastPathComponent == "subtitles" {
            let query = url.query(percentEncoded: true) ?? ""
            let fingerprint = query.contains("moviehash=0000000000024000")
            let spanish = query.contains("languages=es")
            precondition(key == "guest" && !query.contains("Private") && !query.contains("Movie"))
            if fingerprint {
                precondition(!query.contains("query=") && query.contains("moviebytesize=131072"))
            } else {
                precondition(!spanish && query.contains("query=Night+Trains+%2B+S02E03"))
            }
            if !spanish { precondition(query.contains("languages=en")) }
            let hit = #"{"data":[{"id":"7","attributes":{"files":[{"file_id":7,"file_name":"Dialogues.srt"}]}}]}"#
            body = fingerprint && !spanish ? #"{"data":[]}"# : hit
        } else if login {
            body =
                key == "missing-token"
                ? #"{"token":"","user":{}}"# : #"{"token":"temporary","user":{"allowed_downloads":8}}"#
        } else {
            body = key == "empty" ? #"{"data":[]}"# : #"{"data":[{}]}"#
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
