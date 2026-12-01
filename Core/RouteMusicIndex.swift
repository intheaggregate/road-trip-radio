import Foundation

/// Geographic statements about music. Artist identities are matched to the
/// primary Spotify performer locally, never inferred from a name or genre.
struct RouteMusicIndex: Decodable {
    struct Place: Decodable {
        let name: String, latitude: Double, longitude: Double, population: Int
        let artists: [[String]], songs: [[String]]
    }
    let places: [Place]

    struct Pacing {
        let seconds: Double, genres: [String]
        init(energy: Energy, speed: Double, terrain: String = "") {
            seconds = energy == .mellow ? 300 : energy == .upbeat ? 175 : speed > 23 ? 245 : 210
            if terrain.localizedCaseInsensitiveContains("changing elevation") {
                genres = ["atmospheric","black metal","post-rock","ambient","dark folk"]
            } else if energy == .mellow { genres = ["ambient","dream pop","folk","acoustic","downtempo","cool jazz"] }
            else if energy == .upbeat { genres = ["punk","dance","funk","disco","garage rock","drum and bass"] }
            else { genres = ["indie rock","country rock","soul","americana","power pop"] }
        }
        func fit(_ recording: Favorite) -> Double {
            // Artist-level genre hints never establish the mood of a particular song.
            let style = recording.artistGenres.contains { genre in genres.contains(where:{ genre.contains($0) }) }
            let duration = recording.song.seconds
            let length = duration > 0 ? max(-14, 8 - 20 * abs(log(duration / seconds))) : 0
            return length + (style ? 9 : 0)
        }
    }

    struct Candidate {
        let story: Story
        let along: Double, score: Double
        var key: String { CueTrack(title:story.title,artist:story.artist).key }
    }

    static func budget(for road: Road) -> Int {
        min(26, max(1, Int(ceil(max(road.length / 55_000, road.duration / 2700)))))
    }

    static func scanFractions(for road: Road) -> [Double] {
        let count = min(10, max(1, Int(ceil(road.length / 115_000))))
        return (0..<count).map { (Double($0) + 0.5) / Double(count) }
    }

    /// A connected listener can build ordinary chapters even where nobody
    /// has documented a local song. Track duration controls the pacing when
    /// the listener and the provider have supplied no style information.
    static func rotation(for slots: [SoundtrackSlot], on road: Road, starting: Date, energy: Energy,
                         favorites: [Favorite], excluding: Set<String>) -> [String:[CueTrack]] {
        var selected = [String:[CueTrack]](), used = excluding, performerCounts = [String:Int]()
        let open = slots.filter { slot in
            slot.lockedTrack == nil && slot.reference == nil && !slot.path.isEmpty &&
                [.departure,.arrival,.region,.longStretch].contains(slot.trigger)
        }
        for (index,slot) in open.enumerated() {
            let mid = slot.path[slot.path.count / 2]
            let along = road.projection(mid).along
            let elapsed = road.length > 0 ? road.duration * along / road.length : 0
            let solar = (starting.timeIntervalSince1970 + elapsed + mid.longitude * 240).truncatingRemainder(dividingBy:86400)
            let hour = (solar + 86400).truncatingRemainder(dividingBy:86400) / 3600
            let target: Energy = energy != .automatic ? energy : hour < 6 || hour >= 20 ? .mellow :
                (slot.trigger == .longStretch || slot.trigger == .arrival ? .upbeat : .cruise)
            let speed = road.duration > 0 ? road.length / road.duration : 0
            let pacing = Pacing(energy:target,speed:speed,terrain:slot.label)
            let stretch = slot.trigger == .region || slot.trigger == .longStretch
            var options = favorites.filter { !used.contains(CueTrack(title:$0.song.title,artist:$0.song.artist).key) }
            let available = Set(options.map { CueTrack(title:$0.song.title,artist:$0.song.artist).key }).count
            let count = min(stretch ? 5 : 1, max(1, available - (open.count - index - 1)))
            for _ in 0..<count {
                func score(_ f: Favorite) -> Double {
                    // User labels are stronger evidence than artist-level genre hints.
                    let match = f.energy == target ? 29.0 : f.energy == .automatic ? 6.0 : 0
                    return match + pacing.fit(f) + (f.fromTopTracks ? 5 : 0) + f.affinity -
                        Double(performerCounts[f.song.artist.lowercased(),default:0]) * 17
                }
                guard let best = options.max(by:{ a, b in
                    let x = score(a), y = score(b)
                    return x == y ? a.song.id > b.song.id : x < y
                }) else { break }
                let song = best.song, pick = CueTrack(title:song.title,artist:song.artist,spotifyTrackID:song.id)
                selected[slot.id,default:[]].append(pick)
                used.insert(pick.key)
                performerCounts[song.artist.lowercased(),default:0] += 1
                options.removeAll { CueTrack(title:$0.song.title,artist:$0.song.artist).key == pick.key }
            }
        }
        return selected
    }

    func candidates(on road: Road, favorites: [Favorite], known: [Story], excluding: Set<String> = []) -> [Candidate] {
        guard road.length > 0 else { return [] }
        let ranked = favorites.sorted { a, b in
            if a.fromTopTracks != b.fromTopTracks { return a.fromTopTracks }
            if a.affinity != b.affinity { return a.affinity > b.affinity }
            return a.song.id < b.song.id
        }
        var byArtist = [String:Favorite](), byTrack = [String:Favorite]()
        for liked in ranked {
            let track = CueTrack(title:liked.song.title,artist:liked.song.artist)
            guard !excluding.contains(track.key) else { continue }
            if byTrack[track.key] == nil { byTrack[track.key] = liked }
            if let id = liked.song.spotifyArtistID, byArtist[id] == nil { byArtist[id] = liked }
        }
        // Only project plausible locations onto the detailed driving polyline.
        // Each point of it is within 6 km along the road of one sample.
        let intervals = max(1, Int(ceil(road.length / 12_000)))
        var bands = [Int:[Point]]()
        for i in 0...intervals {
            if let p = road.point(atDistance:road.length * Double(i) / Double(intervals)) {
                bands[Int(floor(p.latitude)),default:[]].append(p)
            }
        }
        var results = [Candidate]()
        func add(_ story: Story, score: Double, at projection: (along: Double, away: Double)) {
            let radius = story.areaRadius ?? 750
            guard story.valid, projection.away <= radius else { return }
            results.append(Candidate(story:story,along:projection.along,score:score - 8 * projection.away / max(1, radius)))
        }
        for var story in known {
            let favorite = byTrack[CueTrack(title:story.title,artist:story.artist).key]
            if let favorite { story.spotifyTrackID = favorite.song.id }
            add(story, score:favorite == nil ? 76 : 121, at:road.projection(story.point))
        }
        for place in places {
            guard !place.songs.isEmpty || place.artists.contains(where:{ $0.count == 3 && byArtist[$0[0]] != nil }) else { continue }
            let p = Point(latitude:place.latitude,longitude:place.longitude)
            let band = Int(floor(p.latitude))
            guard ((band - 1)...(band + 1)).contains(where:{ latitude in
                bands[latitude]?.contains(where:{ $0.distance(to:p) < 23_000 }) ?? false
            }) else { continue }
            let pos = road.projection(p)
            let radius = min(14_000.0, max(2_500.0, sqrt(Double(place.population)) * 9))
            func story(_ title: String, _ artist: String, _ reason: String, _ q: String, _ property: String,
                       radius: Double, favorite: Favorite?) -> Story {
                Story(place:place.name,latitude:p.latitude,longitude:p.longitude,title:title,artist:artist,
                      reason:reason,source:"https://www.wikidata.org/wiki/Q" + q + "#P" + property,
                      areaRadius:radius,spotifyTrackID:favorite?.song.id)
            }
            for row in place.songs where row.count >= 4 {
                let (title, artist, entity, property) = (row[0], row[1], row[2], row[3])
                let reason: String, range: Double
                switch property {
                case "921": reason = "\(place.name) is a documented subject of \(title)."; range = radius
                case "840": reason = "\(title) is set in \(place.name)."; range = radius
                case "483": reason = "\(title) was recorded at \(place.name)."; range = 2_500
                default: continue
                }
                let favorite = byTrack[CueTrack(title:title,artist:artist).key]
                add(story(title,artist,reason,entity,property,radius:range,favorite:favorite),
                    score:favorite == nil ? 78 : 126, at:pos)
            }
            for row in place.artists where row.count == 3 {
                guard let favorite = byArtist[row[0]] else { continue }
                let song = favorite.song
                let reason: String
                switch row[2] {
                case "740": reason = "\(song.artist) formed in \(place.name)."
                case "19": reason = "\(song.artist) was born in \(place.name)."
                default: continue
                }
                add(story(song.title,song.artist,reason,row[1],row[2],radius:radius,favorite:favorite),
                    score:(favorite.fromTopTracks ? 107 : 98) + min(7, favorite.affinity), at:pos)
            }
        }
        return results
    }

    /// Give each stretch a chance before assigning remaining spaces by evidence
    /// strength. A recording, performer or very close stop only gets one turn.
    static func select(_ candidates: [Candidate], on road: Road, limit: Int,
                       excluding: Set<String> = [], reserved: [Double] = []) -> [Story] {
        let count = min(limit, budget(for:road))
        guard count > 0, road.length > 0 else { return [] }
        let spacing = max(1200, min(16_000, road.length / Double(count) * 0.30))
        let ordered = candidates.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.along != $1.along { return $0.along < $1.along }
            return $0.story.id < $1.story.id
        }
        var used = excluding, performers = Set<String>(), positions = reserved
        var chosen = [Candidate]()
        func include(_ item: Candidate) -> Bool {
            let artist = item.story.artist.lowercased()
            guard !used.contains(item.key), !performers.contains(artist),
                  !positions.contains(where:{ abs($0 - item.along) < spacing }) else { return false }
            used.insert(item.key); performers.insert(artist); positions.append(item.along); chosen.append(item)
            return true
        }
        var filled = Set<Int>()
        for item in ordered {
            let section = min(count - 1, Int(item.along / road.length * Double(count)))
            if !filled.contains(section), include(item) { filled.insert(section) }
        }
        for item in ordered where chosen.count < count { _ = include(item) }
        return chosen.sorted { $0.along < $1.along }.map(\.story)
    }
}
