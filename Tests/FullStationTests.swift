import XCTest
@testable import RadioEngine

final class FullStationTests: XCTestCase {
    func testFullDriveResearchFallsBackOnFailureAndRespectsCancellation() async throws {
        let refused = try await TripMusicResearch.collect { throw PlanError(code:"insufficient_scope") }
        XCTAssertNil(refused.pack)
        XCTAssertTrue(refused.message.contains("iPhone built"))
        let invalid = try await TripMusicResearch.collect { Data("no entries".utf8) }
        XCTAssertNil(invalid.pack)
        let data = Data(#"{"name":"Route music","facts":[{"artist":"Musician","title":"Departure","reason":"Setting","source":"https://example.org/record"}],"sequences":[]}"#.utf8)
        let result = try await TripMusicResearch.collect { data }
        XCTAssertEqual(result.pack,data)
        XCTAssertTrue(result.message.contains("1 song"))
        let cancelled = Task {
            try await TripMusicResearch.collect {
                try await Task.sleep(nanoseconds:5_000_000_000)
                return data
            }
        }
        cancelled.cancel()
        do { _ = try await cancelled.value; XCTFail("A cancelled plan must not save a fallback drive.") }
        catch is CancellationError {}
    }
    func testRepeatedPlansKeepThePreviousSoundtracksAndRespectStorageNameLength() {
        let name = "Start → Destination"
        XCTAssertEqual(DriveProgram.availableName(name,among:[]),name)
        XCTAssertEqual(DriveProgram.availableName(name,among:[name.uppercased(),name+" (2)"]),name+" (3)")
        let long = String(repeating:"a",count:160)
        let another = DriveProgram.availableName(long,among:[long])
        XCTAssertEqual(another.count,160)
        XCTAssertTrue(another.hasSuffix(" (2)"))
    }
    func testAccountChatConvertsPublicRouteTargetsIntoUsableNotes() throws {
        let engine=URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/StationScore.js")
        let a:[String:Any]=["id":"a","name":"Lausanne","lat":46.5197,"lon":6.6323]
        let b:[String:Any]=["id":"b","name":"Montreux","lat":46.4312,"lon":6.9107]
        let road:[String:Any]=["from":a,"to":b,"durationMin":36,"distanceKm":30,"points":[[46.5197,6.6323],[46.4764,6.8351],[46.4312,6.9107]]]
        let input:[String:Any]=["road":road,"conditions":[],"departureMs":1780401600000,"favorite":"Private song"]
        let request=try StationScorer.chatRequest(JSONSerialization.data(withJSONObject:input),engineURL:engine)
        XCTAssertTrue(request.prompt.contains("Montreux"))
        XCTAssertFalse(request.prompt.contains("Private song"))
        XCTAssertFalse(request.prompt.contains("46.5197"))
        XCTAssertTrue(request.accounts.contains { $0.id=="claude" && $0.url?.scheme=="https" })
        let reply=#"{"format":"road-trip-radio-song-context","version":1,"name":"Music for this trip","facts":[{"title":"A song","artist":"Musician","target":"anywhere","relation":"theme","reason":"A quiet setting.","source":"https://example.org/song","tags":["folk"],"moods":[]}],"sequences":[]}"#
        let notes=try StationScorer.chatReply("```json\n"+reply+"\n```",request:request,engineURL:engine)
        XCTAssertEqual(try JSONDecoder().decode(ChatTripNotes.self,from:notes).facts.first?.title,"A song")
        XCTAssertThrowsError(try StationScorer.chatReply("No sources",request:request,engineURL:engine))
    }
    func testPoeAccountUsesChosenModelAndKeepsKeyOutOfSongContent() throws {
        let account=try PoeAccount(key:"test-key-12345",model:"Chosen-Model")
        XCTAssertEqual(account.balanceRequest().url?.absoluteString,"https://api.poe.com/usage/current_balance")
        let request=try account.songRequest(instructions:"Select music",input:"Evening",live:true)
        XCTAssertEqual(request.url?.absoluteString,"https://api.poe.com/v1/chat/completions")
        XCTAssertEqual(request.value(forHTTPHeaderField:"Authorization"),"Bearer test-key-12345")
        let data=try XCTUnwrap(request.httpBody)
        XCTAssertFalse(String(decoding:data,as:UTF8.self).contains(account.key))
        let obj=try JSONSerialization.jsonObject(with:data) as? [String:Any]
        XCTAssertEqual(obj?["model"] as? String,"Chosen-Model")
        let good:[String:Any]=["choices":[["finish_reason":"stop","message":["content":"```json\n{}\n```"]]]]
        XCTAssertEqual(try PoeAccount.text(good),"{}")
        XCTAssertThrowsError(try PoeAccount.text(["choices":[["finish_reason":"length","message":["content":"{}"]]]]))
        XCTAssertThrowsError(try PoeAccount(key:"bad\nkey-123",model:"Model"))
    }
    func testWholeLibraryUsesAllPagesAndCountsUnavailableRows() async throws {
        var calls=[Int](),records=[Int]()
        try await LibraryPages.read(from:0) { offset in
            calls.append(offset)
            let end=min(3653,offset+50)
            return (end-offset,(offset..<end).filter{$0%87 != 0},end<3653)
        } receive: { songs,_ in records.append(contentsOf:songs) }
        XCTAssertEqual(calls.last,3650)
        XCTAssertEqual(records.last,3652)
        XCTAssertEqual(records.count,(0..<3653).filter{$0%87 != 0}.count)
    }
    func testEmbeddedScorerPlansAFullDriveWithoutNetwork() throws {
        let resource=URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/StationScore.js")
        let a:[String:Any]=["id":"a","name":"Lausanne","lat":46.5197,"lon":6.6323]
        let b:[String:Any]=["id":"b","name":"Montreux","lat":46.4312,"lon":6.9107]
        let road:[String:Any]=["from":a,"to":b,"durationMin":36,"distanceKm":30,
                            "points":[[46.5197,6.6323],[46.4764,6.8351],[46.4312,6.9107]]]
        let rows=(0..<20).map { ["artist":"Test performer","title":"Road song \($0)","weight":8,"durationMs":215000] as [String:Any] }
        let settings:[String:Any]=["from":a,"to":b,"road":road,"departureTime":"2026-06-02T12:00:00Z",
            "seed":123,"profile":["tracks":rows],"conditions":[],"rituals":[["trigger":"departure","title":"Test intro","artist":"Test performer"]]]
        let program=try StationScorer.build(settings:JSONSerialization.data(withJSONObject:settings),engineURL:resource)
        let tracks=try XCTUnwrap(program.webSchedule?.tracks)
        XCTAssertGreaterThan(tracks.count,7)
        XCTAssertEqual(tracks.first?.title,"Test intro")
        XCTAssertTrue(tracks.contains { $0.title.hasPrefix("Road song") })
        XCTAssertTrue(tracks.contains { $0.title=="Smoke on the Water" })
    }
    func testOnlyRelatedIncompleteReleasesGetSpotifyLookups() throws {
        let resource=URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/StationScore.js")
        let id=String(repeating:"A",count:22), unrelated=String(repeating:"B",count:22)
        let part:[String:Any]=["title":"Symphony No. 7: II. Allegretto","artist":"Orchestra","albumName":"Live performance",
            "albumId":id,"spotifyId":String(repeating:"T",count:22),"totalTracks":4]
        let standalone:[String:Any]=["title":"Evening","artist":"Ensemble","albumName":"My album","albumId":unrelated,"totalTracks":9]
        let input=try JSONSerialization.data(withJSONObject:["tracks":[part,standalone],"semanticPacks":[]] as [String:Any])
        XCTAssertEqual(try StationScorer.sequenceAlbums(tracks:input,engineURL:resource),[id])
        let work:[String:Any]=["artist":"Ensemble","work":"My album","mode":"consecutive","titles":["Evening","Night"],
            "reason":"Two linked sections from the release.","source":"https://example.org/music"]
        let pack:[String:Any]=["format":"road-trip-radio-song-context","version":1,"name":"Test listener research","facts":[],"sequences":[work]]
        let clean=try StationScorer.validateContext(JSONSerialization.data(withJSONObject:pack),engineURL:resource)
        let context=try JSONSerialization.jsonObject(with:clean)
        let selected=try JSONSerialization.data(withJSONObject:["tracks":[standalone],"semanticPacks":[context]] as [String:Any])
        XCTAssertEqual(try StationScorer.sequenceAlbums(tracks:selected,engineURL:resource),[unrelated])
    }
    func testRegionalCuesAndStartedWorksSurviveChangingRoadPace() throws {
        func track(_ name:String,_ km:Double)->WebDriveSchedule.Track {
            WebDriveSchedule.Track(title:name,artist:"Test",chapter:"Road",atKm:km,atMin:km)
        }
        var stop=track("Regional song",11); stop.placeCue=true;stop.scope="region";stop.regionStartKm=10;stop.regionEndKm=40
        var a=track("I",18);a.sequenceId="suite";a.sequenceIndex=1;a.sequenceCount=2
        var b=track("II",19);b.sequenceId="suite";b.sequenceIndex=2;b.sequenceCount=2
        let plan=WebDriveSchedule(id:UUID(),points:[.init(latitude:45,longitude:4),.init(latitude:45,longitude:5)],distanceKm:60,durationMin:60,tracks:[stop,a,b])
        var drive=ScheduledDrive(plan)
        XCTAssertTrue(drive.candidates(km:27,speed:20,remaining:20).contains(0))
        XCTAssertFalse(drive.candidates(km:45,speed:20,remaining:20).contains(0))
        XCTAssertFalse(drive.candidates(km:19,speed:20,remaining:20).contains(2))
        let song=Song(id:"id",title:"I",artist:"Test",seconds:200)
        drive.record(Pick(song:song,reason:"",momentID:drive.key(1)))
        XCTAssertEqual(drive.candidates(km:28,speed:20,remaining:20).first,2)
    }
}
