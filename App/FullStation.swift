import Foundation

enum FullStation {
    typealias Row = [String:Any]

    private static func recording(_ song: Song) -> Row {
        var row:Row=["title":song.title,"artist":song.artist,"spotifyId":song.id,"durationMs":Int(song.seconds*1000)]
        row["spotifyArtistId"]=song.spotifyArtistID; row["spotifyArtistIds"]=song.spotifyArtistIDs
        row["albumId"]=song.albumId; row["albumName"]=song.albumName; row["albumType"]=song.albumType
        row["discNumber"]=song.discNumber; row["trackNumber"]=song.trackNumber; row["totalTracks"]=song.totalTracks
        return row
    }

    private static func completeWorks(_ songs:[Row], packs:[Row], engine: URL, avoided: Set<String>, loadAlbum:(String) async throws -> [Song]) async throws -> [String:[Row]] {
        let input=try JSONSerialization.data(withJSONObject:["tracks":songs,"semanticPacks":packs])
        let ids=try await Task.detached(priority:.userInitiated){
            try StationScorer.sequenceAlbums(tracks:input,engineURL:engine)
        }.value
        var releases=[String:[Row]]()
        for id in ids {
            try Task.checkCancellation()
            do {
                let tracks=try await loadAlbum(id)
                releases[id]=tracks.filter { !avoided.contains(CueTrack(title:$0.title,artist:$0.artist).key) }.map(recording)
            }
            catch is CancellationError { throw CancellationError() }
            catch let error as ServiceError where error.status==404 || error.status==403 { continue }
            catch { break }
        }
        return releases
    }

    static func forecast(_ road: Road, departure: Date) async -> [Row] {
        let n = min(9,max(2,Int(ceil(road.duration/4800))+1))
        let samples = (0..<n).compactMap { i -> (Double,Point,Double)? in
            let f = Double(i)/Double(n-1)
            guard let p = road.point(atDistance:road.length*f) else { return nil }
            return (road.length*f/1000,p,departure.timeIntervalSince1970+road.duration*f)
        }
        guard samples.count == n, var url = URLComponents(string:"https://api.open-meteo.com/v1/forecast") else { return [] }
        func coord(_ x:Double) -> String { String(format:"%.2f",locale:Locale(identifier:"en_US_POSIX"),x) }
        url.queryItems = [
            URLQueryItem(name:"latitude",value:samples.map { coord($0.1.latitude) }.joined(separator:",")),
            URLQueryItem(name:"longitude",value:samples.map { coord($0.1.longitude) }.joined(separator:",")),
            URLQueryItem(name:"hourly",value:"weather_code,temperature_2m,wind_speed_10m,is_day"),URLQueryItem(name:"timeformat",value:"unixtime"),
            URLQueryItem(name:"timezone",value:"GMT"),URLQueryItem(name:"forecast_days",value:String(min(16,max(2,Int(ceil(road.duration/86400))+2))))
        ]
        guard let endpoint = url.url else { return [] }
        do {
            var req=URLRequest(url:endpoint);req.timeoutInterval=9
            let (data,response)=try await URLSession.shared.data(for:req)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let values=try JSONSerialization.jsonObject(with:data) as? [Row], values.count == n else { return [] }
            return samples.enumerated().map { index,sample in
                let forecast=values[index],hourly=forecast["hourly"] as? Row ?? [:],times=hourly["time"] as? [Double] ?? []
                var row:Row=["km":sample.0,"lat":sample.1.latitude,"lon":sample.1.longitude]
                row["elevationM"]=forecast["elevation"] as? Double
                if let i=times.lastIndex(where:{ $0 <= sample.2 }), sample.2-times[i]<3600 {
                    for (field,key) in [("weather_code","weatherCode"),("temperature_2m","temperatureC"),("wind_speed_10m","windKph")] {
                        if let a=hourly[field] as? [Any], a.indices.contains(i), let v=a[i] as? NSNumber { row[key]=v }
                    }
                    if let a=hourly["is_day"] as? [Int], a.indices.contains(i) { row["isDay"]=a[i]==1 }
                }
                return row
            }
        } catch { return [] }
    }

    private static func routeGeometry(_ mapped:BuilderRoute,from:String,to:String,slots:[SoundtrackSlot]) throws -> Row {
        let road=mapped.road
        guard let first=road.points.first, let last=road.points.last else {
            throw RadioError("The map or the bundled station scorer is unavailable.")
        }
        func location(_ id:String,_ name:String,_ p:Point)->Row { ["id":id,"name":name,"lat":p.latitude,"lon":p.longitude] }
        let a=location("native-from",from,first), b=location("native-to",to,last)
        var geometry:Row=["from":a,"to":b,"points":road.points.map { [$0.latitude,$0.longitude] },"distanceKm":road.length/1000,
                          "durationMin":road.duration/60,"segments":mapped.stationSegments,"timeProfile":mapped.stationTimeProfile,"source":"Apple Maps"]
        geometry["highwayEntryKm"]=mapped.stationSegments.first { ["motorway","highway"].contains($0["kind"] as? String ?? "") }?["startKm"]
        geometry["via"]=slots.filter{$0.id=="via"}.compactMap { slot -> Row? in
            guard let p=slot.path.first else { return nil }
            var via=location("via",slot.label.replacingOccurrences(of:"Passing ",with:""),p)
            via["km"]=road.projection(p).along/1000;return via
        }
        return geometry
    }
    static func chatRequest(_ mapped:BuilderRoute,from:String,to:String,date:Date,conditions:[Row]) async throws -> ChatTripRequest {
        guard let engine=Bundle.main.url(forResource:"StationScore",withExtension:"js") else { throw RadioError("The music catalog is unavailable.") }
        let geometry=try routeGeometry(mapped,from:from,to:to,slots:mapped.slots)
        let data=try JSONSerialization.data(withJSONObject:["road":geometry,"conditions":conditions,"departureMs":date.timeIntervalSince1970*1000])
        return try await Task.detached(priority:.userInitiated){try StationScorer.chatRequest(data,engineURL:engine)}.value
    }
    static func build(_ mapped: BuilderRoute, from: String, to: String, slots: [SoundtrackSlot], pins: [Pin], favorites: [Favorite],
                      energy: Energy, taste: String, avoided: Set<String>, date: Date,
                      conditions:[Row],contextPacks:[Data],communityEntries:[Row] = [],loadAlbum:(String) async throws -> [Song]) async throws -> DriveProgram {
        let road=mapped.road,geometry=try routeGeometry(mapped,from:from,to:to,slots:slots)
        guard let a=geometry["from"] as? Row,let b=geometry["to"] as? Row,let url=Bundle.main.url(forResource:"StationScore",withExtension:"js") else { throw RadioError("The music catalog is unavailable.") }
        var songs=[Row](), seen=Set<String>()
        for f in favorites.sorted(by:{ $0.affinity > $1.affinity }) {
            let s=f.song
            guard !avoided.contains(CueTrack(title:s.title,artist:s.artist).key), seen.insert(s.id).inserted else { continue }
            var t=recording(s)
            t["weight"]=max(2,5+f.affinity); t["genres"]=f.artistGenres
            songs.append(t)
        }
        var rituals:[Row]=slots.compactMap { slot in
            guard let track=slot.lockedTrack else { return nil }
            var row:Row=["id":slot.id,"label":slot.label,"title":track.title,"artist":track.artist,"reason":"Your requested song for "+slot.label+"."]
            row["spotifyId"]=track.spotifyTrackID
            switch slot.trigger {
            case .departure,.arrival: row["trigger"]=slot.trigger.rawValue
            case .highwayOpening: row["trigger"]="highway";row["fallback"]="departure"
            case .nearby:
                guard let p=slot.path.first else { return nil }
                row["trigger"]="nearby";row["lat"]=p.latitude;row["lon"]=p.longitude;row["radiusKm"]=slot.radius/1000
            default: row["trigger"]="distance";row["km"]=min(road.length,max(0,mapped.position(slot)))/1000
            }
            return row
        }
        for pin in pins {
            rituals.append(["id":pin.id.uuidString,"label":pin.place,"title":pin.song.title,"artist":pin.song.artist,"spotifyId":pin.song.id,
                            "trigger":"nearby","lat":pin.point.latitude,"lon":pin.point.longitude,"radiusKm":1.5,"reason":pin.note])
        }
        try Task.checkCancellation()
        let vibe = energy == .automatic ? "auto" : energy == .mellow ? "after-dark" : energy == .upbeat ? "second-wind" : "windows-down"
        var input:Row=["from":a,"to":b,"road":geometry,"conditions":conditions,"vibe":vibe,"taste":taste,
                       "rituals":rituals,"seed":Int.random(in:1...Int(Int32.max)),"departureTime":ISO8601DateFormatter().string(from:date)]
        let packs=try contextPacks.compactMap { try JSONSerialization.jsonObject(with:$0) as? Row }
        input["semanticPacks"]=packs
        input["communityEntries"]=communityEntries.filter { entry in
            guard let title=entry["title"] as? String, let artist=entry["artist"] as? String else { return false }
            return !avoided.contains(CueTrack(title:title,artist:artist).key)
        }
        if !songs.isEmpty {
            input["profile"]=["tracks":songs]
            input["albumRecordings"]=try await completeWorks(songs,packs:packs,engine:url,avoided:avoided,loadAlbum:loadAlbum)
        }
        let data=try JSONSerialization.data(withJSONObject:input)
        let result=try await Task.detached(priority:.userInitiated){try StationScorer.build(settings:data,engineURL:url)}.value
        try Task.checkCancellation()
        return result
    }
}
