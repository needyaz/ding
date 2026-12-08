import DingIPC
import XCTest
@testable import DingMCP

final class MCPRecordedMeetingsTests: MCPTestCase {
    private func tools() throws -> [[String: Any]] {
        let reply = try send(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#)
        return try XCTUnwrap((reply?["result"] as? [String: Any])?["tools"] as? [[String: Any]])
    }

    func testNewToolsAreReadOnlyClosedAndCarryTheNote() throws {
        for name in ["list_recorded_meetings", "get_recorded_meeting"] {
            let tool = try XCTUnwrap(tools().first { $0["name"] as? String == name })
            XCTAssertTrue((tool["description"] as? String ?? "").contains(Tools.untrustedRecordingNote))
            let annotations = try XCTUnwrap(tool["annotations"] as? [String: Any])
            XCTAssertEqual(annotations["readOnlyHint"] as? Bool, true)
            XCTAssertEqual(annotations["openWorldHint"] as? Bool, false)
            XCTAssertEqual((tool["inputSchema"] as? [String: Any])?["additionalProperties"] as? Bool, false)
        }
        XCTAssertTrue(Tools.instructions.contains("only when the user has allowed it"))
        XCTAssertFalse(Tools.instructions.contains("never shares meeting notes, attendees"))
    }

    func testListArgumentsPassThrough() throws {
        let params = try Tools.parameters(for: .listRecordedMeetings, arguments: ["from": "2026-03-01", "to": "2026-03-02", "limit": 5])
        XCTAssertEqual(params, ["from": .string("2026-03-01"), "to": .string("2026-03-02"), "limit": .int(5)])
    }

    func testBadListArgumentsAreRefused() {
        let bad: [[String: Any]] = [["x": 1], ["limit": 0], ["limit": 201], ["limit": 1.5], ["limit": true], ["limit": "5"], ["from": 20260301]]
        for arguments in bad {
            XCTAssertThrowsError(try Tools.parameters(for: .listRecordedMeetings, arguments: arguments), "\(arguments)") {
                XCTAssertTrue($0 is ToolInputError)
            }
        }
    }

    func testGetNeedsANonEmptyStringId() throws {
        XCTAssertEqual(try Tools.parameters(for: .getRecordedMeeting, arguments: ["id": "m1"]), ["id": .string("m1")])
        let bad: [[String: Any]] = [[:], ["id": ""], ["id": 3], ["id": "m1", "limit": 2]]
        for arguments in bad {
            XCTAssertThrowsError(try Tools.parameters(for: .getRecordedMeeting, arguments: arguments), "\(arguments)")
        }
    }

    func testCallsReachTheBackendAndRefusalsBecomeToolErrors() throws {
        _ = try call("list_recorded_meetings", #"{"limit":3}"#)
        _ = try call("get_recorded_meeting", #"{"id":"m1"}"#)
        XCTAssertEqual(backend.requests.map(\.method), ["list_recorded_meetings", "get_recorded_meeting"])
        XCTAssertEqual(backend.requests[0].params, ["limit": .int(3)])
        XCTAssertEqual(backend.requests[1].params, ["id": .string("m1")])

        backend.response = .failure(code: "recordings_access_off", message: "Turn it on in Ding → Preferences → AI Access.")
        let result = try call("list_recorded_meetings")
        XCTAssertEqual(result["isError"] as? Bool, true)
        XCTAssertTrue(try text(result).contains("Preferences"))
    }
}
