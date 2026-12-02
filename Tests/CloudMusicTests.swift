import XCTest
@testable import RadioEngine

final class CloudMusicTests: XCTestCase {
    func testFullRouteAcceptsOnlyLinksFromCompletedWebSearchAndKeepsOtherEntries() throws {
        var stream = CloudTextStream()
        let found = "https://label.example/record?id=9&utm_source=chatgpt.com"
        let cited = "https://artist.example/liner-notes"
        let action: [String:Any] = ["type":"search","sources":[["type":"url","url":found]]]
        let search: [String:Any] = ["type":"web_search_call","status":"completed","action":action]
        let annotation = ["type":"url_citation","url":cited]
        let message: [String:Any] = ["type":"message","content":[["type":"output_text","text":"complete","annotations":[annotation]]]]
        let done: [String:Any] = ["type":"response.completed","response":["output":[search,message]]]
        _ = try stream.receive(String(decoding:JSONSerialization.data(withJSONObject:done),as:UTF8.self))
        XCTAssertEqual(stream.searchURLs,[found,cited])
        let reply = SearchedMusicReply(text:"complete",sources:stream.searchURLs)
        let pack: [String:Any] = ["facts":[["source":"https://label.example/record?id=9#music"],["source":"https://label.example/record?id=3"]],
                                  "sequences":[["source":cited],["source":"https://artist.example/made-up"]]]
        let data = try JSONSerialization.data(withJSONObject:pack)
        let result = try XCTUnwrap(JSONSerialization.jsonObject(with:reply.keepSearchedEntries(in:data)) as? [String:[[String:String]]])
        XCTAssertEqual(result["facts"]?.count,1)
        XCTAssertEqual(result["sequences"],[["source":cited]])
        var unsearched = CloudTextStream()
        let onlyText: [String:Any] = ["type":"response.completed","response":["output":[message]]]
        _ = try unsearched.receive(String(decoding:JSONSerialization.data(withJSONObject:onlyText),as:UTF8.self))
        XCTAssertTrue(unsearched.searchURLs.isEmpty)
        XCTAssertThrowsError(try SearchedMusicReply(text:"reply",sources:[]).keepSearchedEntries(in:data))
        XCTAssertThrowsError(try SearchedMusicReply(text:"reply",sources:["https://unrelated.example/"]).keepSearchedEntries(in:data))
    }
    func testWaitsForCompletionAndValidatesSongs() throws {
        var stream = CloudTextStream()
        let reply = #"{"tracks":[{"title":"  A  ","artist":"Band"},{"title":"a","artist":"band"},{"title":"","artist":"Other"}]}"#
        let event = try JSONSerialization.data(withJSONObject:["type":"response.output_text.delta","delta":reply])
        XCTAssertNil(try stream.receive(String(decoding:event,as:UTF8.self)))
        let completed = try XCTUnwrap(stream.receive(#"{"type":"response.completed","response":{"output":[]}}"#))
        XCTAssertEqual(try CloudTrack.decodeSuggestions(completed),[CloudTrack(title:"A",artist:"Band")])
    }
    func testMidstreamLimitNeverReturnsPartialMusic() {
        var stream = CloudTextStream()
        XCTAssertThrowsError(try stream.receive(#"{"type":"response.failed","response":{"error":{"code":"subscription_sharing_usage_limit_exceeded"}}}"#)) { error in
            XCTAssertEqual((error as? PlanError)?.limitReached,true)
        }
        XCTAssertThrowsError(try stream.receive(#"{"type":"response.incomplete"}"#))
    }

    func testCompletedPlanningTextWinsOverPreliminaryDeltas() throws {
        var stream = CloudTextStream()
        XCTAssertNil(try stream.receive(#"{"type":"response.output_text.delta","delta":"unfinished draft"}"#))
        let final = #"{"cues":[{"slotID":"river","tracks":[{"title":"Song","artist":"Artist"}]}]}"#
        let block = ["type":"output_text","text":final]
        let message: [String:Any] = ["type":"message","content":[block]]
        let event: [String:Any] = ["type":"response.completed","response":["status":"completed","output":[message]]]
        let data = try JSONSerialization.data(withJSONObject:event)
        XCTAssertEqual(try stream.receive(String(decoding:data,as:UTF8.self)),final)
    }

    func testRefusalAndPrematureEndDiscardDraft() throws {
        var stream = CloudTextStream()
        XCTAssertNil(try stream.receive(#"{"type":"response.output_text.delta","delta":"partial"}"#))
        XCTAssertThrowsError(try stream.receive("[DONE]"))
        XCTAssertThrowsError(try stream.receive(#"{"type":"response.completed","response":{"status":"incomplete"}}"#))
        XCTAssertThrowsError(try stream.receive(#"{"type":"response.completed","response":{"output":[{"type":"message","content":[{"type":"refusal","refusal":"Declined"}]}]}}"#))
    }
}
