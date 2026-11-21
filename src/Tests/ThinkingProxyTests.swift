import XCTest
import Network
@testable import CLIProxyMenuBar

final class ThinkingProxyTests: XCTestCase {
    private let reportedChatBody = #"{"model":"claude-haiku-4-5-20251001-thinking-2000","messages":[{"role":"user","content":"hi"}],"max_tokens":4000}"#

    func testLoopbackListenerParametersBindIPv4LoopbackOnly() throws {
        let parameters = try XCTUnwrap(ThinkingProxy.loopbackListenerParameters(port: 8317))

        let endpoint = try XCTUnwrap(parameters.requiredLocalEndpoint)
        guard case .hostPort(let host, let port) = endpoint else {
            return XCTFail("Expected hostPort endpoint, got \(endpoint)")
        }
        guard case .ipv4(let address) = host else {
            return XCTFail("Expected an IPv4 host, got \(host)")
        }
        XCTAssertEqual(address.rawValue, Data([127, 0, 0, 1]))
        XCTAssertEqual(port.rawValue, 8317)
    }

    func testChatThinkingSuffixTranslatesToLowReasoningEffort() throws {
        let json = try transformed(reportedChatBody, path: "/v1/chat/completions")

        XCTAssertEqual(json["model"] as? String, "claude-haiku-4-5-20251001")
        XCTAssertEqual(json["reasoning_effort"] as? String, "low")
        XCTAssertEqual(json["max_tokens"] as? Int, 4000)
        XCTAssertNil(json["thinking"])
    }

    func testMessagesThinkingSuffixKeepsExactBudget() throws {
        let json = try transformed(reportedChatBody, path: "/v1/messages")
        let thinking = try XCTUnwrap(json["thinking"] as? [String: Any])

        XCTAssertEqual(json["model"] as? String, "claude-haiku-4-5-20251001")
        XCTAssertEqual(thinking["type"] as? String, "enabled")
        XCTAssertEqual(thinking["budget_tokens"] as? Int, 2000)
        XCTAssertNil(json["reasoning_effort"])
    }

    func testAdaptiveMessagesModelUsesAdaptiveThinking() throws {
        let json = try transformed(
            #"{"model":"claude-opus-4-6-thinking-2000","max_tokens":8000}"#,
            path: "/v1/messages"
        )
        let thinking = try XCTUnwrap(json["thinking"] as? [String: Any])

        XCTAssertEqual(json["model"] as? String, "claude-opus-4-6")
        XCTAssertEqual(thinking["type"] as? String, "adaptive")
        XCTAssertNil(thinking["budget_tokens"])
        XCTAssertNil(json["reasoning_effort"])
    }

    func testChatThinkingSuffixPreservesExplicitReasoningEffort() throws {
        let json = try transformed(
            #"{"model":"claude-haiku-4-5-20251001-thinking-2000","reasoning_effort":"high","max_tokens":4000}"#,
            path: "/v1/chat/completions"
        )

        XCTAssertEqual(json["model"] as? String, "claude-haiku-4-5-20251001")
        XCTAssertEqual(json["reasoning_effort"] as? String, "high")
        XCTAssertEqual(json["max_tokens"] as? Int, 4000)
        XCTAssertNil(json["thinking"])
    }

    func testPlainChatUnrelatedModelsAndMalformedJSONDoNotInjectEffort() {
        let proxy = ThinkingProxy()
        let plain = #"{"model":"claude-haiku-4-5-20251001","messages":[{"role":"user","content":"hi"}],"max_tokens":50}"#
        let plainResult = proxy.processThinkingParameter(jsonString: plain, destinationPath: "/v1/chat/completions")
        XCTAssertEqual(plainResult?.0, plain)
        XCTAssertEqual(plainResult?.1, false)

        let unrelated = #"{"model":"gpt-5.3-codex","max_tokens":50}"#
        let unrelatedResult = proxy.processThinkingParameter(jsonString: unrelated, destinationPath: "/v1/chat/completions")
        XCTAssertEqual(unrelatedResult?.0, unrelated)
        XCTAssertEqual(unrelatedResult?.1, false)

        XCTAssertNil(proxy.processThinkingParameter(jsonString: "{", destinationPath: "/v1/chat/completions"))
    }

    func testChatRouteRecognitionAcceptsQueryStringAndApiV1Prefix() throws {
        XCTAssertTrue(ThinkingProxy.isChatCompletionsPath("/v1/chat/completions?stream=true"))
        XCTAssertTrue(ThinkingProxy.isChatCompletionsPath("/api/v1/chat/completions"))
        XCTAssertFalse(ThinkingProxy.isChatCompletionsPath("/v1/messages"))
        XCTAssertFalse(ThinkingProxy.isChatCompletionsPath("/api/v1/messages?beta=true"))

        let query = try transformed(reportedChatBody, path: "/v1/chat/completions?stream=true")
        XCTAssertEqual(query["reasoning_effort"] as? String, "low")
        XCTAssertNil(query["thinking"])

        let prefixed = try transformed(reportedChatBody, path: "/api/v1/chat/completions")
        XCTAssertEqual(prefixed["reasoning_effort"] as? String, "low")
        XCTAssertEqual(prefixed["max_tokens"] as? Int, 4000)
        XCTAssertNil(prefixed["thinking"])
    }

    private func transformed(_ body: String, path: String) throws -> [String: Any] {
        let result = try XCTUnwrap(ThinkingProxy().processThinkingParameter(jsonString: body, destinationPath: path))
        let data = try XCTUnwrap(result.0.data(using: .utf8))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
