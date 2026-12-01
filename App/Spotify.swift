import AuthenticationServices
import CryptoKit
import Foundation
import Security
import UIKit

typealias Object = [String: Any]

enum Vault {
    static func data(_ key: String) -> Data? {
        var query = attributes(key)
        query[kSecReturnData as String] = true
        var value: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &value) == errSecSuccess else { return nil }
        return value as? Data
    }
    static func save(_ data: Data?, key: String) throws {
        let query = attributes(key)
        guard let data else { SecItemDelete(query as CFDictionary); return }
        let fields: Object = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(query as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(fields) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw RadioError("The iPhone Keychain could not save this connection.") }
    }
    private static func attributes(_ key: String) -> Object {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "RoadTripRadio", kSecAttrAccount as String: key]
    }
}

struct ServiceError: LocalizedError {
    let status: Int
    let wait: Double
    let message: String
    var errorDescription: String? { message }
}
enum Network {
    static func url(_ base: String, _ query: [String: String] = [:]) throws -> URL {
        guard var parts = URLComponents(string: base) else { throw RadioError("Invalid service address.") }
        if !query.isEmpty { parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let url = parts.url else { throw RadioError("Invalid service address.") }
        return url
    }
    static func json(_ request: URLRequest) async throws -> Object {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw RadioError("The service did not send an HTTP response.") }
        guard (200...299).contains(http.statusCode) else {
            let body = (try? JSONSerialization.jsonObject(with: data)) as? Object
            let message = (body?["error"] as? Object)?["message"] as? String ?? body?["error_description"] as? String ?? body?["message"] as? String
            throw ServiceError(status: http.statusCode, wait: Double(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 30,
                               message: message ?? "Service returned HTTP \(http.statusCode).")
        }
        if data.isEmpty { return [:] }
        guard let object = try JSONSerialization.jsonObject(with: data) as? Object else { throw RadioError("Unexpected service response.") }
        return object
    }
}

private struct Credentials: Codable {
    var access: String
    var refresh: String
    var expires: Date
    var client: String
    var scope: String?
}

extension Device {
    init?(_ json: Object) {
        guard let id = json["id"] as? String, !id.isEmpty, json["is_restricted"] as? Bool != true else { return nil }
        self.init(id:id,name:json["name"] as? String ?? "Spotify device",
                  type:json["type"] as? String ?? "",active:json["is_active"] as? Bool ?? false)
    }
}
struct Player {
    let device: Device?
    let playing: Bool
    let track: Song?
    let remaining: Double
}
struct LibraryList: Identifiable, Codable, Hashable {
    let id: String, name: String
}
extension Song {
    init?(spotify json: Object) {
        guard json["is_local"] as? Bool != true, json["is_playable"] as? Bool != false,
              (json["type"] as? String ?? "track") == "track",
              let id = json["id"] as? String, id.range(of: "^[A-Za-z0-9]{22}$", options: .regularExpression) != nil,
              let title = json["name"] as? String, let artist = (json["artists"] as? [Object])?.first?["name"] as? String else { return nil }
        let album = json["album"] as? Object
        let images = album?["images"] as? [Object]
        let performerIDs = (json["artists"] as? [Object])?.compactMap { $0["id"] as? String }
        self.init(id: id, title: title, artist: artist, seconds: (json["duration_ms"] as? Double ?? 0) / 1000,
                  artwork: (images?.first?["url"] as? String).flatMap(URL.init(string:)),
                  spotifyArtistID: performerIDs?.first, spotifyArtistIDs: performerIDs,
                  albumId: album?["id"] as? String, albumName: album?["name"] as? String,
                  albumType: album?["album_type"] as? String, discNumber:json["disc_number"] as? Int,
                  trackNumber:json["track_number"] as? Int, totalTracks:album?["total_tracks"] as? Int)
    }
}

@MainActor
final class Spotify: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let callback = "roadtripradio://spotify-callback"
    private var credentials = Vault.data("spotify").flatMap { try? JSONDecoder().decode(Credentials.self, from: $0) }
    private var refreshTask: Task<Credentials, Error>?
    private var session: ASWebAuthenticationSession?
    private var generation = UUID()
    private var incompleteRotations: [String:(offset:Int,songs:[Song],updated:Date)] = [:]
    private var sequenceReleases: [String:[Song]] = [:]
    var connected: Bool { credentials != nil }
    var canReadTop: Bool { credentials?.scope?.split(separator:" ").contains("user-top-read") == true }

    private func sharedClientID() async throws -> String {
        if let file = Bundle.main.url(forResource:"SpotifyApp",withExtension:"json"),
           let data = try? Data(contentsOf:file),
           let id = (try? JSONDecoder().decode(SpotifyRegistration.self,from:data))?.validID {
            return id
        }
        let source = URL(string:"https://raw.githubusercontent.com/intheaggregate/road-trip-radio/main/Resources/SpotifyApp.json")!
        var request = URLRequest(url:source,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:10)
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        let (data, response) = try await URLSession.shared.data(for:request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw RadioError("Couldn’t reach the station’s Spotify registration. Try logging in again in a moment.")
        }
        guard let id = (try? JSONDecoder().decode(SpotifyRegistration.self,from:data))?.validID else {
            throw RadioError("Spotify login is waiting for the station owner to activate the shared registration.")
        }
        return id
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }
    private func install(_ value: Credentials) throws {
        try Vault.save(JSONEncoder().encode(value), key: "spotify")
        credentials = value
    }
    func disconnect() {
        incompleteRotations.removeAll()
        sequenceReleases.removeAll()
        generation = UUID(); session?.cancel(); session = nil; refreshTask?.cancel(); refreshTask = nil
        credentials = nil; try? Vault.save(nil, key: "spotify")
    }
    private func random() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let result = bytes.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!) }
        guard result == errSecSuccess else { throw RadioError("Could not start secure sign-in.") }
        return base64url(Data(bytes))
    }
    private func base64url(_ value: Data) -> String {
        value.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    func connect() async throws {
        let attempt = generation
        let client = try await sharedClientID()
        guard attempt == generation else { throw CancellationError() }
        let verifier = try random(), state = try random()
        let challenge = base64url(Data(SHA256.hash(data: Data(verifier.utf8))))
        let url = try Network.url("https://accounts.spotify.com/authorize", [
            "client_id": client, "response_type": "code", "redirect_uri": Self.callback,
            "code_challenge_method": "S256", "code_challenge": challenge, "state": state,
            "scope": "user-top-read user-read-playback-state user-modify-playback-state user-library-read playlist-read-private playlist-read-collaborative"
        ])
        let callback: URL = try await withCheckedThrowingContinuation { continuation in
            let web = ASWebAuthenticationSession(url: url, callbackURLScheme: "roadtripradio") { url, error in
                if let url { continuation.resume(returning: url) }
                else { continuation.resume(throwing: error ?? RadioError("Spotify sign-in closed.")) }
            }
            web.presentationContextProvider = self
            self.session = web
            if !web.start() { continuation.resume(throwing: RadioError("Could not open Spotify sign-in.")) }
        }
        defer { session = nil }
        let fields = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard callback.host == "spotify-callback", fields.first(where: { $0.name == "state" })?.value == state,
              let code = fields.first(where: { $0.name == "code" })?.value else { throw RadioError("Spotify did not authorize the connection.") }
        var value = try await Self.exchange(client:client, fields:["grant_type":"authorization_code", "code":code, "redirect_uri":Self.callback, "code_verifier":verifier], previous:nil)
        // Spotify may complete OAuth for an account that cannot use a development-mode app.
        var probe = URLRequest(url:try Network.url("https://api.spotify.com/v1/me/top/tracks",["limit":"1"]))
        probe.setValue("Bearer " + value.access,forHTTPHeaderField:"Authorization")
        do {
            let page = try await Network.json(probe)
            guard page["items"] is [Object] else { throw RadioError("Spotify couldn't read this account’s listening data. Please try logging in again.") }
            if value.scope == nil { value.scope = "user-top-read" }
        }
        catch let error as ServiceError where error.status == 403 {
            throw RadioError("Spotify hasn’t granted this account access to the station. For a private preview, the owner can add your Spotify account to the tester list.")
        }
        guard attempt == generation else { throw CancellationError() }
        try install(value)
    }
    private static func exchange(client: String, fields: [String:String], previous: Credentials?) async throws -> Credentials {
        var req = URLRequest(url: URL(string:"https://accounts.spotify.com/api/token")!)
        req.httpMethod = "POST"; req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField:"Content-Type")
        let all = fields.merging(["client_id":client]) { _, new in new }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn:"-._~"))
        req.httpBody = Data(all.map { key, value in key + "=" + (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "") }.joined(separator:"&").utf8)
        let json = try await Network.json(req)
        guard let access = json["access_token"] as? String, let refresh = json["refresh_token"] as? String ?? previous?.refresh else { throw RadioError("Spotify returned incomplete sign-in credentials.") }
        return Credentials(access:access, refresh:refresh, expires:Date().addingTimeInterval(json["expires_in"] as? Double ?? 3600),
                           client:client,scope:json["scope"] as? String ?? previous?.scope)
    }
    private func token(force: Bool = false) async throws -> String {
        guard let value = credentials else { throw RadioError("Connect Spotify in Settings.") }
        if !force && value.expires.timeIntervalSinceNow > 80 { return value.access }
        if let refreshTask { return try await refreshTask.value.access }
        let attempt = generation
        let task = Task { try await Self.exchange(client:value.client, fields:["grant_type":"refresh_token","refresh_token":value.refresh], previous:value) }
        refreshTask = task
        defer { if attempt == generation { refreshTask = nil } }
        let updated = try await task.value
        guard attempt == generation else { throw CancellationError() }
        try install(updated)
        return updated.access
    }
    private func call(_ path: String, query: [String:String] = [:], method: String = "GET", body: Object? = nil) async throws -> Object {
        var req = URLRequest(url: try Network.url("https://api.spotify.com/v1/" + path, query))
        req.httpMethod = method; req.timeoutInterval = 10
        if let body { req.httpBody = try JSONSerialization.data(withJSONObject: body); req.setValue("application/json", forHTTPHeaderField:"Content-Type") }
        req.setValue("Bearer " + (try await token()), forHTTPHeaderField:"Authorization")
        do { return try await Network.json(req) }
        catch let error as ServiceError where error.status == 401 {
            req.setValue("Bearer " + (try await token(force:true)), forHTTPHeaderField:"Authorization")
            return try await Network.json(req)
        }
    }
    func devices() async throws -> [Device] {
        let result = try await call("me/player/devices")
        return (result["devices"] as? [Object] ?? []).compactMap(Device.init)
    }
    func player() async throws -> Player {
        let json = try await call("me/player")
        let song = (json["item"] as? Object).flatMap(Song.init(spotify:))
        return Player(device:(json["device"] as? Object).flatMap(Device.init), playing:json["is_playing"] as? Bool ?? false,
                      track:song, remaining:max(0, (song?.seconds ?? 0) - (json["progress_ms"] as? Double ?? 0) / 1000))
    }
    func queue() async throws -> Set<String> {
        let json = try await call("me/player/queue")
        return Set((json["queue"] as? [Object] ?? []).compactMap { $0["id"] as? String })
    }
    func enqueue(_ song: Song, device: String) async throws {
        _ = try await call("me/player/queue",query:["uri":song.uri,"device_id":device],method:"POST")
    }
    func start(device: String, playlist: String?, songs: [Song], resume: Bool) async throws {
        let body: Object?
        if resume { body = nil }
        else if let playlist { body = ["context_uri":"spotify:playlist:" + playlist] }
        else if !songs.isEmpty { body = ["uris":songs.prefix(40).map(\.uri)] }
        else { throw RadioError("Start a song in Spotify, then return to Drive.") }
        do { _ = try await call("me/player/play",query:["device_id":device],method:"PUT",body:body) }
        catch let error as ServiceError where error.status == 404 {
            throw RadioError("Spotify couldn't start on the selected device. Open Spotify on that device, then return here and retry Start drive.")
        }
    }
    func search(_ text: String) async throws -> [Song] {
        let json = try await call("search",query:["q":text,"type":"track","limit":"10"])
        return ((json["tracks"] as? Object)?["items"] as? [Object] ?? []).compactMap(Song.init(spotify:))
    }
    func resolve(title requestedTitle: String, artist: String, catalogID: String? = nil, strict: Bool = false) async throws -> Song? {
        func normal(_ text: String) -> String {
            text.folding(options:[.diacriticInsensitive,.caseInsensitive],locale:Locale(identifier:"en_US_POSIX"))
                .components(separatedBy:CharacterSet.alphanumerics.inverted).joined()
        }
        let title = normal(requestedTitle), performer = normal(artist)
        if let catalogID, catalogID.range(of:"^[A-Za-z0-9]{22}$",options:.regularExpression) != nil {
            do {
                if let s = Song(spotify:try await call("tracks/" + catalogID)),
                   normal(s.title) == title, normal(s.artist) == performer { return s }
            } catch let error as ServiceError where error.status == 404 || error.status == 400 { }
            if strict { return nil }
        }
        let raw = try await search("track:" + requestedTitle + " artist:" + artist)
        let recordings = raw.filter { normal($0.artist) == performer }
        if let original = recordings.first(where:{ normal($0.title) == title }) { return original }
        let variants = recordings.filter { normal($0.title.components(separatedBy:" - ").first ?? $0.title) == title }
        return variants.first(where:{ $0.title.localizedCaseInsensitiveContains("remaster") }) ?? (strict ? nil : variants.first)
    }
    func lists() async throws -> [LibraryList] {
        let me = try await call("me")
        let owner = me["id"] as? String
        var offset = 0, result: [LibraryList] = []
        while true {
            let page = try await call("me/playlists",query:["limit":"50","offset":String(offset)])
            let rows = page["items"] as? [Object] ?? []
            result += rows.compactMap { item in
                guard let id = item["id"] as? String, let name = item["name"] as? String,
                      (item["owner"] as? Object)?["id"] as? String == owner || item["collaborative"] as? Bool == true else { return nil }
                return LibraryList(id:id, name:name)
            }
            offset += rows.count
            if rows.isEmpty || !(page["next"] is String) { return result }
        }
    }
    func topTracks(period: String) async throws -> [Song] {
        let page = try await call("me/top/tracks",query:["time_range":period,"limit":"50"])
        guard let items = page["items"] as? [Object] else { throw RadioError("Spotify couldn’t read the top tracks for this account.") }
        return items.compactMap(Song.init(spotify:))
    }
    func topArtistGenres() async throws -> [String:[String]] {
        let page = try await call("me/top/artists",query:["time_range":"medium_term","limit":"50"])
        var genres = [String:[String]]()
        for item in page["items"] as? [Object] ?? [] {
            guard let id = item["id"] as? String, let hints = item["genres"] as? [String], !hints.isEmpty else { continue }
            genres[id] = Array(hints.prefix(16)).map { $0.lowercased() }
        }
        return genres
    }
    func rotation(_ id: String?, receive: ([Song],Int) -> Void) async throws {
        let path = id.map { "playlists/" + $0 + "/items" } ?? "me/tracks"
        let session = generation, resume = incompleteRotations[path]
        let fresh = resume.map { Date().timeIntervalSince($0.updated) < 1800 } ?? false
        var offset = fresh ? resume!.offset : 0
        var songs = fresh ? resume!.songs : []
        if !songs.isEmpty { receive(songs,offset) }
        do {
            try await LibraryPages.read(from:offset) { position -> (rows:Int,songs:[Song],more:Bool) in
                let page = try await self.call(path,query:["limit":"50","offset":String(position)])
                guard session == generation else { throw CancellationError() }
                try Task.checkCancellation()
                guard let rows = page["items"] as? [Object] else { throw RadioError("Spotify returned an unreadable library page.") }
                let batch = rows.compactMap { row in
                    (row["item"] as? Object ?? row["track"] as? Object).flatMap(Song.init(spotify:))
                }
                return (rows.count,batch,page["next"] is String)
            } receive: { batch,position in
                songs.append(contentsOf:batch); offset=position; receive(batch,position)
            }
            incompleteRotations[path] = nil
        } catch {
            if session == generation && !Task.isCancelled && offset > 0 {
                incompleteRotations[path] = (offset,songs,Date())
            }
            throw error
        }
    }
    func sequenceAlbumTracks(_ id: String) async throws -> [Song] {
        if let cached=sequenceReleases[id] { return cached }
        guard CueTrack.validID(id) else { throw RadioError("Invalid album ID.") }
        let session=generation
        var songs=[Song]()
        try await LibraryPages.read(from:0) { position -> (rows:Int,songs:[Song],more:Bool) in
            let page=try await self.call("albums/"+id+"/tracks",query:["limit":"50","offset":String(position)])
            guard session==generation else { throw CancellationError() }
            guard let items=page["items"] as? [Object] else { throw RadioError("Spotify did not return the track list.") }
            return (items.count,items.compactMap(Song.init(spotify:)),page["next"] is String)
        } receive: { batch,_ in songs.append(contentsOf:batch) }
        sequenceReleases[id]=songs
        return songs
    }
}
