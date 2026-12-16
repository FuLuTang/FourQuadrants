import Foundation
import Testing
@testable import FourQuadrants

// Intercept every request from this ephemeral session. No account or network is used.
private nonisolated final class ToDoFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url, url.host == "graph.microsoft.com",
              request.value(forHTTPHeaderField: "Authorization") == "Bearer offline-test" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let json: String
        var code = 200
        switch (request.httpMethod, url.path) {
        case ("GET", "/v1.0/me/todo/lists/delta"):
            json = #"{"value":[{"id":"work","displayName":"Work"},{"id":"inbox","displayName":"Tâches","wellknownListName":"defaultList"}]}"#
        case ("GET", "/v1.0/me/todo/lists/inbox/tasks/delta"):
            json = #"{"value":[{"id":"t1","title":"Réserver le train","status":"notStarted","@odata.etag":"r1"}],"@odata.deltaLink":"https://graph.microsoft.com/v1.0/me/todo/lists/inbox/tasks/delta?$deltatoken=abc"}"#
        case ("PATCH", "/v1.0/me/todo/lists/inbox/tasks/t1"):
            var data = request.httpBody ?? Data()
            if data.isEmpty, let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 256)
                while true {
                    let count = stream.read(&buffer, maxLength: 256)
                    if count <= 0 { break }
                    data.append(contentsOf: buffer.prefix(count))
                }
            }
            if request.value(forHTTPHeaderField: "If-Match") == "r1",
               (try? JSONDecoder().decode([String:String].self, from: data)) == ["status":"completed"] {
                json = #"{"id":"t1","title":"Réserver le train","status":"completed","@odata.etag":"r2"}"#
            } else {
                code = 412
                json = "{}"
            }
        default:
            code = 404
            json = #"{"error":{"message":"private fixture text"}}"#
        }
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

struct MicrosoftGraphRoundTripTests {
    @Test func importsDefaultListAndWritesOnlyTheCompletionChange() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ToDoFixture.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let graph = MicrosoftGraphClient(session: session)
        let token = "offline-test"
        let lists = try await graph.listDeltaPage(token: token)
        let list = try #require(lists.value.first { $0.wellknownListName == "defaultList" })
        let page = try await graph.taskDeltaPage(listID: list.id, token: token)
        let task = try #require(page.value.first)
        #expect(task.title == "Réserver le train")
        #expect(task.status == "notStarted")
        let patch = MicrosoftTodoTaskPayload(title: nil, body: nil, importance: nil, status: "completed",
            dueDateTime: nil, includesTitle: false, includesBody: false, includesImportance: false,
            includesStatus: true, includesDueDateTime: false)
        let result = try await graph.updateTask(listID: list.id, taskID: task.id, payload: patch, eTag: task.eTag, token: token)
        #expect(result.status == "completed")
        #expect(result.eTag == "r2")
        #expect(result.title == task.title)
        do {
            _ = try await graph.fetchTask(listID: list.id, taskID: "missing", token: token)
            Issue.record("Expected an HTTP error")
        } catch let error as MicrosoftGraphError {
            #expect(!error.localizedDescription.contains("private fixture text"))
            #expect(error.localizedDescription.contains("404"))
        }
    }
}
