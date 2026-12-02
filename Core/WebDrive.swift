import Foundation

struct WebDriveSchedule: Codable {
    struct Track: Codable {
        let title: String
        let artist: String
        let chapter: String
        let atKm: Double
        let atMin: Double
        var reason: String? = nil
        var source: String? = nil
        var fileReference: String? = nil
        var communityId: String? = nil
        var sourceURL: URL? {
            guard let raw = source ?? fileReference, raw.count <= 2048, let url = URL(string:raw),
                  url.scheme?.lowercased() == "https", let host = url.host, url.port == nil,
                  url.user == nil, url.password == nil,
                  host.range(of:#"^[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}$"#,options:.regularExpression) != nil else { return nil }
            return url
        }
        var pinned: Bool? = nil
        var placeCue: Bool? = nil
        var spotifyId: String? = nil
        var durationMs: Double? = nil
        var targetMin: Double? = nil
        var scope: String? = nil
        var regionId: String? = nil
        var regionStartKm: Double? = nil
        var regionEndKm: Double? = nil
        var sequenceId: String? = nil
        var sequenceIndex: Int? = nil
        var sequenceCount: Int? = nil
        var work: String? = nil
        var cue: CueTrack { CueTrack(title:title,artist:artist,spotifyTrackID:spotifyId) }
    }
    let id: UUID
    let points: [Point]
    let distanceKm: Double
    let durationMin: Double
    let tracks: [Track]

    static func validText(_ text: String, limit: Int) -> Bool {
        !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && text.count <= limit &&
            text.rangeOfCharacter(from:.controlCharacters) == nil
    }

    func validate() throws {
        guard (2...300000).contains(points.count), points.allSatisfy(\.valid),
              distanceKm.isFinite, durationMin.isFinite, distanceKm > 0, durationMin > 0,
              distanceKm <= 100000, durationMin <= 200000,
              (1...20000).contains(tracks.count) else { throw RadioError("This drive has invalid geometry, length, or track count.") }
        var lastKm = -1.0, lastMin = -1.0, lastEnd = -1.0
        for track in tracks {
            let targetOK = track.targetMin.map { $0.isFinite && (0...durationMin).contains($0) } ?? true
            let queuedPin = track.pinned == true && track.targetMin != nil && lastMin >= 0 &&
                abs(track.atMin - lastEnd) <= 0.05 && track.atMin <= durationMin + 60 * Double(min(60,tracks.count))
            guard Self.validText(track.title,limit:200), Self.validText(track.artist,limit:200),
                  track.spotifyId.map(CueTrack.validID) ?? true,
                  Self.validText(track.chapter,limit:200),
                  track.reason.map({ $0.count <= 2000 }) ?? true,
                  (0...distanceKm+0.05).contains(track.atKm), targetOK, track.atMin.isFinite, track.atMin >= 0,
                  track.atMin <= durationMin + 0.05 || queuedPin,
                  track.atKm + 0.001 >= lastKm, track.atMin + 0.001 >= lastMin else {
                throw RadioError("A scheduled song has invalid text, timing, or route order.")
            }
            lastKm = track.atKm; lastMin = track.atMin
            let ms = track.durationMs ?? 240000
            lastEnd = lastMin + ((20000...3600000).contains(ms) ? ms / 60000 : 4)
        }
        guard Road(points:points,duration:durationMin*60).length > 5 else { throw RadioError("The road trace is too short.") }
    }

    static func imported(_ data: Data) throws -> DriveProgram {
        struct Place: Decodable { let name: String }
        struct Geometry: Decodable { let from: Place, to: Place, distanceKm: Double, durationMin: Double, points: [[Double]] }
        struct Program: Decodable { let tracks: [Track]; let seed: Int? }
        struct File: Decodable { let format: String, version: Int, road: Geometry, program: Program }
        let file = try JSONDecoder().decode(File.self,from:data)
        guard file.format == "road-trip-radio-drive", file.version == 1,
              validText(file.road.from.name,limit:200), validText(file.road.to.name,limit:200),
              file.road.points.allSatisfy({ $0.count == 2 }) else { throw RadioError("Choose a version 1 Road Trip Radio drive.") }
        let points = file.road.points.map { Point(latitude:$0[0],longitude:$0[1]) }
        let schedule = Self(id:UUID(),points:points,distanceKm:file.road.distanceKm,durationMin:file.road.durationMin,tracks:file.program.tracks)
        let title = "\(file.road.from.name.prefix(62)) → \(file.road.to.name.prefix(62))" +
            (file.program.seed.map { " · \($0)" } ?? "")
        return try DriveProgram(version:1,name:title,cues:[],origin:points.first,webSchedule:schedule).validated()
    }
}

/// Uses route position to join/rejoin the tracklist, retaining the sequence while the vehicle is on the route.
struct ScheduledDrive {
    let schedule: WebDriveSchedule
    let road: Road
    private(set) var used: Set<Int>
    init(_ schedule: WebDriveSchedule, used: Set<Int> = []) {
        self.schedule = schedule
        road = Road(points:schedule.points,duration:schedule.durationMin*60)
        self.used = used.filter { schedule.tracks.indices.contains($0) }
    }
    func position(_ context: DriveContext) -> Double? {
        let projection = road.projection(context.point)
        guard projection.away <= 750, road.length > 0 else { return nil }
        if context.speed >= 4, let heading = context.heading, heading >= 0,
           let a = road.point(atDistance:max(0,projection.along-40)),
           let b = road.point(atDistance:min(road.length,projection.along+100)) {
            let delta = a.offset(to:b), direction = heading * .pi / 180
            let forward = delta.east*sin(direction) + delta.north*cos(direction)
            if forward < -0.5*hypot(delta.east,delta.north) { return nil }
        }
        return projection.along / road.length * schedule.distanceKm
    }
    /// Pins have a short timing window. Ordinary songs follow their authored order while they fit this stretch.
    func candidates(km: Double, speed: Double, remaining: Double, lookAhead: Bool = false) -> [Int] {
        let pace = min(50,max(2,speed>=2 ? speed : schedule.distanceKm*1000/(schedule.durationMin*60)))
        let projected = km + max(0,remaining)*pace/1000
        let tolerance = max(0.35,pace*35/1000)
        let previous = used.max()
        let continuation: Int? = previous.flatMap { i -> Int? in
            let next = i+1
            guard schedule.tracks.indices.contains(next),
                  let work = schedule.tracks[i].sequenceId, work == schedule.tracks[next].sequenceId,
                  let part = schedule.tracks[i].sequenceIndex, schedule.tracks[next].sequenceIndex == part+1 else { return nil }
            return next
        }
        var pins: [Int] = [], places: [Int] = [], normal: [Int] = []
        for (i,track) in schedule.tracks.enumerated() where !used.contains(i) {
            let due = track.atKm, until = due-km
            if i == continuation || (track.sequenceIndex ?? 1) > 1 { continue }
            if track.scope == "region", let start = track.regionStartKm, let end = track.regionEndKm,
               start.isFinite, end.isFinite, start <= due, due <= end {
                if km <= end && projected >= start && due <= projected + tolerance { places.append(i) }
                continue
            }
            if track.pinned == true || track.placeCue == true {
                if until >= -tolerance && due <= projected + (lookAhead ? max(6,pace*240/1000) : tolerance) {
                    if track.pinned == true { pins.append(i) } else { places.append(i) }
                }
            } else if until >= -max(0.9,pace*110/1000) && due <= projected + max(2,pace*(lookAhead ? 720 : 250)/1000) {
                normal.append(i)
            }
        }
        return Array(pins.prefix(4)) + [continuation].compactMap { $0 } + Array(places.prefix(3)) + Array(normal.prefix(5))
    }
    func key(_ index: Int) -> String { "scheduled|\(schedule.id.uuidString)|\(index)" }
    mutating func record(_ pick: Pick) {
        guard let moment = pick.momentID, let i = Int(moment.split(separator:"|").last ?? ""), schedule.tracks.indices.contains(i), moment == key(i) else { return }
        used.insert(i)
    }
    mutating func next(km: Double, speed: Double, remaining: Double, current: Song,
                       resolved: [String:Song], missing: Set<String>) -> Pick? {
        for i in candidates(km:km,speed:speed,remaining:remaining) {
            let track = schedule.tracks[i], songKey = track.cue.resolutionKey
            if missing.contains(songKey) { continue }
            guard let song = resolved[songKey] else { return nil }
            if song.id == current.id { used.insert(i); continue }
            return Pick(song:song,reason:track.reason ?? track.chapter,source:track.sourceURL,momentID:key(i),personal:track.pinned == true)
        }
        return nil
    }
}
