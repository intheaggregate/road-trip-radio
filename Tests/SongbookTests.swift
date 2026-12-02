import XCTest
@testable import RadioEngine

final class SongbookTests: XCTestCase {
    let book = "969f9b59-14cb-44b5-aa6a-28e4c0daa852"
    let key = String(repeating:"a",count:43)
    var link: String { "roadtripradio://songbook/" + book + "#" + key }

    func testOnlyDedicatedInviteOpensFixedReadOnlyEndpoint() throws {
        let feed = try XCTUnwrap(SongbookFeed(link:URL(string:link)!))
        let request = try feed.request(cursor:"next")
        XCTAssertEqual(request.url?.host,"road-trip-radio-passengers.statelyrobin5.chatgpt.site")
        XCTAssertEqual(request.url?.path,"/api/crew/songbooks/" + book + "/feed")
        XCTAssertFalse(request.url!.absoluteString.contains(key))
        XCTAssertEqual(request.value(forHTTPHeaderField:"Authorization"),"Bearer " + key)
        for other in [link.replacingOccurrences(of:"songbook/",with:"login/"), link+"!", link.replacingOccurrences(of:"#",with:"?key=")] {
            XCTAssertNil(SongbookFeed(link:URL(string:other)!))
        }
    }

    func testCompleteApprovedPagesAndWithdrawal() async throws {
        let feed = try XCTUnwrap(SongbookFeed(link:URL(string:link)!))
        var calls = 0
        let rows = try await feed.entries { request in
            calls += 1
            if calls == 2 { XCTAssertTrue(request.url!.query!.contains("cursor=page2")) }
            let page: [String:Any] = ["items":[["id":"s\(calls)","status":"approved","entry":["title":"Test"]]],"nextCursor":calls == 1 ? "page2" as Any : NSNull()]
            return (try JSONSerialization.data(withJSONObject:page),200)
        }
        XCTAssertEqual(rows.compactMap { $0["id"] as? String },["s1","s2"])
        XCTAssertEqual(rows.compactMap { $0["status"] as? String },["approved","approved"])
        do {
            _ = try await feed.entries { _ in (Data(),403) }
            XCTFail("Revoked access must not return entries")
        } catch SongbookFeedError.withdrawn {}
    }

    func testOnlyHostApprovedOnRouteSongReachesFullNativeDrive() async throws {
        let feed = try XCTUnwrap(SongbookFeed(link:URL(string:link)!))
        let entry: [String:Any] = ["scope":"landmark","place":"Marsh crossing","title":"Marsh Radio","artist":"Field Ensemble",
                                   "reason":"The bass line suits this crossing.","latitude":41.6,"longitude":-84.35,"radiusKm":1,
                                   "source":"https://museum.example/music","spotifyId":String(repeating:"c",count:22),"durationMs":180000]
        var elsewhere = entry
        elsewhere["latitude"] = 42.6
        elsewhere["title"] = "Northern detour"
        let items: [[String:Any]] = [["id":"marsh","status":"approved","entry":entry],["id":"north","status":"approved","entry":elsewhere],
                                     ["id":"pending","status":"pending","entry":entry],["id":"missing","entry":entry]]
        let rows = try await feed.entries { _ in
            let page: [String:Any] = ["items":items,"nextCursor":NSNull()]
            return (try JSONSerialization.data(withJSONObject:page),200)
        }
        XCTAssertEqual(rows.compactMap { $0["id"] as? String },["marsh","north"])
        let a: [String:Any] = ["id":"a","name":"Western end","lat":41.6,"lon":-84.6]
        let b: [String:Any] = ["id":"b","name":"Eastern end","lat":41.6,"lon":-84.1]
        let road: [String:Any] = ["from":a,"to":b,"points":[[41.6,-84.6],[41.6,-84.1]],"distanceKm":42,"durationMin":40,
                                  "segments":[["startKm":0,"endKm":42,"kind":"motorway"]]]
        let settings: [String:Any] = ["from":a,"to":b,"road":road,"seed":23,"communityEntries":rows,
                                      "departureTime":"2026-06-05T16:00:00Z"]
        let engine = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/StationScore.js")
        let drive = try StationScorer.build(settings:JSONSerialization.data(withJSONObject:settings),engineURL:engine)
        let tracks = try XCTUnwrap(drive.webSchedule).tracks.filter { $0.communityId != nil }
        XCTAssertEqual(tracks.compactMap(\.communityId),["marsh"])
        let song = try XCTUnwrap(tracks.first)
        XCTAssertEqual(song.title,"Marsh Radio")
        XCTAssertEqual(song.atKm,21,accuracy:0.1)
        XCTAssertEqual(song.sourceURL?.absoluteString,"https://museum.example/music")
        XCTAssertEqual(song.pinned,false)
    }
}
