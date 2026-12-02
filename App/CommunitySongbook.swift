import Combine
import Foundation

@MainActor
final class CommunitySongbook: ObservableObject {
    private static let key = "radio.songbook.feed.v1"
    private let session = URLSession(configuration:.ephemeral,delegate:NoRedirect(),delegateQueue:nil)
    @Published private(set) var feed: SongbookFeed?
    @Published var invitation: SongbookFeed?
    @Published private(set) var status = ""
    @Published private(set) var updating = false
    private var generation = UUID()

    init() {
        feed = Vault.data(Self.key).flatMap { try? JSONDecoder().decode(SongbookFeed.self,from:$0) }
    }

    @discardableResult
    func review(_ link: URL) -> Bool {
        guard let candidate = SongbookFeed(link:link) else { return false }
        invitation = candidate
        return true
    }

    private func snapshot(_ id: UUID) throws -> URL {
        let folder = try FileManager.default.url(for:.cachesDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        return folder.appendingPathComponent("songbook-" + id.uuidString + ".json")
    }

    private func saved(_ id: UUID) -> [FullStation.Row] {
        guard let url = try? snapshot(id), let data = try? Data(contentsOf:url),
              let rows = try? JSONSerialization.jsonObject(with:data) as? [FullStation.Row] else { return [] }
        return rows
    }

    func disconnect() {
        generation = UUID()
        if let id = feed?.bookID, let file = try? snapshot(id) { try? FileManager.default.removeItem(at:file) }
        do { try Vault.save(nil,key:Self.key); feed = nil; status = "Songbook disconnected." }
        catch { status = error.localizedDescription }
        updating = false
    }

    func connect(_ candidate: SongbookFeed) async {
        do { _ = try await refresh(candidate,connecting:true) }
        catch is CancellationError {}
        catch { status = "Couldn’t connect this songbook. Check that the link is still active." }
    }

    func planningEntries() async throws -> [FullStation.Row] {
        guard let feed else { return [] }
        do { return try await refresh(feed,connecting:false) }
        catch SongbookFeedError.withdrawn { return [] }
        catch {
            try Task.checkCancellation()
            guard self.feed == feed else { return [] }
            let rows = saved(feed.bookID)
            status = rows.isEmpty ? "Songbook unavailable for this drive." : "Using the last downloaded songbook."
            return rows
        }
    }

    private func refresh(_ candidate: SongbookFeed, connecting: Bool) async throws -> [FullStation.Row] {
        let ticket = UUID()
        generation = ticket; updating = true
        defer { if generation == ticket { updating = false } }
        let rows: [FullStation.Row]
        do {
            rows = try await candidate.entries { request in
                guard self.generation == ticket else { throw CancellationError() }
                let (data,response) = try await self.session.data(for:request)
                guard self.generation == ticket else { throw CancellationError() }
                guard let http = response as? HTTPURLResponse else { throw RadioError("Songbook unavailable.") }
                return (data,http.statusCode)
            }
        } catch SongbookFeedError.withdrawn {
            if generation == ticket, feed == candidate {
                disconnect(); status = "The host has withdrawn this songbook link."
            }
            throw SongbookFeedError.withdrawn
        }
        try Task.checkCancellation()
        guard generation == ticket else { throw CancellationError() }
        if connecting {
            try Vault.save(JSONEncoder().encode(candidate),key:Self.key)
            if let old = feed, old.bookID != candidate.bookID, let file = try? snapshot(old.bookID) {
                try? FileManager.default.removeItem(at:file)
            }
            feed = candidate
        }
        // The feed credential is stored only in Keychain. A complete snapshot replaces the last successful one.
        if let file = try? snapshot(candidate.bookID), let data = try? JSONSerialization.data(withJSONObject:rows) {
            try? data.write(to:file,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
        }
        status = "\(rows.count) approved song suggestion\(rows.count == 1 ? "" : "s")."
        return rows
    }
}
