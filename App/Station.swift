import Combine
import CoreLocation
import CryptoKit
import Foundation
import MapKit
import SwiftUI

struct Rotation: Codable, Identifiable {
    var id: String
    var name: String
    var energy: Energy
}
private struct Preferences: Codable {
    var pins: [Pin] = []
    var rotations: [Rotation] = []
    var likes = true
    var includeTop: Bool?
    var energy = Energy.automatic
    var device = ""
    var stories: [Story] = []
    var selectedProgramName: String?
}
struct AirLog: Identifiable {
    let id = UUID()
    let pick: Pick
}

struct SavedRitual: Codable, Identifiable {
    var id = UUID()
    let trigger: CueTrigger
    let place: Point?
    let label: String
    let track: CueTrack

    func matches(_ slot: SoundtrackSlot) -> Bool {
        guard slot.trigger == trigger else { return false }
        if trigger == .highwayOpening { return true }
        guard let place, let point = slot.path.first else { return false }
        return place.distance(to:point) <= max(500,slot.radius)
    }
}

@MainActor
final class Station: ObservableObject {
    let spotify = Spotify()
    let gps = TripGPS()
    let cloud = CloudRadio()
    let songbook = CommunitySongbook()
    private let music = MusicMap.shared
    private let prefKey = "radio.preferences.v1"
    @Published private var prefs: Preferences
    @Published private(set) var connected = false
    @Published var busy = false
    @Published var starting = false
    @Published private(set) var driving = false
    @Published var notice = ""
    @Published var status = "Ready for a drive"
    @Published var libraryStatus = ""
    @Published var researchStatus = ""
    @Published var planDetails = ""
    @Published var playerName = ""
    @Published var routeBusy = false
    @Published var route: RoutePlan?
    @Published var current: Song?
    @Published var next: Pick?
    @Published var log: [AirLog] = []
    @Published var devices: [Device] = []
    @Published var lists: [LibraryList] = []
    @Published var place = ""
    @Published var conditions: Conditions?
    @Published var fix: CLLocation?
    @Published var researchBusy = false
    @Published var companion = CompanionConfig()
    private var seed: [Story] = []
    private let bundledProgram: DriveProgram?
    private let programsKey = "radio.drivePrograms.v1"
    @Published private var importedPrograms: [DriveProgram] = []
    @Published private(set) var songContextPacks: [String:Data] = [:]
    @Published private(set) var pendingChat = UserDefaults.standard.data(forKey:"radio.pendingChat.v1")
        .flatMap { try? JSONDecoder().decode(ChatTripRequest.self,from:$0) }
    @Published private(set) var avoidedSuggestions: [CueTrack] =
        UserDefaults.standard.data(forKey:"radio.avoidedSuggestions").flatMap { try? JSONDecoder().decode([CueTrack].self,from:$0) } ?? []
    @Published private(set) var savedRituals: [SavedRitual] =
        UserDefaults.standard.data(forKey:"radio.rituals").flatMap { try? JSONDecoder().decode([SavedRitual].self,from:$0) } ?? []
    private var programDrive = ProgramDrive()
    private var scheduled: ScheduledDrive?
    private var missingScheduled = Set<String>()
    private let webResumeKey = "radio.webSchedule.progress"
    private var localStories: [Story] = []
    @Published private var routeStories: [Story] = []
    @Published private(set) var lookingAlongRoute = false
    private var previewTask: Task<Void,Never>?
    private var resolved: [String:Song] = [:]
    private var lookupAfter: [String:Date] = [:]
    private var favorites: [Favorite] = []
    private var libraryRefreshed: Date?
    private var activeDevice = ""
    private var startTime = Date()
    private var marker = UUID()
    private var routeMarker = UUID()
    private var heldQueueOrigin: String?
    private var mix = Mix(), gate = QueueGate()
    private var tickTask: Task<Void,Never>?, clockTask: Task<Void,Never>?, contextTask: Task<Void,Never>?
    private var discoveryTask: Task<Void,Never>?, lookupTask: Task<Void,Never>?, libraryTask: Task<Void,Never>?
    private var liveTask: Task<Void,Never>?, routeTask: Task<Void,Never>?
    private var lastPoll = Date.distantPast, lastArea = Date.distantPast, lastRoute = Date.distantPast
    private var lastContextPoint: Point?, weatherPoint: Point?, weatherAt = Date.distantPast
    private var catalogAt = Date.distantPast
    private var cloudSet: (scene:CloudDriveScene, songs:[RoadSong], time:Date)?
    private var pcTask: Task<Void,Never>?
    private var town: Town?
    private var blockedUntil = Date.distantPast
    private var pollAfter = Date.distantPast
    private var consecutiveErrors = 0
    private var routeDeviations = 0

    init() {
        let data = UserDefaults.standard.data(forKey:prefKey)
        prefs = data.flatMap { try? JSONDecoder().decode(Preferences.self,from:$0) } ?? Preferences()
        let programData = Bundle.main.url(forResource:"InterstateProgram",withExtension:"json")
            .flatMap { try? Data(contentsOf:$0) }
        bundledProgram = programData.flatMap { try? JSONDecoder().decode(DriveProgram.self,from:$0).validated() }
        let stored = UserDefaults.standard.dictionary(forKey:programsKey) ?? [:]
        importedPrograms = stored.values.compactMap { value in
            guard let data = value as? Data else { return nil }
            return try? JSONDecoder().decode(DriveProgram.self,from:data).validated()
        }
        if let folder = try? Self.scheduleFolder(),
           let files = try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil) {
            for file in files where file.pathExtension == "json" {
                guard let data = try? Data(contentsOf:file),
                      let program = try? JSONDecoder().decode(DriveProgram.self,from:data).validated(),
                      program.webSchedule != nil else { continue }
                importedPrograms.removeAll { $0.name == program.name }
                importedPrograms.append(program)
            }
        }
        if let folder=try? Self.scheduleFolder("Song context"),
           let files=try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil) {
            for file in files where file.pathExtension=="json" {
                if let data=try? Data(contentsOf:file), let header=try? JSONDecoder().decode(ContextHeader.self,from:data) {
                    songContextPacks[header.name]=data
                }
            }
        }
        if let url = Bundle.main.url(forResource:"Landmarks",withExtension:"json"),
           let data = try? Data(contentsOf:url), let pack = try? JSONDecoder().decode(ResearchPack.self,from:data).validated() { seed = pack.stories }
        if let data = Vault.data("companion"), let config = try? JSONDecoder().decode(CompanionConfig.self,from:data) { companion = config }
        connected = spotify.connected
        gps.onFix = { [weak self] location in self?.receive(location) }
        gps.onIssue = { [weak self] message in self?.notice = message }
        cloud.onChange = { [weak self] in
            self?.liveTask?.cancel(); self?.liveTask = nil; self?.cloudSet = nil
        }
        if connected { refreshLibraryIfNeeded() }
    }
    var pins: [Pin] { prefs.pins }
    func planningFavorites() async -> [Favorite] {
        if connected {
            refreshLibraryIfNeeded()
            await libraryTask?.value
        }
        return favorites
    }
    var privateTrackKeys: Set<String> {
        Set(favorites.map { CueTrack(title:$0.song.title,artist:$0.song.artist).key })
    }
    var rotations: [Rotation] { prefs.rotations }
    var energy: Energy { get { prefs.energy } set { prefs.energy = newValue; save() } }
    var likes: Bool { get { prefs.likes } set { prefs.likes = newValue; save(); reloadLibrary() } }
    var includeTop: Bool { get { prefs.includeTop ?? true } set { prefs.includeTop = newValue; save(); reloadLibrary() } }
    var device: String { get { prefs.device } set { prefs.device = newValue; save() } }
    var savedStories: [Story] { prefs.stories }
    var drivePrograms: [DriveProgram] {
        var programs = importedPrograms
        if let bundledProgram, !programs.contains(where:{ $0.name == bundledProgram.name }) { programs.append(bundledProgram) }
        return programs.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    var selectedDriveProgram: DriveProgram? {
        guard let name = prefs.selectedProgramName else { return nil }
        return importedPrograms.first { $0.name == name } ?? (bundledProgram?.name == name ? bundledProgram : nil)
    }
    func selectProgram(_ name: String?) {
        guard !driving, !starting else { return }
        prefs.selectedProgramName = name
        planDetails = ""
        save()
    }
    func avoidSuggestion(_ track: CueTrack) {
        avoidedSuggestions.removeAll { $0.key == track.key }
        avoidedSuggestions = Array((avoidedSuggestions + [track]).suffix(40))
        persistAvoidedSuggestions()
    }
    func allowSuggestion(_ track: CueTrack) {
        avoidedSuggestions.removeAll { $0.key == track.key }
        persistAvoidedSuggestions()
    }
    private func persistAvoidedSuggestions() {
        if let data = try? JSONEncoder().encode(avoidedSuggestions) {
            UserDefaults.standard.set(data,forKey:"radio.avoidedSuggestions")
        }
    }
    func rememberRitual(_ slot: SoundtrackSlot, enabled: Bool) {
        guard [.departure,.arrival,.bookend,.highwayOpening].contains(slot.trigger) else { return }
        savedRituals.removeAll { $0.matches(slot) }
        if enabled, let fixed = slot.lockedTrack {
            savedRituals.append(SavedRitual(trigger:slot.trigger,place:slot.path.first,label:slot.label,track:fixed))
        }
        persistRituals()
    }
    func forgetRitual(_ id: UUID) {
        savedRituals.removeAll { $0.id == id }
        persistRituals()
    }
    private func persistRituals() {
        if let data = try? JSONEncoder().encode(savedRituals) { UserDefaults.standard.set(data,forKey:"radio.rituals") }
    }
    func applyRituals(to slots: [SoundtrackSlot]) -> [SoundtrackSlot] {
        var updated = slots.map { slot -> SoundtrackSlot in
            var next = slot
            if let ritual = savedRituals.first(where:{ $0.matches(slot) }) { next.lockedTrack = ritual.track }
            return next
        }
        for ritual in savedRituals where ritual.trigger == .bookend {
            for endpoint in slots where endpoint.trigger == .departure || endpoint.trigger == .arrival {
                var bookend = SoundtrackSlot(id:"bookend-" + ritual.id.uuidString.lowercased(),label:ritual.label,
                                             trigger:.bookend,path:endpoint.path,radius:endpoint.radius)
                if ritual.matches(bookend) {
                    bookend.lockedTrack = ritual.track; updated.append(bookend); break
                }
            }
        }
        return updated
    }
    func storeProgram(_ candidate: DriveProgram, replacing: Bool = false) throws {
        guard !driving, !starting else { throw RadioError("End this drive before saving a new soundtrack.") }
        let program = try candidate.validated()
        if !replacing, drivePrograms.contains(where:{ $0.name.caseInsensitiveCompare(program.name) == .orderedSame }) {
            throw RadioError("A soundtrack already has this name. Choose another name to keep both.")
        }
        let data = try JSONEncoder().encode(program)
        var stored = UserDefaults.standard.dictionary(forKey:programsKey) ?? [:]
        let folder = try Self.scheduleFolder()
        let key = SHA256.hash(data:Data(program.name.utf8)).map { String(format:"%02x",$0) }.joined()
        let file = folder.appendingPathComponent(key + ".json")
        if program.webSchedule != nil {
            try data.write(to:file,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
            stored.removeValue(forKey:program.name)
        } else {
            if FileManager.default.fileExists(atPath:file.path) { try FileManager.default.removeItem(at:file) }
            stored[program.name] = data
        }
        UserDefaults.standard.set(stored,forKey:programsKey)
        importedPrograms.removeAll { $0.name == program.name }
        importedPrograms.append(program)
        selectProgram(program.name)
        researchStatus = "\(program.name) is ready in Drive."
    }
    private static func scheduleFolder(_ name: String = "Drive schedules") throws -> URL {
        let base = try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        let url = base.appendingPathComponent(name,isDirectory:true)
        try FileManager.default.createDirectory(at:url,withIntermediateDirectories:true)
        return url
    }
    private func restoreSchedule(_ schedule: WebDriveSchedule) -> ScheduledDrive {
        let saved = UserDefaults.standard.dictionary(forKey:webResumeKey)
        let recent = (saved?["date"] as? Date).map { abs($0.timeIntervalSinceNow) < 86400 } ?? false
        let resume = recent && saved?["schedule"] as? String == schedule.id.uuidString
        return ScheduledDrive(schedule,used:resume ? Set(saved?["used"] as? [Int] ?? []) : [])
    }
    private func saveScheduleProgress() {
        guard let scheduled else { return }
        UserDefaults.standard.set(["date":Date(),"schedule":scheduled.schedule.id.uuidString,
                                  "used":Array(scheduled.used)] as [String:Any],forKey:webResumeKey)
    }
    private func record(_ pick: Pick) {
        mix.record(pick)
        if pick.momentID?.hasPrefix("scheduled|") == true {
            scheduled?.record(pick)
            saveScheduleProgress()
        }
    }
    func liveMusicStyle(_ drive: DriveContext) -> String? {
        selectedDriveProgram.flatMap { programDrive.musicStyle(in:$0,context:drive) }
    }
    var point: Point? { fix.map { Point($0.coordinate) } }
    var allStories: [Story] {
        var known = Set<String>()
        return (seed + prefs.stories + routeStories + localStories).filter { known.insert($0.id).inserted }
    }
    var highlights: [(String,String)] {
        guard let route else { return [] }
        let records = pins.map { ($0.place,$0.song.title,$0.point,1500.0) } + allStories.map { ($0.place,$0.title,$0.point,$0.areaRadius ?? 750) }
        return records.compactMap { name,title,point,radius -> (Double,String,String)? in
            let p = route.road.projection(point)
            return p.away <= radius ? (p.along,name,title) : nil
        }.sorted { $0.0 < $1.0 }.prefix(12).map { ($0.1,$0.2) }
    }
    private func save() {
        if let data = try? JSONEncoder().encode(prefs) { UserDefaults.standard.set(data,forKey:prefKey) }
    }
    func add(_ pin: Pin) { prefs.pins.append(pin); save() }
    func removePin(_ id: UUID) { prefs.pins.removeAll { $0.id == id }; save() }
    func removeStory(_ id: String) { prefs.stories.removeAll { $0.id == id }; save() }
    func setRotation(_ list: LibraryList, _ energy: Energy?) {
        prefs.rotations.removeAll { $0.id == list.id }
        if let energy { prefs.rotations.append(Rotation(id:list.id,name:list.name,energy:energy)) }
        save(); reloadLibrary()
    }
    func connect() async {
        guard !busy, !connected else { return }
        busy = true; defer { busy = false }
        do {
            try await spotify.connect()
            connected = true
            reloadLibrary()
            await refreshChoices()
        }
        catch { notice = error.localizedDescription }
    }
    func disconnect() {
        stop(); spotify.disconnect(); connected = false
        clearRoute()
        prefs.pins = []; prefs.rotations = []; prefs.device = ""; prefs.likes = true; prefs.includeTop = true; save()
        libraryRefreshed = nil
        lists = []; devices = []; favorites = []; resolved = [:]; current = nil; next = nil; log = []; libraryStatus = ""
    }
    func refreshChoices() async {
        guard connected else { return }
        let currentSession = marker
        do {
            let items = try await spotify.devices()
            guard currentSession == marker else { return }
            devices = items
        } catch { if currentSession == marker { notice = error.localizedDescription } }
        guard currentSession == marker else { return }
        do {
            let items = try await spotify.lists()
            guard currentSession == marker else { return }
            lists = items
        } catch { if currentSession == marker { notice = error.localizedDescription } }
    }
    private func refreshLibraryIfNeeded() {
        if libraryTask == nil, libraryRefreshed.map({ Date().timeIntervalSince($0) >= 3600 }) ?? true {
            reloadLibrary()
        }
    }
    func reloadLibrary() {
        libraryTask?.cancel()
        let selections = prefs.rotations, useLikes = prefs.likes, useTop = includeTop
        libraryStatus = "Reading your Spotify music…"
        libraryTask = Task {
            guard connected else { return }
            defer { if !Task.isCancelled { libraryTask = nil } }
            var next: [Favorite] = [], problems: [String] = []
            var top = Set<String>()
            var affinity = [String:Double]()
            var rateLimited = false
            if useTop, spotify.canReadTop {
                for (period,weight) in [("short_term",3.0),("medium_term",2.0),("long_term",2.0)] {
                    do {
                        let tracks = try await spotify.topTracks(period:period)
                        for (rank,song) in tracks.enumerated() {
                            affinity[song.id,default:0] += weight / (1 + Double(rank)/20)
                            if top.insert(song.id).inserted { next.append(Favorite(song:song,energy:.automatic,fromTopTracks:true)) }
                        }
                    } catch {
                        problems.append("Top tracks · " + error.localizedDescription)
                        rateLimited = (error as? ServiceError)?.status == 429
                        break
                    }
                    if Task.isCancelled { return }
                }
            } else if useTop {
                problems.append("Your earlier Spotify login covers saved songs. Log out and sign in again to include top tracks.")
            }
            for (id, energy, name) in (useLikes ? [(nil as String?,Energy.automatic,"Liked Songs")] : []) + selections.map({ (Optional($0.id),$0.energy,$0.name) }) {
                if Task.isCancelled { return }
                if rateLimited { break }
                do {
                    try await spotify.rotation(id) { tracks, count in
                        next += tracks.filter { energy != .automatic || !top.contains($0.id) }.map { Favorite(song:$0,energy:energy,fromTopTracks:top.contains($0.id)) }
                        self.libraryStatus = "Reading " + name + " · " + String(count) + " entries"
                    }
                } catch {
                    problems.append(name + " · " + error.localizedDescription)
                    rateLimited = (error as? ServiceError)?.status == 429
                }
            }
            var genres = [String:[String]]()
            if !Task.isCancelled, !rateLimited, useTop, spotify.canReadTop {
                genres = (try? await spotify.topArtistGenres()) ?? [:]
            }
            guard !Task.isCancelled else { return }
            for i in next.indices {
                next[i].affinity = affinity[next[i].song.id] ?? 0
                next[i].artistGenres = next[i].song.spotifyArtistID.flatMap { genres[$0] } ?? []
            }
            favorites = next.shuffled()
            libraryRefreshed = Date()
            let count = Set(next.map { $0.song.id }).count
            let total = count == 0 && problems.isEmpty ? "No recordings found. Choose a playlist in Music or save songs in Spotify." : "\(count) songs in your rotation"
            libraryStatus = ([total] + problems).joined(separator:"\n")
        }
    }
    func setRoute(_ item: MKMapItem) async {
        let nonce = UUID(); routeMarker = nonce
        previewTask?.cancel(); lookingAlongRoute = false
        routeBusy = true
        defer { if routeMarker == nonce { routeBusy = false } }
        do {
            if fix.map({ abs($0.timestamp.timeIntervalSinceNow) > 90 }) ?? true {
                gps.request()
                for _ in 0..<40 {
                    guard routeMarker == nonce else { return }
                    if let fix, abs(fix.timestamp.timeIntervalSinceNow) <= 90 { break }
                    try await Task.sleep(nanoseconds:250_000_000)
                }
            }
            guard let fix, abs(fix.timestamp.timeIntervalSinceNow) <= 90 else { throw RadioError("A current location is needed to preview the route. Check Location access in iPhone Settings.") }
            let result = try await RoutePlan.make(from:fix,to:item)
            guard routeMarker == nonce else { return }
            route = result; lastRoute = Date(); routeDeviations = 0
            if !driving { preview(result,token:nonce) }
        } catch { if routeMarker == nonce { notice = error.localizedDescription } }
    }
    private func preview(_ plan: RoutePlan, token: UUID) {
        routeStories = []; lookingAlongRoute = true
        previewTask = Task {
            defer { if routeMarker == token { lookingAlongRoute = false } }
            let library = await planningFavorites()
            let known = seed + prefs.stories + localStories
            let blocked = Set(avoidedSuggestions.map(\.key) + pins.map { CueTrack(title:$0.song.title,artist:$0.song.artist).key })
            let reserved = pins.compactMap { pin -> Double? in
                let p = plan.road.projection(pin.point)
                return p.away <= 1500 ? p.along : nil
            }
            for online in [false,true] {
                guard routeMarker == token, !Task.isCancelled else { return }
                let found = await RouteMusicResearch.stops(on:plan.road,known:known,favorites:library,
                                                          excluding:blocked,reserved:reserved,online:online)
                guard routeMarker == token, !Task.isCancelled else { return }
                routeStories = found.compactMap(\.reference)
            }
        }
    }
    func clearRoute() {
        routeMarker = UUID(); previewTask?.cancel(); lookingAlongRoute = false; routeStories = []
        routeTask?.cancel(); routeTask = nil; routeBusy = false; route = nil
    }
    @Published var startConfirmation: Device?
    func start(confirmedDevice: String? = nil) async {
        guard !starting, !driving else { return }
        startConfirmation = nil
        guard connected else { notice = "Connect your Spotify account in Settings first."; return }
        let generation = marker
        starting = true; defer { if marker == generation { starting = false } }
        do {
            if gps.manager.authorizationStatus == .notDetermined {
                gps.request()
                while gps.manager.authorizationStatus == .notDetermined {
                    try await Task.sleep(nanoseconds:250_000_000)
                    guard marker == generation else { return }
                }
            }
            guard [.authorizedAlways,.authorizedWhenInUse].contains(gps.manager.authorizationStatus) else {
                throw RadioError("To follow this drive, enable Location While Using in iPhone Settings.")
            }
            let state = try await spotify.player()
            let available = try await spotify.devices()
            guard marker == generation else { return }
            devices = available
            let target = try StartDevice.choose(available:available,selected:prefs.device,current:state.device,
                                                playing:state.playing,confirmed:confirmedDevice)
            let choice: Device
            switch target {
            case .confirm(let device): startConfirmation = device; return
            case .use(let device): choice = device
            }
            scheduled = selectedDriveProgram?.webSchedule.map(restoreSchedule)
            missingScheduled.removeAll()
            if scheduled != nil {
                // Web schedules check the exact recording. Legacy cues may have accepted another version.
                resolved = resolved.filter { !$0.key.hasPrefix("program|") }
                lookupAfter = lookupAfter.filter { !$0.key.hasPrefix("program|") }
            }
            var scheduledOpener: Pick?
            if state.device?.id != choice.id || !state.playing {
                let resume = state.device?.id == choice.id && state.track != nil
                if !resume, let trip = scheduled {
                    gps.start()
                    defer { if !driving { gps.stop() } }
                    for _ in 0..<16 {
                        if let position = fix ?? gps.manager.location, abs(position.timestamp.timeIntervalSinceNow)<60,
                           position.horizontalAccuracy >= 0 && position.horizontalAccuracy < 400 {
                            let startContext = context(position)
                            if let km = trip.position(startContext) {
                                for index in trip.candidates(km:km,speed:startContext.speed,remaining:0).prefix(5) {
                                    let t = trip.schedule.tracks[index]
                                    if let song = try await spotify.resolve(title:t.title,artist:t.artist,catalogID:t.spotifyId,strict:true) {
                                        resolved[t.cue.resolutionKey] = song
                                        scheduledOpener = Pick(song:song,reason:t.reason ?? t.chapter,source:t.sourceURL,momentID:trip.key(index),personal:t.pinned == true)
                                        break
                                    }
                                    missingScheduled.insert(t.cue.resolutionKey)
                                }
                            }
                            break
                        }
                        try await Task.sleep(nanoseconds:400_000_000)
                        guard marker == generation else { return }
                    }
                }
                if !resume && scheduledOpener == nil && favorites.isEmpty && prefs.rotations.isEmpty && (prefs.likes || includeTop) {
                    refreshLibraryIfNeeded()
                    await libraryTask?.value
                    if favorites.isEmpty { throw RadioError(libraryStatus) }
                }
                guard marker == generation else { return }
                var songs = scheduledOpener.map { [$0.song] } ?? favorites.map(\.song)
                if !resume && songs.isEmpty && prefs.rotations.isEmpty {
                    let level = energy == .automatic ? Energy.cruise : energy
                    for seed in RoadSong.selections where seed.energy == level {
                        if let song = try await spotify.resolve(title:seed.title,artist:seed.artist) { songs = [song]; break }
                        guard marker == generation else { return }
                    }
                }
                guard marker == generation else { return }
                try await spotify.start(device:choice.id,playlist:scheduledOpener == nil ? prefs.rotations.first?.id : nil,songs:songs,resume:resume)
            }
            guard marker == generation else { return }
            activeDevice = choice.id; playerName = choice.name; driving = true; starting = false
            startTime = Date(); mix = Mix(); gate = QueueGate(); heldQueueOrigin = nil; current = nil; next = nil; log = []
            programDrive = ProgramDrive()
            if let scheduledOpener { record(scheduledOpener); log = [AirLog(pick:scheduledOpener)] }
            cancelTripResearch()
            status = "Listening on \(choice.name)"; blockedUntil = .distantPast; lastPoll = .distantPast
            pollAfter = .distantPast; consecutiveErrors = 0
            gps.start(); refreshLibraryIfNeeded(); pulse()
            if let fix, abs(fix.timestamp.timeIntervalSinceNow) < 75 { receive(fix) }
            clockTask = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds:8_000_000_000)
                    if Task.isCancelled { return }; pulse()
                }
            }
        } catch { if marker == generation { notice = error.localizedDescription } }
    }
    func stop() {
        startConfirmation = nil
        marker = UUID(); driving = false; starting = false; gps.stop()
        for task in [tickTask,clockTask,contextTask,discoveryTask,lookupTask,libraryTask,liveTask,routeTask] { task?.cancel() }
        tickTask = nil; clockTask = nil; contextTask = nil; discoveryTask = nil; lookupTask = nil
        libraryTask = nil; liveTask = nil; routeTask = nil; cloudSet = nil
        scheduled = nil
        UserDefaults.standard.removeObject(forKey:webResumeKey)
        status = "Drive ended"; next = nil; current = nil; activeDevice = ""; heldQueueOrigin = nil; routeDeviations = 0
    }
    private func receive(_ location: CLLocation) {
        fix = location
        guard driving else { return }
        let p = Point(location.coordinate), token = marker
        if let program = selectedDriveProgram { programDrive.observe(context(location),program:program) }
        let moved = lastContextPoint.map { $0.distance(to:p) > 5500 } ?? true
        if contextTask == nil && (moved || Date().timeIntervalSince(lastArea) > 600) && Date().timeIntervalSince(lastArea) > 35 {
            lastArea = Date(); lastContextPoint = p
            contextTask = Task {
                defer { if marker == token { contextTask = nil } }
                let found = try? await Town.find(location)
                guard marker == token else { return }
                town = found; place = found?.name ?? ""
                if (weatherPoint.map({ $0.distance(to:p) > 15000 }) ?? true) || Date().timeIntervalSince(weatherAt) > 900 {
                    let weather = try? await Conditions.load(p)
                    guard marker == token else { return }
                    if let weather { conditions = weather; weatherPoint = p; weatherAt = Date() }
                }
                discover(p, town:found)
                if let fix { requestLiveIfDue(fix) }
            }
        }
        if let route, Date().timeIntervalSince(lastRoute) > 50, !routeBusy {
            routeDeviations = route.road.projection(p).away > 850 ? routeDeviations + 1 : 0
            if routeDeviations >= 2 {
                routeDeviations = 0; lastRoute = Date()
                routeTask = Task { await setRoute(route.destination) }
            }
        }
        resolveNear(p); pulse()
    }
    private func discover(_ p: Point, town: Town?) {
        guard discoveryTask == nil, Date().timeIntervalSince(catalogAt) > 70 else { return }
        catalogAt = Date(); let token = marker
        discoveryTask = Task {
            defer { if marker == token { discoveryTask = nil } }
            if let result = try? await music.stories(near:p,town:town), marker == token {
                localStories = result; resolveNear(p)
            }
        }
    }
    private func resolveNear(_ p: Point) {
        guard lookupTask == nil, Date() >= blockedUntil else { return }
        let drive = fix.map(context)
        let soundtrack: [CueTrack]
        var scheduleIDs: [String:String] = [:]
        var scheduleKeys = Set<String>()
        if let drive, let trip = scheduled, let km = trip.position(drive) {
            let tracks = trip.candidates(km:km,speed:drive.speed,remaining:65,lookAhead:true).map { trip.schedule.tracks[$0] }
            soundtrack = tracks.filter { !missingScheduled.contains($0.cue.resolutionKey) }.map(\.cue)
            for track in tracks { scheduleKeys.insert(track.cue.resolutionKey) }
        } else if let drive, let program = selectedDriveProgram { soundtrack = programDrive.preload(in:program,context:drive) }
        else { soundtrack = [] }
        let pending = soundtrack.filter { resolved[$0.resolutionKey] == nil && (lookupAfter[$0.resolutionKey] ?? .distantPast) <= Date() }
        let nearby = allStories.filter { $0.point.distance(to:p) < 30000 && resolved[$0.id] == nil && (lookupAfter[$0.id] ?? .distantPast) <= Date() }
            .sorted { $0.point.distance(to:p) < $1.point.distance(to:p) }
        for track in pending where track.spotifyTrackID != nil { scheduleIDs[track.resolutionKey] = track.spotifyTrackID }
        for story in nearby where story.spotifyTrackID != nil { scheduleIDs[story.id] = story.spotifyTrackID }
        let target = drive?.energy ?? .cruise
        let choices = (drive.map(cloudMusic) ?? []) + RoadSong.selections
        var knownMusic = Set<String>()
        let music = choices.filter { $0.energy == target && knownMusic.insert($0.key).inserted && resolved[$0.key] == nil && (lookupAfter[$0.key] ?? .distantPast) <= Date() }
        let lookups = pending.map { (key:$0.resolutionKey,title:$0.title,artist:$0.artist) } +
            nearby.map { (key:$0.id,title:$0.title,artist:$0.artist) } +
            music.map { (key:$0.key,title:$0.title,artist:$0.artist) }
        guard !lookups.isEmpty else { return }
        let token = marker
        lookupTask = Task {
            defer { if marker == token { lookupTask = nil } }
            for entry in lookups.prefix(4) {
                guard !Task.isCancelled, marker == token else { return }
                lookupAfter[entry.key] = Date().addingTimeInterval(300)
                do {
                    let song = try await spotify.resolve(title:entry.title,artist:entry.artist,catalogID:scheduleIDs[entry.key],
                                                         strict:scheduleKeys.contains(entry.key) || scheduleIDs[entry.key] != nil)
                    guard marker == token else { return }
                    if let song { resolved[entry.key] = song }
                    else if scheduleKeys.contains(entry.key) { missingScheduled.insert(entry.key) }
                } catch let e as ServiceError where e.status == 429 {
                    guard marker == token else { return }
                    blockedUntil = Date().addingTimeInterval(e.wait); lookupAfter[entry.key] = blockedUntil; return
                } catch {
                    if marker == token { lookupAfter[entry.key] = Date().addingTimeInterval(15) }
                    return
                }
            }
        }
    }
    private func context(_ location: CLLocation) -> DriveContext {
        let localHour = Calendar.current.component(.hour,from:Date())
        let currentPoint = Point(location.coordinate)
        let nearbyWeather = weatherPoint.map { currentPoint.distance(to:$0) < 50000 } ?? false
        let weather = nearbyWeather && Date().timeIntervalSince(weatherAt) < 3600 ? conditions : nil
        return DriveContext(point:currentPoint, speed:max(0,location.speed), heading:location.course >= 0 ? location.course:nil,
                            road:scheduled?.road ?? route?.road, elapsed:Date().timeIntervalSince(startTime), requested:energy,
                            wet:weather?.wet ?? false,daylight:weather?.day ?? (7..<19).contains(localHour))
    }
    func pulse() {
        guard driving else { return }
        if let fix, abs(fix.timestamp.timeIntervalSinceNow) < 75 {
            requestLiveIfDue(fix)
            resolveNear(Point(fix.coordinate))
        }
        guard tickTask == nil, Date() >= max(blockedUntil,pollAfter), Date().timeIntervalSince(lastPoll) >= 7 else { return }
        let token = marker; lastPoll = Date()
        tickTask = Task {
            defer { if marker == token { tickTask = nil } }
            do { try await tick(token); if marker == token { consecutiveErrors = 0 } }
            catch {
                guard marker == token else { return }
                if let e = error as? ServiceError, e.status == 429 { blockedUntil = Date().addingTimeInterval(e.wait) }
                consecutiveErrors = min(4,consecutiveErrors + 1)
                pollAfter = Date().addingTimeInterval(5 * pow(2,Double(consecutiveErrors)))
                status = "Waiting for Spotify · " + error.localizedDescription
            }
        }
    }
    private func tick(_ token: UUID) async throws {
        let state = try await spotify.player()
        guard marker == token else { return }
        let delay = state.playing ? min(40,max(7,state.remaining - 55)) : 20
        pollAfter = Date().addingTimeInterval(delay)
        guard state.device?.id == activeDevice else { status = "Waiting for \(playerName)"; return }
        current = state.track
        guard state.playing else { status = "Paused in Spotify"; return }
        guard let song = state.track else { status = "Waiting for a music track"; return }
        let queue: Set<String>?
        if gate.pending != nil && gate.pending?.song.id != song.id && heldQueueOrigin != song.id { queue = try await spotify.queue() } else { queue = nil }
        guard marker == token else { return }
        if let pending = gate.pending, queue?.contains(pending.song.id) == true { heldQueueOrigin = song.id }
        gate.observe(current:song.id,queue:queue,now:Date()); next = gate.pending
        status = "Listening on \(playerName)"
        guard gate.ready(current:song.id,remaining:state.remaining),
              let fix, abs(fix.timestamp.timeIntervalSinceNow) < 75 else { return }
        let drive = context(fix)
        let cues = selectedDriveProgram.map {
            programDrive.moments(in:$0,context:drive,resolved:resolved,remaining:state.remaining)
        } ?? []
        mix.heardProgramCues(current:song.id,remaining:state.remaining,moments:cues)
        let personal = pins.map { Moment(id:$0.id.uuidString,point:$0.point,song:$0.song,reason:$0.note.isEmpty ? "Your pin at \($0.place)." : $0.note,source:nil,personal:true) }
        let nearby = allStories.compactMap { story -> Moment? in
            guard let song = resolved[story.id] else { return nil }
            return Moment(id:story.id,point:story.point,song:song,reason:story.reason,source:URL(string:story.source),personal:false,areaRadius:story.areaRadius)
        }
        let cloudSongs = cloudMusic(drive)
        let roadSongs = (cloudSongs + RoadSong.selections).compactMap { selection in
            resolved[selection.key].map { Favorite(song:$0,energy:selection.energy) }
        }
        let regular = mix.choose(context:drive,current:song.id,remaining:state.remaining,moments:personal+cues+nearby,
                                 favorites:favorites,roadSongs:roadSongs)
        var planned: Pick?
        if regular?.personal != true, let km = scheduled?.position(drive) {
            let countBefore = scheduled?.used.count
            planned = scheduled?.next(km:km,speed:drive.speed,remaining:state.remaining,current:song,resolved:resolved,missing:missingScheduled)
            if scheduled?.used.count != countBefore { saveScheduleProgress() }
            if planned == nil, state.remaining > 15, lookupTask != nil,
               let trip = scheduled,
               trip.candidates(km:km,speed:drive.speed,remaining:state.remaining).contains(where:{
                   let key = trip.schedule.tracks[$0].cue.resolutionKey
                   return resolved[key] == nil && !missingScheduled.contains(key)
               }) {
                status = "Matching the next scheduled recording"; pollAfter = Date().addingTimeInterval(7); return
            }
        }
        guard var pick = planned ?? regular else { return }
        if !pick.personal, state.remaining > 18, lookupTask != nil, let program = selectedDriveProgram,
           programDrive.waitingForCue(in:program,context:drive,resolved:resolved,remaining:state.remaining,chosenID:pick.momentID) {
            pollAfter = Date().addingTimeInterval(7)
            return
        }
        if pick.momentID == "energy|" + pick.song.id, cloudSongs.contains(where:{ resolved[$0.key]?.id == pick.song.id }) {
            pick.reason += " Suggested by "+cloud.provider.rawValue+" for this stretch."
        }
        gate.reserve(pick,from:song.id,now:Date()); heldQueueOrigin = song.id
        do { try await spotify.enqueue(pick.song,device:activeDevice) }
        catch {
            guard marker == token else { return }
            if let service = error as? ServiceError, (400..<500).contains(service.status) { gate.rejected() }
            else { record(pick) } // A dropped reply may follow an accepted queue write.
            throw error
        }
        guard marker == token else { return }
        record(pick); next = pick; log.insert(AirLog(pick:pick),at:0)
        if log.count > 60 { log.removeLast() }
    }
    func pair(_ config: CompanionConfig) async {
        guard !driving, !starting else { return }
        do {
            try await ResearchDesk.check(config)
            try Vault.save(JSONEncoder().encode(config),key:"companion")
            companion = config; researchStatus = "PC connected"
        } catch { notice = error.localizedDescription }
    }
    func unpair() {
        cancelTripResearch(); companion = CompanionConfig(); try? Vault.save(nil,key:"companion"); researchStatus = ""
    }
    func merge(_ pack: ResearchPack) {
        var known = Set((seed + prefs.stories).map(\.id))
        let additions = pack.stories.filter { known.insert($0.id).inserted }
        prefs.stories.append(contentsOf:additions); save()
        researchStatus = "\(pack.name) · \(additions.count) new sourced picks"
        if driving, let point { resolveNear(point) }
    }
    private struct ContextHeader: Decodable { let name:String }
    func keepChat(_ request:ChatTripRequest?) {
        if let request, let data=try? JSONEncoder().encode(request) { UserDefaults.standard.set(data,forKey:"radio.pendingChat.v1") }
        else { UserDefaults.standard.removeObject(forKey:"radio.pendingChat.v1") }
        pendingChat=request
    }
    func storeSongNotes(_ pack:Data) throws {
        let header=try JSONDecoder().decode(ContextHeader.self,from:pack)
        try pack.write(to:contextFile(header.name),options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
        songContextPacks[header.name]=pack
        researchStatus=header.name+" is ready for your next drive."
    }
    private func contextFile(_ name:String) throws -> URL {
        let hash=SHA256.hash(data:Data(name.utf8)).map{String(format:"%02x",$0)}.joined()
        return try Self.scheduleFolder("Song context").appendingPathComponent(hash+".json")
    }
    func removeContext(_ name:String) {
        do {
            try FileManager.default.removeItem(at:contextFile(name))
            songContextPacks.removeValue(forKey:name)
            researchStatus=""
        } catch { notice=error.localizedDescription }
    }
    func importPack(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource(); defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let limit = 32 * 1024 * 1024
            guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max) <= limit else { throw RadioError("Choose a drive JSON file under 32 MB.") }
            let data = try Data(contentsOf:url,options:.mappedIfSafe)
            guard data.count <= limit else { throw RadioError("Choose a drive JSON file under 32 MB.") }
            struct Header: Decodable { var format: String? }
            let format = try JSONDecoder().decode(Header.self,from:data).format
            if format == "road-trip-radio-drive" {
                try storeProgram(WebDriveSchedule.imported(data),replacing:true)
                return
            }
            if format=="road-trip-radio-song-context" {
                guard let engine=Bundle.main.url(forResource:"StationScore",withExtension:"js") else { throw RadioError("The music catalog is unavailable.") }
                let pack=try StationScorer.validateContext(data,engineURL:engine)
                try storeSongNotes(pack)
                return
            }
            guard data.count <= 160_000 else { throw RadioError("Choose a full drive export or a cue pack under 160 KB.") }
            let contents = try JSONSerialization.jsonObject(with:data) as? [String:Any]
            if contents?["cues"] != nil {
                try storeProgram(JSONDecoder().decode(DriveProgram.self,from:data),replacing:true)
            } else {
                merge(try JSONDecoder().decode(ResearchPack.self,from:data).validated())
            }
        } catch { notice = error.localizedDescription }
    }
    func researchTrip(_ places: [String]) {
        guard !researchBusy, !driving, !starting else { return }
        researchBusy = true; researchStatus = "Researching places on your PC…"
        let config = companion
        pcTask = Task {
            defer { if !Task.isCancelled { researchBusy = false; pcTask = nil } }
            do {
                let pack = try await ResearchDesk.researchTrip(config,places:places,energy:energy)
                if !Task.isCancelled, config == companion { merge(pack) }
            } catch { if !Task.isCancelled { researchStatus = error.localizedDescription } }
        }
    }
    private func cancelTripResearch() {
        if pcTask != nil { pcTask?.cancel(); pcTask = nil; researchBusy = false; researchStatus = "" }
    }
    private func cloudScene(_ drive: DriveContext) -> CloudDriveScene {
        let area = town.flatMap { $0.point.distance(to:drive.point) < 18000 ? $0.label : nil } ?? ""
        let nearby = weatherPoint.map { $0.distance(to:drive.point) < 50000 } ?? false
        let weather = nearby && Date().timeIntervalSince(weatherAt) < 3600 ? conditions?.label : nil
        return CloudDriveScene(town:area,weather:weather ?? "Unknown",energy:drive.energy.rawValue,
                              daylight:drive.daylight,style:liveMusicStyle(drive))
    }
    private func cloudMusic(_ drive: DriveContext) -> [RoadSong] {
        guard let set = cloudSet, cloud.enabled, Date().timeIntervalSince(set.time) < 1800 else { return [] }
        let scene = cloudScene(drive)
        guard scene.energy == set.scene.energy, scene.style == set.scene.style,
              scene.weather == set.scene.weather, scene.daylight == set.scene.daylight else { return [] }
        return set.songs
    }
    private func requestLiveIfDue(_ location: CLLocation) {
        guard driving, cloud.canRequest, liveTask == nil, abs(location.timestamp.timeIntervalSinceNow) < 75 else { return }
        let drive = context(location), token = marker
        let scene = cloudScene(drive)
        if scene.town.isEmpty && Date().timeIntervalSince(startTime) < 15 { return }
        liveTask = Task {
            defer { if marker == token && !Task.isCancelled { liveTask = nil } }
            do {
                let tracks = try await cloud.suggest(scene)
                guard !Task.isCancelled, marker == token, cloud.enabled, let fix,
                      cloudScene(context(fix)) == scene else { return }
                let songs = tracks.map { RoadSong(title:$0.title,artist:$0.artist,energy:drive.energy) }
                cloudSet = (scene,songs,Date())
                resolveNear(Point(fix.coordinate))
            } catch { /* CloudRadio exposes account and usage errors in Settings. */ }
        }
    }
}
