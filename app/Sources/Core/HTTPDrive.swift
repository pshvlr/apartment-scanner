import Foundation

/// Адреса й ключ сховища. Приходять посиланням flatscanner://cloud?url=…&key=… і лежать лише на телефоні.
struct CloudLink: Codable, Equatable {
    var url: URL
    var key: String

    init?(_ text: String) {
        guard let parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
            parts.scheme == "flatscanner", parts.host == "cloud",
            let address = parts.queryItems?.first(where: { $0.name == "url" })?.value,
            let key = parts.queryItems?.first(where: { $0.name == "key" })?.value,
            let url = URL(string: address), let host = url.host, url.user == nil,
            // Без шифрування пускаємо лише до цього ж комп'ютера, для тестів.
            url.scheme == "https" || (url.scheme == "http" && host == "127.0.0.1"),
            key.count >= 32, key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
        else { return nil }
        self.url = url
        self.key = key
    }

    var host: String { url.host ?? "" }
}

/// Сховище з теки cloud/. Викликати не з головного потоку: чекає на відповідь.
final class HTTPDrive: NSObject, CloudDrive, URLSessionTaskDelegate {
    enum Failure: LocalizedError {
        case key, full, status(Int), network(String)
        var errorDescription: String? {
            switch self {
            case .key: "Сховище не прийняло ключ. Під'єднайте його ще раз."
            case .full: "Файл завеликий для сховища"
            case .status(let code): "Сховище відповіло помилкою \(code)"
            case .network(let text): text
            }
        }
    }

    private let link: CloudLink
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 30
        c.timeoutIntervalForResource = 600
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()

    init(_ link: CloudLink) { self.link = link }
    func close() { session.finishTasksAndInvalidate() }

    func list() throws -> [String: String] { try JSONDecoder().decode([String: String].self, from: call("GET").data) }

    func read(_ path: String) throws -> (data: Data, tag: String) {
        let answer = try call("GET", path)
        return (answer.data, answer.tag ?? "")
    }

    func write(_ path: String, _ data: Data, replacing tag: String?) throws -> String {
        guard let new = try call("PUT", path, data, replaces: tag).tag else { throw Failure.status(204) }
        return new
    }

    func erase() throws { _ = try call("DELETE") }

    private func call(_ method: String, _ path: String = "", _ body: Data? = nil, replaces: String? = nil) throws -> (data: Data, tag: String?) {
        var request = URLRequest(url: link.url.appendingPathComponent(path.isEmpty ? "v1/files" : "v1/files/" + path))
        request.httpMethod = method
        request.setValue("Bearer " + link.key, forHTTPHeaderField: "Authorization")
        if let replaces { request.setValue(replaces, forHTTPHeaderField: "X-Replaces") }
        let done = DispatchSemaphore(value: 0)
        var result: (Data?, URLResponse?, Error?)
        let finish: (Data?, URLResponse?, Error?) -> Void = { result = ($0, $1, $2); done.signal() }
        (body.map { session.uploadTask(with: request, from: $0, completionHandler: finish) }
            ?? session.dataTask(with: request, completionHandler: finish)).resume()
        done.wait()
        if let error = result.2 { throw Failure.network(error.localizedDescription) }
        guard let http = result.1 as? HTTPURLResponse else { throw Failure.status(0) }
        switch http.statusCode {
        case 200..<300: return (result.0 ?? Data(), http.value(forHTTPHeaderField: "X-Tag"))
        case 401, 403: throw Failure.key
        case 404 where method == "GET" && !path.isEmpty, 409: throw CloudError.changed
        case 413: throw Failure.full
        default: throw Failure.status(http.statusCode)
        }
    }

    /// Ключ не має піти на іншу адресу, тож переадресацій не слухаємо.
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) { completionHandler(nil) }
}
