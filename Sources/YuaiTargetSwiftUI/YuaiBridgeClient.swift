import Foundation

/// `yuai-wire/v1` Server -> Client VM handoff envelope.
public struct HandoffEnvelope: Codable, Equatable, Sendable {
    public let version: Int
    public let bundleUrl: String
    public let bundleHash: String?
    public let snapshot: String
    public let bridgeUrl: String
    public let mode: String

    enum CodingKeys: String, CodingKey {
        case version
        case bundleUrl = "bundle_url"
        case bundleHash = "bundle_hash"
        case snapshot
        case bridgeUrl = "bridge_url"
        case mode
    }

    public init(
        version: Int = 1,
        bundleUrl: String,
        bundleHash: String? = nil,
        snapshot: String,
        bridgeUrl: String,
        mode: String = "hydrate"
    ) {
        self.version = version
        self.bundleUrl = bundleUrl
        self.bundleHash = bundleHash
        self.snapshot = snapshot
        self.bridgeUrl = bridgeUrl
        self.mode = mode
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try c.decode(Int.self, forKey: .version)
        self.bundleUrl = try c.decode(String.self, forKey: .bundleUrl)
        self.bundleHash = try c.decodeIfPresent(String.self, forKey: .bundleHash)
        self.snapshot = try c.decode(String.self, forKey: .snapshot)
        self.bridgeUrl = try c.decode(String.self, forKey: .bridgeUrl)
        self.mode = try c.decodeIfPresent(String.self, forKey: .mode) ?? "hydrate"
    }
}

public enum YuaiBridgeError: Error, LocalizedError {
    case invalidBase64Snapshot
    case httpError(statusCode: Int)
    case invalidJSON

    public var errorDescription: String? {
        switch self {
        case .invalidBase64Snapshot:
            return "Invalid base64 snapshot in Yuai handoff envelope"
        case .httpError(let statusCode):
            return "Yuai bridge HTTP error: \(statusCode)"
        case .invalidJSON:
            return "Invalid JSON payload in Yuai bridge exchange"
        }
    }
}

/// Client-side `yuai-wire/v1` handoff & Source Bridge client for SwiftUI (`URLSession`).
public enum YuaiBridgeClient {
    /// Decode a base64-encoded `.ysnap` payload from a `HandoffEnvelope`, stripping the
    /// leading 32-byte HMAC-SHA256 tag when `stripMac` is true and the payload exceeds 32 bytes.
    public static func decodeSnapshot(_ base64: String, stripMac: Bool = true) throws -> Data {
        guard let raw = Data(base64Encoded: base64) else {
            throw YuaiBridgeError.invalidBase64Snapshot
        }
        if stripMac && raw.count > 32 {
            return Data(raw.dropFirst(32))
        }
        return raw
    }

    /// Fetch a `yuai-wire/v1` `HandoffEnvelope` from `GET /_yuai/handoff?...`.
    public static func fetchHandoff(
        url: URL,
        headers: [String: String] = [:],
        session: URLSession = .shared
    ) async throws -> HandoffEnvelope {
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }
        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw YuaiBridgeError.httpError(statusCode: http.statusCode)
        }
        return try JSONDecoder().decode(HandoffEnvelope.self, from: data)
    }

    /// Resolve any remote `demands` and `commands` in an `OutputBatch` JSON string by
    /// posting `yuai-wire/v1` batches to `bridgeURL` and feeding `BridgeResponse` items
    /// back into the local VM via `dispatch`.
    ///
    /// Returns all `OutputBatch` JSON strings produced (starting with `batchJSON`).
    public static func resolveBridgeBatch(
        bridgeURL: URL,
        batchJSON: String,
        headers: [String: String] = [:],
        maxRounds: Int = 8,
        session: URLSession = .shared,
        dispatch: (String) throws -> String
    ) async throws -> [String] {
        var allBatches = [batchJSON]
        var pending = try extractBridgeRequests(fromBatchJSON: batchJSON)

        for _ in 0..<maxRounds {
            if pending.isEmpty { break }

            let bodyObj: [String: Any] = ["requests": pending]
            let bodyData = try JSONSerialization.data(withJSONObject: bodyObj)

            var req = URLRequest(url: bridgeURL)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            for (k, v) in headers {
                req.setValue(v, forHTTPHeaderField: k)
            }
            req.httpBody = bodyData

            let (data, response) = try await session.data(for: req)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw YuaiBridgeError.httpError(statusCode: http.statusCode)
            }

            guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw YuaiBridgeError.invalidJSON
            }
            let responses = (obj["responses"] as? [[String: Any]]) ?? []
            if responses.isEmpty { break }

            var nextRequests: [[String: Any]] = []
            for msg in responses {
                guard let type = msg["type"] as? String else { continue }
                if type == "data_result" || type == "stream_delta" || type == "command_result" {
                    let msgData = try JSONSerialization.data(withJSONObject: msg)
                    guard let msgJSON = String(data: msgData, encoding: .utf8) else {
                        throw YuaiBridgeError.invalidJSON
                    }
                    let outBatchJSON = try dispatch(msgJSON)
                    allBatches.append(outBatchJSON)
                    let more = try extractBridgeRequests(fromBatchJSON: outBatchJSON)
                    nextRequests.append(contentsOf: more)
                }
            }
            pending = nextRequests
        }

        return allBatches
    }

    private static func extractBridgeRequests(fromBatchJSON batchJSON: String) throws -> [[String: Any]] {
        guard let data = batchJSON.data(using: .utf8),
              let batch = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            throw YuaiBridgeError.invalidJSON
        }

        var requests: [[String: Any]] = []
        if let commands = batch["commands"] as? [[String: Any]] {
            for cmd in commands {
                requests.append([
                    "op": "command",
                    "command_id": cmd["command_id"] ?? 0,
                    "source": cmd["source"] ?? "",
                    "command": cmd["command"] ?? "",
                    "args": cmd["args"] ?? [:],
                ])
            }
        }
        if let demands = batch["demands"] as? [[String: Any]] {
            for d in demands {
                guard let op = d["op"] as? String else { continue }
                if op == "subscribe" || op == "refresh" {
                    requests.append([
                        "op": op,
                        "demand_id": d["demand_id"] ?? "",
                        "source": d["source"] ?? "",
                        "query": d["query"] ?? "",
                        "args": d["args"] ?? [:],
                    ])
                } else if op == "unsubscribe" {
                    requests.append([
                        "op": "unsubscribe",
                        "demand_id": d["demand_id"] ?? "",
                    ])
                }
            }
        }
        return requests
    }
}
