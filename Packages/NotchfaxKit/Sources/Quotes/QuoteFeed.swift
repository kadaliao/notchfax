import Foundation

/// Where quotes come from: the file shipped inside the app, and a newer copy of the same
/// file read from the repository, so new quotes arrive without a release.
///
/// The download is the bundled file's own path on the `main` branch. It is fetched at most
/// once a day, with nothing in the request but a generic user agent; it is accepted only
/// if it passes `QuoteBook.decode`, and kept in Application Support. Whichever of the
/// bundled and the kept copy has the higher `version` is used. Any failure leaves things
/// as they were.
enum QuoteFeed {
    static let defaultURL = URL(string: "https://raw.githubusercontent.com/kadaliao/notchfax/main/Packages/NotchfaxKit/Sources/Quotes/Resources/quotes.json")!
    static let refreshInterval: TimeInterval = 24 * 3600
    static let timeout: TimeInterval = 10

    /// The file shipped with this build.
    static func bundled() -> QuoteBook? {
        guard let url = Bundle.module.url(forResource: "quotes", withExtension: "json"),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return try? QuoteBook.decode(data)
    }

    /// The newer of two books; the bundled one when they are level, since a release may
    /// correct an entry without bumping past what was downloaded.
    static func newer(bundled: QuoteBook?, cached: QuoteBook?) -> QuoteBook? {
        guard let cached else { return bundled }
        guard let bundled else { return cached }
        return cached.version > bundled.version ? cached : bundled
    }

    static func isRefreshDue(lastAttempt: Date?, now: Date) -> Bool {
        guard let lastAttempt else { return true }
        // A clock set back should not stop refreshes for good.
        return now.timeIntervalSince(lastAttempt) >= refreshInterval || now < lastAttempt
    }

    // MARK: Cache

    static func cacheURL(bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "com.kadaliao.notchfax") -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return support
            .appendingPathComponent(bundleIdentifier, isDirectory: true)
            .appendingPathComponent("Quotes", isDirectory: true)
            .appendingPathComponent("quotes.json")
    }

    static func cached(at url: URL) -> QuoteBook? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? QuoteBook.decode(data)
    }

    // MARK: Download

    enum Failure: Error, Equatable {
        case transport(String)
        case status(Int)
        case invalid(String)
    }

    /// Downloads and checks the file. `http(s)` and `file` URLs both work, so a test feed can
    /// be a file on disk (`--quotes-feed file:///…`).
    @concurrent
    static func fetch(_ url: URL) async throws(Failure) -> (book: QuoteBook, data: Data) {
        let data: Data
        if url.isFileURL {
            do {
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                guard size <= QuoteBook.largestFile else { throw Failure.invalid("file is \(size) bytes") }
                data = try Data(contentsOf: url)
            } catch let failure as Failure {
                throw failure
            } catch {
                throw .transport(error.localizedDescription)
            }
        } else {
            guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { throw .transport("unsupported URL") }
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
            request.setValue("Notchfax (macOS)", forHTTPHeaderField: "User-Agent")
            do {
                let (bytes, response) = try await session.bytes(for: request)
                if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw Failure.status(http.statusCode) }
                if response.expectedContentLength > QuoteBook.largestFile {
                    throw Failure.invalid("file is \(response.expectedContentLength) bytes")
                }
                // Read no more than a file may hold, whatever the server says about its length.
                var buffer = Data()
                for try await byte in bytes {
                    buffer.append(byte)
                    if buffer.count > QuoteBook.largestFile { throw Failure.invalid("file is over \(QuoteBook.largestFile) bytes") }
                }
                data = buffer
            } catch let failure as Failure {
                throw failure
            } catch {
                throw .transport(error.localizedDescription)
            }
        }
        do throws(QuoteBook.Invalid) {
            return (try QuoteBook.decode(data), data)
        } catch {
            throw .invalid(error.description)
        }
    }

    /// No cookies, no cache, no credentials: the request carries nothing about the person.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout * 2
        return URLSession(configuration: configuration)
    }()

    /// Keeps an accepted download for later launches.
    static func store(_ data: Data, at url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
