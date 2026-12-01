import CoreLocation
import CryptoKit
import Foundation

private actor MusicEvidenceStore {
    static let shared = MusicEvidenceStore()
    private lazy var index: RouteMusicIndex = {
        guard let url = Bundle.main.url(forResource:"MusicPlaces",withExtension:"json"),
              let data = try? Data(contentsOf:url,options:.mappedIfSafe),
              let index = try? JSONDecoder().decode(RouteMusicIndex.self,from:data) else { return RouteMusicIndex(places:[]) }
        return index
    }()
    func candidates(_ road: Road, favorites: [Favorite], known: [Story], excluding: Set<String>) -> [RouteMusicIndex.Candidate] {
        index.candidates(on:road,favorites:favorites,known:known,excluding:excluding)
    }
}

enum RouteMusicResearch {
    static func stops(on road: Road, known: [Story], favorites: [Favorite], limit: Int = 26,
                      excluding: Set<String> = [], reserved: [Double] = [], online: Bool = false) async -> [SoundtrackSlot] {
        guard road.length > 0, limit > 0, !Task.isCancelled else { return [] }
        var candidates = await MusicEvidenceStore.shared.candidates(road,favorites:favorites,known:known,excluding:excluding)
        if online {
            let deadline = Date().addingTimeInterval(23)
            // Fill the largest gaps first, so even a slow provider can contribute.
            let fractions = RouteMusicIndex.scanFractions(for:road)
            let positions = reserved + candidates.map(\.along)
            func gap(_ f: Double) -> Double {
                positions.map { abs($0 - f * road.length) }.min() ?? min(f,1-f) * road.length
            }
            for fraction in fractions.sorted(by:{ gap($0) > gap($1) }) {
                let time = deadline.timeIntervalSinceNow
                guard !Task.isCancelled, time > 1, let p = road.point(atDistance:road.length * fraction) else { break }
                if let found = await lookup(p,seconds:min(time,9)) {
                    candidates += RouteMusicIndex(places:[]).candidates(on:road,favorites:favorites,known:found,excluding:excluding)
                }
            }
        }
        guard !Task.isCancelled else { return [] }
        let selected = RouteMusicIndex.select(candidates,on:road,limit:limit,excluding:excluding,reserved:reserved)
        return selected.map { story in
            let hash = SHA256.hash(data:Data(story.id.utf8)).prefix(8).map { String(format:"%02x",$0) }.joined()
            return SoundtrackSlot(id:"recording-" + hash,label:story.place,trigger:.nearby,
                                  path:[story.point],radius:story.areaRadius ?? 750,reference:story)
        }
    }

    private static func lookup(_ point: Point, seconds: Double) async -> [Story]? {
        await withTaskGroup(of:[Story]?.self) { group in
            group.addTask {
                let location = CLLocation(latitude:point.latitude,longitude:point.longitude)
                let town = try? await Town.find(location)
                guard !Task.isCancelled else { return nil }
                return try? await MusicMap.shared.stories(near:point,town:town)
            }
            group.addTask {
                try? await Task.sleep(nanoseconds:UInt64(seconds * 1_000_000_000))
                return nil
            }
            let first = await group.next()
            group.cancelAll()
            return first ?? nil
        }
    }
}
