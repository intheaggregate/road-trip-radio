import Foundation
import XCTest
@testable import RadioEngine

final class RouteMusicIndexTests: XCTestCase {
    let road = Road(points:[Point(latitude:0,longitude:0),Point(latitude:0,longitude:6)],duration:24_000)
    let artist = "1234567890123456789012"
    func recording(_ title: String, artistID: String, top: Bool = true, affinity: Double = 1,
                   energy: Energy = .automatic, seconds: Double = 200, genres: [String] = []) -> Favorite {
        Favorite(song:Song(id:title == "First" ? "4000000000000000000000" : "5000000000000000000000",
                           title:title,artist:"Test Act",seconds:seconds,spotifyArtistID:artistID),
                 energy:energy,fromTopTracks:top,affinity:affinity,artistGenres:genres)
    }
    func town(_ name: String, lat: Double = 0, lon: Double, artists: [[String]] = [], songs: [[String]] = []) -> RouteMusicIndex.Place {
        RouteMusicIndex.Place(name:name,latitude:lat,longitude:lon,population:10000,artists:artists,songs:songs)
    }
    func testExactArtistIdentityAndListeningAffinityChoosePersonalTrackLocally() throws {
        let index = RouteMusicIndex(places:[
            town("Near",lon:1,artists:[[artist,"123","740"]]),
            town("Off the road",lat:0.4,lon:1,artists:[[artist,"123","19"]]),
            town("Different performer with same name",lon:2,artists:[["unrelated","849","19"]])])
        let favorites = [recording("First",artistID:artist,affinity:0.3),recording("Most played",artistID:artist,affinity:5)]
        let hits = index.candidates(on:road,favorites:favorites,known:[])
        XCTAssertEqual(hits.count,1)
        let hit = try XCTUnwrap(hits.first?.story)
        XCTAssertEqual(hit.title,"Most played")
        XCTAssertEqual(hit.reason,"Test Act formed in Near.")
        XCTAssertEqual(hit.source,"https://www.wikidata.org/wiki/Q123#P740")
        XCTAssertEqual(hit.spotifyTrackID,favorites[1].song.id)
        let cue = CueTrack(title:hit.title,artist:hit.artist,spotifyTrackID:hit.spotifyTrackID)
        let slot = SoundtrackSlot(id:"p",label:hit.place,trigger:.nearby,path:[hit.point],radius:3000,reference:hit)
        let prompt = try SoundtrackGenerator.prompt(slots:[slot],taste:"",rejected:[cue])
        XCTAssertFalse(prompt.contains(hit.title))
        XCTAssertFalse(prompt.contains("Near"))
        let drive = try SoundtrackGenerator.program(name:"Road",slots:[slot],drafts:[DraftCue(slotID:"p",tracks:[cue])])
        XCTAssertEqual(drive.cues.first?.tracks.first?.spotifyTrackID,hit.spotifyTrackID)
        XCTAssertEqual(drive.cues.first?.source,hit.source)
        XCTAssertTrue(index.candidates(on:road,favorites:[],known:[]).isEmpty)
        let alternative = index.candidates(on:road,favorites:favorites,known:[],excluding:[cue.key])
        XCTAssertEqual(alternative.first?.story.title,"First")
        XCTAssertEqual(alternative.first?.story.source,hit.source)
        XCTAssertEqual(alternative.first?.story.spotifyTrackID,favorites[0].song.id)
    }
    func testBudgetsSpacingPinsAndSourceTypes() {
        let short = Road(points:[Point(latitude:0,longitude:0),Point(latitude:0,longitude:0.1)],duration:600)
        XCTAssertGreaterThan(RouteMusicIndex.scanFractions(for:road).count,2)
        XCTAssertEqual(RouteMusicIndex.scanFractions(for:short).count,1)
        let places = (1...11).map { i in
            town("Place \(i)",lon:Double(i)/2,songs:[["Song \(i)","Act \(i)","\(i)","840"]])
        } + [town("Wrong side trip",lat:0.06,lon:4,songs:[["Distant session","Act","33","483"]]),
             town("Duplicate",lon:1.501,songs:[["Song 3","Act 3","3","840"]])]
        let hits = RouteMusicIndex(places:places).candidates(on:road,favorites:[],known:[])
        let result = RouteMusicIndex.select(hits,on:road,limit:25,excluding:[CueTrack(title:"Song 5",artist:"Act 5").key],
                                           reserved:[road.length / 2])
        XCTAssertGreaterThan(result.count,3)
        XCTAssertLessThanOrEqual(result.count,RouteMusicIndex.budget(for:road))
        XCTAssertEqual(Set(result.map(\.title)).count,result.count)
        XCTAssertFalse(result.contains(where:{ ["Song 5","Song 6","Distant session"].contains($0.title) }))
        XCTAssertTrue(result.allSatisfy { $0.reason.contains("is set in") && $0.source.hasSuffix("#P840") })
        XCTAssertEqual(result.map(\.longitude),result.map(\.longitude).sorted())
    }
    func testShippedEvidenceDecodesAndHasProvenance() throws {
        let url = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/MusicPlaces.json")
        let index = try JSONDecoder().decode(RouteMusicIndex.self,from:Data(contentsOf:url))
        XCTAssertGreaterThan(index.places.count,4500)
        var artists = 0, songs = 0
        for place in index.places {
            XCTAssertTrue(Point(latitude:place.latitude,longitude:place.longitude).valid)
            for row in place.artists {
                XCTAssertEqual(row.count,3)
                XCTAssertEqual(row.first?.count,22)
                XCTAssertTrue(["19","740"].contains(row.last ?? ""))
            }
            for row in place.songs {
                XCTAssertGreaterThanOrEqual(row.count,4)
                XCTAssertTrue(["921","840","483"].contains(row[3]))
            }
            artists += place.artists.count; songs += place.songs.count
        }
        XCTAssertGreaterThan(artists,30_000)
        XCTAssertGreaterThan(songs,100)
    }
    func testUnmappedPlacesGetPersonalMusicWithEnergyAndPrivateIDs() throws {
        let route = [SoundtrackSlot(id:"open",label:"Road",trigger:.region,path:road.points,radius:700),
                     SoundtrackSlot(id:"end",label:"End",trigger:.arrival,path:[road.points.last!],radius:900)]
        let mellow = recording("First",artistID:artist,energy:.mellow)
        let upbeat = recording("Second",artistID:artist,energy:.upbeat)
        let picks = RouteMusicIndex.rotation(for:route,on:road,starting:Date(),energy:.mellow,favorites:[upbeat,mellow],excluding:[])
        XCTAssertEqual(picks["open"]?.map(\.title),["First"])
        XCTAssertEqual(picks["end"]?.map(\.title),["Second"])
        var slot = route[0]
        slot.libraryPicks = picks[slot.id] ?? []
        let draft = DraftCue(slotID:slot.id,tracks:slot.libraryPicks)
        XCTAssertEqual(SoundtrackGenerator.tracks(for:slot,draft:draft).first?.spotifyTrackID,mellow.song.id)
        let prompt = try SoundtrackGenerator.prompt(slots:[slot],taste:"",rejected:slot.libraryPicks)
        XCTAssertFalse(prompt.contains(mellow.song.id))
        XCTAssertFalse(prompt.contains("First"))
    }
    func testDefaultAccountChangesPacingWithDaylightEvenWithoutAnyGenres() {
        let origin = [SoundtrackSlot(id:"start",label:"Departure",trigger:.departure,path:[road.points[0]],radius:500)]
        let ordinary = recording("First",artistID:artist,seconds:238)
        let long = recording("Second",artistID:artist,seconds:305)
        func chosen(_ hour: Int, _ favorites: [Favorite]) -> String? {
            RouteMusicIndex.rotation(for:origin,on:road,starting:Date(timeIntervalSince1970:Double(hour*3600)),
                                     energy:.automatic,favorites:favorites,excluding:[])["start"]?.first?.title
        }
        XCTAssertEqual(chosen(12,[ordinary,long]),"First")
        XCTAssertEqual(chosen(23,[ordinary,long]),"Second")
        let ambient = recording("Second",artistID:artist,seconds:238,genres:["ambient folk"])
        XCTAssertEqual(chosen(23,[ordinary,ambient]),"Second")
    }
}
