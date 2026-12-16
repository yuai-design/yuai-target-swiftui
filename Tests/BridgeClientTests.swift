import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

private final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

@main
struct BridgeClientTests {
    static func main() async throws {
        // 1. Validate ios.port.json and macos.port.json
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        for name in ["ios.port.json", "macos.port.json"] {
            let url = root.appendingPathComponent(name)
            let data = try Data(contentsOf: url)
            let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            expect(obj != nil, "\(name) must parse as JSON object")
            expect(obj?["version"] is Int, "\(name) must contain numeric version")
            let ports = obj?["ports"] as? [[String: Any]]
            expect(ports != nil && !(ports!.isEmpty), "\(name) must contain non-empty ports")
        }

        // 2. Test HandoffEnvelope JSON decoding (including default mode)
        let envJSON = """
        {
          "version": 1,
          "bundle_url": "https://example.test/app.ybc",
          "bundle_hash": "sha256:abc",
          "snapshot": "AQID",
          "bridge_url": "https://example.test/_yuai/bridge"
        }
        """
        let env = try JSONDecoder().decode(HandoffEnvelope.self, from: Data(envJSON.utf8))
        expect(env.version == 1, "version == 1")
        expect(env.bundleUrl == "https://example.test/app.ybc", "bundleUrl matches")
        expect(env.bundleHash == "sha256:abc", "bundleHash matches")
        expect(env.mode == "hydrate", "default mode is hydrate")

        // 3. Test decodeSnapshot MAC stripping and error handling
        var macPlusBody = Data(repeating: 0xAA, count: 32)
        macPlusBody.append(contentsOf: [0xDE, 0xAD, 0xBE, 0xEF])
        let stripped = try YuaiBridgeClient.decodeSnapshot(macPlusBody.base64EncodedString(), stripMac: true)
        expect(stripped == Data([0xDE, 0xAD, 0xBE, 0xEF]), "stripMac strips leading 32-byte MAC")

        let unstripped = try YuaiBridgeClient.decodeSnapshot(macPlusBody.base64EncodedString(), stripMac: false)
        expect(unstripped.count == 36, "stripMac=false keeps full 36 bytes")

        do {
            _ = try YuaiBridgeClient.decodeSnapshot("!!!not-base64!!!")
            expect(false, "expected invalidBase64Snapshot error")
        } catch YuaiBridgeError.invalidBase64Snapshot {
            // expected
        }

        // 4. Test fetchHandoff and resolveBridgeBatch with mock URLSession
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: config)

        MockURLProtocol.handler = { req in
            let url = req.url!
            if url.path == "/_yuai/handoff" {
                let res = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (res, Data(envJSON.utf8))
            }
            if url.path == "/_yuai/bridge" {
                let reply = """
                {
                  "responses": [
                    { "type": "data_result", "demand_id": "d1", "data": { "ok": true } }
                  ]
                }
                """
                let res = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (res, Data(reply.utf8))
            }
            let res = HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!
            return (res, Data())
        }

        let fetched = try await YuaiBridgeClient.fetchHandoff(
            url: URL(string: "https://example.test/_yuai/handoff")!,
            session: session
        )
        expect(fetched.bundleUrl == "https://example.test/app.ybc", "fetchHandoff decoded envelope")

        let initialBatch = """
        {
          "patches": [],
          "demands": [
            { "op": "subscribe", "demand_id": "d1", "source": "api", "query": "items", "args": {} }
          ],
          "commands": [
            { "command_id": 7, "source": "api", "command": "ping", "args": {} }
          ]
        }
        """
        var dispatched: [String] = []
        let batches = try await YuaiBridgeClient.resolveBridgeBatch(
            bridgeURL: URL(string: "https://example.test/_yuai/bridge")!,
            batchJSON: initialBatch,
            session: session
        ) { msgJSON in
            dispatched.append(msgJSON)
            return #"{"patches":[{"op":"set_text","node_id":2,"text":"done"}]}"#
        }
        expect(dispatched.count == 1, "dispatched 1 data_result")
        expect(batches.count == 2, "returned initial batch + resolved batch")

        print("OK: yuai-target-swiftui BridgeClientTests passed")
    }
}
