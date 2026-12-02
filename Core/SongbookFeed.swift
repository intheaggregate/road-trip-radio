import Foundation

enum SongbookFeedError: Error { case withdrawn }

struct SongbookFeed: Codable, Equatable, Identifiable {
    let bookID: UUID
    let key: String
    var id: UUID { bookID }

    init?(link: URL) {
        guard let parts = URLComponents(url:link,resolvingAgainstBaseURL:false),
              parts.scheme?.lowercased() == "roadtripradio", parts.host?.lowercased() == "songbook",
              parts.user == nil, parts.password == nil, parts.port == nil, parts.query == nil,
              let id = UUID(uuidString:String(parts.path.dropFirst())), parts.path.count == 37,
              let key = parts.percentEncodedFragment, key.count == 43,
              key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
        else { return nil }
        bookID = id
        self.key = key
    }

    func request(cursor: String?) throws -> URLRequest {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "road-trip-radio-passengers.statelyrobin5.chatgpt.site"
        parts.path = "/api/crew/songbooks/" + bookID.uuidString.lowercased() + "/feed"
        parts.queryItems = [URLQueryItem(name:"limit",value:"100")]
        if let cursor { parts.queryItems?.append(URLQueryItem(name:"cursor",value:cursor)) }
        guard let url = parts.url else { throw RadioError("The songbook address is invalid.") }
        var req = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:10)
        req.setValue("Bearer " + key,forHTTPHeaderField:"Authorization")
        return req
    }

    func entries(fetch: (URLRequest) async throws -> (Data, Int)) async throws -> [[String:Any]] {
        var rows = [[String:Any]](), cursor: String?, seen = Set<String>()
        repeat {
            try Task.checkCancellation()
            let (data,status) = try await fetch(request(cursor:cursor))
            try Task.checkCancellation()
            if [401,403,404,410].contains(status) { throw SongbookFeedError.withdrawn }
            guard status == 200, data.count <= 1_500_000,
                  let page = try JSONSerialization.jsonObject(with:data) as? [String:Any],
                  let items = page["items"] as? [[String:Any]] else { throw RadioError("Couldn’t read this songbook.") }
            for item in items {
                guard item["status"] as? String == "approved" else { continue }
                guard let id = item["id"] as? String, !id.isEmpty,
                      var entry = item["entry"] as? [String:Any] else { throw RadioError("Invalid songbook entry.") }
                entry["id"] = id
                entry["status"] = "approved"
                rows.append(entry)
            }
            guard page["nextCursor"] is NSNull || page["nextCursor"] is String else { throw RadioError("Invalid songbook page.") }
            cursor = page["nextCursor"] as? String
            if let cursor, (cursor.isEmpty || cursor.count > 512 || !seen.insert(cursor).inserted) { throw RadioError("Invalid songbook page.") }
            guard rows.count <= 20_000, seen.count <= 500 else { throw RadioError("Songbook is too large.") }
        } while cursor != nil
        return rows
    }
}
