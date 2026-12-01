import XCTest
@testable import RadioEngine

final class WebDriveTests: XCTestCase {
    private func file(ids: [Int:String] = [:]) throws -> Data {
        let tracks: [[String:Any]] = (0..<81).map { i in
            var track: [String:Any] = ["title":"Song \(i)","artist":"Band","atKm":Double(i),"atMin":Double(i),"chapter":"Highway","pinned":i == 40]
            if let id = ids[i] { track["spotifyId"] = id; track["title"] = "Same title" }
            return track
        }
        let road: [String:Any] = ["from":["name":"Test origin"],"to":["name":"Test destination"],
                                  "points":[[0.0,0.0],[0.0,0.72]],"distanceKm":80.0,"durationMin":80.0]
        return try JSONSerialization.data(withJSONObject:["format":"road-trip-radio-drive","version":1,
                                                          "road":road,"program":["tracks":tracks,"seed":123] as [String:Any]])
    }
    func testImportedFullDriveRoundTripsAllSongsAndGeometry() throws {
        let program = try WebDriveSchedule.imported(file())
        let restored = try JSONDecoder().decode(DriveProgram.self,from:JSONEncoder().encode(program)).validated()
        let s = try XCTUnwrap(restored.webSchedule)
        XCTAssertEqual(s.points.count,2); XCTAssertEqual(s.tracks.count,81)
        XCTAssertEqual(s.tracks[40].pinned,true)
        XCTAssertEqual(s.tracks.last?.title,"Song 80")
        XCTAssertEqual(s.id,program.webSchedule?.id)
    }
    func testImportedRecordingIDsKeepSameTitleVersionsDistinct() throws {
        let a = "1111111111111111111111", b = "2222222222222222222222"
        let imported = try XCTUnwrap(WebDriveSchedule.imported(file(ids:[0:a,1:b])).webSchedule)
        let first = imported.tracks[0].cue, second = imported.tracks[1].cue
        XCTAssertEqual(first.spotifyTrackID,a)
        XCTAssertEqual(second.spotifyTrackID,b)
        XCTAssertEqual(first.key,second.key)
        XCTAssertNotEqual(first.resolutionKey,second.resolutionKey)
        let known = [first.resolutionKey:Song(id:a,title:first.title,artist:first.artist,seconds:180),
                     second.resolutionKey:Song(id:b,title:second.title,artist:second.artist,seconds:220)]
        var drive = ScheduledDrive(imported,used:[0])
        let pick = drive.next(km:1,speed:14,remaining:1,current:known[first.resolutionKey]!,resolved:known,missing:[])
        XCTAssertEqual(pick?.song.id,b)
        XCTAssertThrowsError(try WebDriveSchedule.imported(file(ids:[0:"not a recording ID"])))
    }
    func testQueuedArrivalPinsCanContinueAfterTheMappedArrivalOnlyAtThePreviousSongBoundary() throws {
        let source = try XCTUnwrap(WebDriveSchedule.imported(file()).webSchedule)
        var arrival = WebDriveSchedule.Track(title:"Home",artist:"Band",chapter:"Arrival",atKm:80,atMin:80,pinned:true)
        arrival.durationMs = 180000
        func check(_ minute: Double, pin: Bool) throws {
            let next = WebDriveSchedule.Track(title:"Final song",artist:"Band",chapter:"Arrival",atKm:80,atMin:minute,pinned:pin,targetMin:80)
            try WebDriveSchedule(id:source.id,points:source.points,distanceKm:80,durationMin:80,tracks:[arrival,next]).validate()
        }
        XCTAssertNoThrow(try check(83,pin:true))
        XCTAssertThrowsError(try check(93,pin:true))
        XCTAssertThrowsError(try check(83,pin:false))
    }
    func testScheduledPinsWinNearTheirMarkerAndConsumedSlotsDoNotReplay() throws {
        let plan = try XCTUnwrap(WebDriveSchedule.imported(file()).webSchedule)
        let known = Dictionary(uniqueKeysWithValues:plan.tracks.map { t in
            (t.cue.key,Song(id:t.title,title:t.title,artist:t.artist,seconds:200))
        })
        var drive = ScheduledDrive(plan)
        let current = Song(id:"current",title:"Current",artist:"Artist",seconds:200)
        let pick = try XCTUnwrap(drive.next(km:38.9,speed:21,remaining:49,current:current,resolved:known,missing:[]))
        XCTAssertEqual(pick.song.title,"Song 40"); XCTAssertTrue(pick.personal)
        drive.record(pick)
        var resumed = ScheduledDrive(plan,used:drive.used)
        let subsequent = try XCTUnwrap(resumed.next(km:40.2,speed:20,remaining:48,current:pick.song,resolved:known,missing:[]))
        XCTAssertNotEqual(subsequent.momentID,pick.momentID)
        XCTAssertTrue(["Song 38","Song 39","Song 41"].contains(subsequent.song.title))
    }
    func testWrongDirectionAndOffRoadFixesSkipRouteMusic() throws {
        let s = try XCTUnwrap(WebDriveSchedule.imported(file()).webSchedule)
        let drive = ScheduledDrive(s)
        func context(_ lat: Double, _ bearing: Double) -> DriveContext {
            DriveContext(point:Point(latitude:lat,longitude:0.36),speed:19,heading:bearing,road:nil,elapsed:100,
                         requested:.automatic,wet:false,daylight:true)
        }
        XCTAssertEqual(try XCTUnwrap(drive.position(context(0,90))),40,accuracy:0.01)
        XCTAssertNil(drive.position(context(0,270)))
        XCTAssertNil(drive.position(context(0.05,90)))
        let indexes = drive.candidates(km:65,speed:25,remaining:30)
        XCTAssertFalse(indexes.contains(0)); XCTAssertFalse(indexes.contains(40))
        XCTAssertFalse(indexes.isEmpty)
    }
    func testUnmatchedTrackMayAdvanceButUnresolvedPinWaits() throws {
        let plan = try XCTUnwrap(WebDriveSchedule.imported(file()).webSchedule)
        var session = ScheduledDrive(plan)
        let t = plan.tracks[39]
        let known = [t.cue.key:Song(id:"known",title:t.title,artist:t.artist,seconds:120)]
        let current = Song(id:"cur",title:"x",artist:"x",seconds:100)
        XCTAssertNil(session.next(km:39.9,speed:20,remaining:20,current:current,resolved:known,missing:[]))
        XCTAssertEqual(session.next(km:39.9,speed:20,remaining:20,current:current,resolved:known,
                                    missing:[plan.tracks[40].cue.key,plan.tracks[38].cue.key])?.song.id,"known")
    }
}
