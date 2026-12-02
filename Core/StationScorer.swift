import Foundation
import JavaScriptCore

struct ChatTripRequest: Codable, Identifiable {
    struct Account: Codable, Identifiable {
        let id: String, name: String
        let url: URL?
    }
    let id=UUID()
    let brief: String, prompt: String, accounts: [Account]
    enum CodingKeys:String,CodingKey { case brief,prompt,accounts }
}

struct ChatTripNotes: Decodable {
    struct Fact: Decodable { let artist:String, title:String, reason:String, source:URL }
    struct Work: Decodable { let artist:String, work:String, reason:String, source:URL }
    let name:String, facts:[Fact], sequences:[Work]
}

struct TripMusicResearch {
    let pack: Data?
    let message: String

    static func collect(_ request: () async throws -> Data) async throws -> TripMusicResearch {
        do {
            let data = try await request()
            try Task.checkCancellation()
            let notes = try JSONDecoder().decode(ChatTripNotes.self,from:data)
            return TripMusicResearch(pack:data,message:"ChatGPT contributed music research for this route (\(notes.facts.count) song connections, \(notes.sequences.count) ordered works).")
        } catch {
            try Task.checkCancellation()
            let reason = (error as? PlanError)?.errorDescription ?? "ChatGPT could not supply usable music research for this trip."
            return TripMusicResearch(pack:nil,message:reason+" The iPhone built your full soundtrack with its music catalog.")
        }
    }
}

/// The same generic, offline song scorer runs on the iPhone and in the web studio.
enum StationScorer {
    static func build(settings: Data, engineURL: URL) throws -> DriveProgram {
        try WebDriveSchedule.imported(run("build",settings:settings,engineURL:engineURL))
    }
    static func sequenceAlbums(tracks: Data, engineURL: URL) throws -> [String] {
        try JSONDecoder().decode([String].self,from:run("albums",settings:tracks,engineURL:engineURL))
    }
    static func validateContext(_ pack: Data, engineURL: URL) throws -> Data {
        try run("contextPack",settings:pack,engineURL:engineURL)
    }
    static func chatRequest(_ data:Data,engineURL:URL) throws -> ChatTripRequest {
        try JSONDecoder().decode(ChatTripRequest.self,from:run("chatRequest",settings:data,engineURL:engineURL))
    }
    static func chatReply(_ reply:String,request:ChatTripRequest,engineURL:URL) throws -> Data {
        guard reply.utf8.count <= 2_500_000 else { throw RadioError("Choose a reply under 2.5 MB.") }
        let input=try JSONEncoder().encode(["reply":reply,"brief":request.brief])
        return try run("chatReply",settings:input,engineURL:engineURL)
    }
    private static func run(_ method: String, settings: Data, engineURL: URL) throws -> Data {
        guard let json = String(data:settings,encoding:.utf8), let context = JSContext() else {
            throw RadioError("The station planner could not start.")
        }
        // JavaScriptCore provides ECMAScript, including Intl. URL is a browser API.
        let parseURL: @convention(block) (String,String) -> [String:String]? = { raw, base in
            let baseURL = base.isEmpty ? nil : URL(string:base)
            guard let url = URL(string:raw,relativeTo:baseURL)?.absoluteURL,
                  let c = URLComponents(url:url,resolvingAgainstBaseURL:true), let scheme = c.scheme else { return nil }
            return ["href":url.absoluteString,"protocol":scheme.lowercased()+":","hostname":c.host?.lowercased() ?? "",
                    "username":c.user ?? "","password":c.password ?? "","port":c.port.map(String.init) ?? "",
                    "origin":scheme+"://"+(c.host ?? "")+(c.port.map { ":"+String($0) } ?? ""),
                    "pathname":c.path,"hash":c.fragment.map { "#"+$0 } ?? ""]
        }
        context.setObject(parseURL,forKeyedSubscript:"stationURL" as NSString)
        context.evaluateScript("globalThis.URL=class { constructor(value,base){const parts=stationURL(String(value),base?String(base):'');if(!parts)throw new TypeError('Invalid URL');Object.assign(this,parts)} toString(){return this.href} };")
        context.evaluateScript(try String(contentsOf:engineURL,encoding:.utf8))
        if let issue = context.exception { throw RadioError(issue.toString() ?? "Could not load the station planner.") }
        let output = context.objectForKeyedSubscript("TripStation")?.objectForKeyedSubscript(method)?.call(withArguments:[json])
        if let issue = context.exception { throw RadioError(issue.toString() ?? "Could not score these recordings.") }
        guard let text = output?.toString(), let data = text.data(using:.utf8) else { throw RadioError("The station planner returned no music.") }
        return data
    }
}
