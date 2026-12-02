import Foundation

enum RadioAI: String, Codable, CaseIterable {
    case chatGPT = "ChatGPT"
    case poe = "Poe"
}

struct PoeAccount: Codable, Equatable {
    let key: String
    let model: String

    init(key: String, model: String) throws {
        let key = key.trimmingCharacters(in:.whitespacesAndNewlines)
        let model = model.trimmingCharacters(in:.whitespacesAndNewlines)
        guard (8...512).contains(key.utf8.count), key.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw RadioError("Enter the full key from your Poe account.")
        }
        guard !model.isEmpty, model.utf8.count <= 160, model.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw RadioError("Enter a Poe model name.")
        }
        self.key=key; self.model=model
    }
    func balanceRequest() -> URLRequest {
        var request=URLRequest(url:URL(string:"https://api.poe.com/usage/current_balance")!,timeoutInterval:20)
        request.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")
        return request
    }
    func songRequest(instructions:String,input:String,live:Bool) throws -> URLRequest {
        var request=URLRequest(url:URL(string:"https://api.poe.com/v1/chat/completions")!,timeoutInterval:90)
        request.httpMethod="POST"
        request.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.httpBody=try JSONSerialization.data(withJSONObject:[
            "model":model,"stream":false,"max_tokens":live ? 400 : 4000,
            "messages":[["role":"system","content":instructions],["role":"user","content":input]]
        ])
        return request
    }
    static func text(_ object:[String:Any]) throws -> String {
        guard let choice=(object["choices"] as? [[String:Any]])?.first,choice["finish_reason"] as? String == "stop",
              let message=choice["message"] as? [String:Any],let content=message["content"] as? String else {
            throw RadioError("Poe returned an incomplete song selection. Try a different model.")
        }
        let result=content.trimmingCharacters(in:.whitespacesAndNewlines)
        if result.hasPrefix("```"),result.hasSuffix("```"),let newline=result.firstIndex(of:"\n") {
            let body=result[result.index(after:newline)...].dropLast(3)
            return String(body).trimmingCharacters(in:.whitespacesAndNewlines)
        }
        return result
    }
}

struct CloudDriveScene: Encodable, Equatable {
    let town: String
    let weather: String
    let energy: String
    let daylight: Bool
    let style: String?
}

struct CloudTrack: Decodable, Equatable {
    let title: String
    let artist: String
}

struct PlanError: LocalizedError {
    let code: String
    var httpStatus: Int? = nil
    var requestID: String? = nil
    var field: String? = nil
    var limitReached: Bool {
        ["subscription_sharing_usage_limit_exceeded", "insufficient_quota"].contains(code)
    }
    var needsSignIn: Bool {
        ["invalid_token", "invalid_grant", "unauthorized", "subscription_sharing_invalid_user", "subscription_sharing_consent_required", "insufficient_scope"].contains(code)
    }
    var requiresAttention: Bool {
        limitReached || needsSignIn || ["subscription_sharing_user_not_eligible", "subscription_sharing_unsupported_capability", "subscription_sharing_route_not_supported", "http_403"].contains(code)
    }
    var errorDescription: String? {
        if limitReached { return "ChatGPT paused plan usage. Open Manage usage to review your limit." }
        if needsSignIn { return "Reconnect your ChatGPT account to authorize song suggestions." }
        if code == "subscription_sharing_user_not_eligible" || code == "http_403" { return "Your account or workspace policy does not currently allow these song suggestions." }
        if code == "subscription_sharing_unsupported_capability" || code == "subscription_sharing_route_not_supported" { return "This ChatGPT connection does not support this request. Check the selected model in Settings." }
        return "ChatGPT could not complete the request."
    }
}

/// Both planner drafts and live picks must reach response.completed before decoding.
struct CloudTextStream {
    private var text = ""
    private var bytes = 0
    private var searched = false
    private var citedURLs = Set<String>()
    var searchURLs: Set<String> { searched ? citedURLs : [] }

    private mutating func captureSources(_ item: [String:Any]) {
        if item["type"] as? String == "web_search_call", item["status"] as? String == "completed",
           let action = item["action"] as? [String:Any] {
            searched = true
            let sources = action["sources"] as? [[String:Any]] ?? []
            citedURLs.formUnion(sources.compactMap { $0["url"] as? String })
            if let opened = action["url"] as? String { citedURLs.insert(opened) }
        }
        if item["type"] as? String == "message" {
            for block in item["content"] as? [[String:Any]] ?? [] {
                for note in block["annotations"] as? [[String:Any]] ?? [] where note["type"] as? String == "url_citation" {
                    if let url = note["url"] as? String { citedURLs.insert(url) }
                }
            }
        }
    }
    mutating func receive(_ payload: String) throws -> String? {
        bytes += payload.utf8.count
        guard bytes <= 1_000_000 else { throw RadioError("ChatGPT returned too much data.") }
        if payload == "[DONE]" { throw RadioError("ChatGPT ended the stream before confirming completion.") }
        guard let event = try JSONSerialization.jsonObject(with:Data(payload.utf8)) as? [String:Any],
              let type = event["type"] as? String else { throw RadioError("Unexpected ChatGPT stream event.") }
        let response = event["response"] as? [String:Any]
        switch type {
        case "response.output_item.done":
            if let item = event["item"] as? [String:Any] { captureSources(item) }
        case "response.output_text.delta":
            text += event["delta"] as? String ?? ""
        case "response.completed":
            guard let response, (response["status"] as? String ?? "completed") == "completed" else {
                throw PlanError(code:"incomplete")
            }
            let messages = response["output"] as? [[String:Any]] ?? []
            for item in messages { captureSources(item) }
            let content = messages.filter { $0["type"] as? String == "message" }
                .flatMap { $0["content"] as? [[String:Any]] ?? [] }
            if content.contains(where:{ $0["type"] as? String == "refusal" }) {
                throw RadioError("ChatGPT declined this selection. Try changing the musical brief.")
            }
            let result = content.filter { $0["type"] as? String == "output_text" }.compactMap { $0["text"] as? String }.joined()
            let completed = result.isEmpty ? text : result
            guard !completed.isEmpty else { throw RadioError("ChatGPT returned no text for this request.") }
            return completed
        case "response.failed", "response.incomplete", "error":
            let fault = response?["error"] as? [String:Any] ?? event["error"] as? [String:Any]
            throw PlanError(code:fault?["code"] as? String ?? event["code"] as? String ?? "incomplete")
        default: break
        }
        return nil
    }
}

struct SearchedMusicReply {
    let text: String
    let sources: Set<String>

    private func sourceKey(_ raw: String) -> String? {
        guard var url = URLComponents(string:raw), url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        url.scheme = "https"
        url.host = host.lowercased()
        if url.port == 443 { url.port = nil }
        url.fragment = nil
        if url.path.isEmpty { url.path = "/" }
        if let query = url.queryItems, query.contains(where:{ $0.name.lowercased().hasPrefix("utm_") }) {
            let kept = query.filter { !$0.name.lowercased().hasPrefix("utm_") }
            url.queryItems = kept.isEmpty ? nil : kept
        }
        return url.string
    }
    func keepSearchedEntries(in pack: Data) throws -> Data {
        let allowed = Set(sources.compactMap(sourceKey))
        guard !allowed.isEmpty, var notes = try JSONSerialization.jsonObject(with:pack) as? [String:Any] else {
            throw RadioError("ChatGPT could not provide web sources for this drive.")
        }
        var count = 0
        for key in ["facts","sequences"] {
            let rows = notes[key] as? [[String:Any]] ?? []
            let accepted = rows.filter { row in
                guard let raw = row["source"] as? String, let canonical = sourceKey(raw) else { return false }
                return allowed.contains(canonical)
            }
            notes[key] = accepted
            count += accepted.count
        }
        guard count > 0 else { throw RadioError("None of the suggested music links matched this search.") }
        return try JSONSerialization.data(withJSONObject:notes)
    }
}

extension CloudTrack {
    static func decodeSuggestions(_ raw: String) throws -> [CloudTrack] {
        struct Selection: Decodable { let tracks: [CloudTrack] }
        let response = try JSONDecoder().decode(Selection.self,from:Data(raw.utf8))
        var seen = Set<[String]>()
        let valid = response.tracks.prefix(3).compactMap { track -> CloudTrack? in
            let values = [track.title,track.artist].map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }
            guard values.allSatisfy({ !$0.isEmpty && $0.count <= 140 && $0.rangeOfCharacter(from:.controlCharacters) == nil }),
                  seen.insert(values.map { $0.lowercased() }).inserted else { return nil }
            return CloudTrack(title:values[0],artist:values[1])
        }
        guard !valid.isEmpty else { throw RadioError("The model returned no usable recordings.") }
        return valid
    }
}
