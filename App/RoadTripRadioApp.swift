import SwiftUI
import MapKit
import UniformTypeIdentifiers

@main
struct RoadTripRadioApp: App {
    @StateObject private var station = Station()
    var body: some Scene {
        WindowGroup {
            RadioTabs(book:station.songbook)
                .environmentObject(station)
                .onOpenURL { url in station.songbook.review(url) }
        }
    }
}
private let pine = Color(red:0.10,green:0.32,blue:0.26)
private let darkPine = Color(red:0.065,green:0.21,blue:0.18)
private let paper = Color(red:0.975,green:0.966,blue:0.934)
private let ink = Color(red:0.12,green:0.17,blue:0.16)
private let gold = Color(red:0.98,green:0.78,blue:0.38)
private func editorial(_ size: CGFloat, _ relative: Font.TextStyle = .title) -> Font {
    .custom("DMSerifText-Regular",size:size,relativeTo:relative)
}

struct RadioTabs: View {
    @ObservedObject var book: CommunitySongbook
    @EnvironmentObject var station: Station
    @Environment(\.scenePhase) private var phase
    @State private var tab = 0
    var body: some View {
        TabView(selection:$tab) {
            NavigationStack { DriveScreen(tab:$tab) }.tabItem { Label("Drive",systemImage:"steeringwheel") }.tag(0)
            NavigationStack { PlacesScreen() }.tabItem { Label("Places",systemImage:"mappin.and.ellipse") }.tag(1)
            NavigationStack { RotationScreen() }.tabItem { Label("Music",systemImage:"music.note.list") }.tag(2)
            NavigationStack { SettingsScreen() }.tabItem { Label("Settings",systemImage:"slider.horizontal.3") }.tag(3)
        }
        .tint(pine)
        .sheet(item:$book.invitation) { offer in
            VStack(alignment:.leading,spacing:16) {
                Text("Use this community songbook?").font(editorial(27))
                Text("New drives will check this songbook for approved songs that fit the places and conditions ahead. Your route and listening history stay on your phone during this check.")
                Button("Use this songbook") {
                    book.invitation = nil
                    tab = 3
                    Task { await station.songbook.connect(offer) }
                }.buttonStyle(.borderedProminent)
                Button("Cancel") { book.invitation = nil }
            }.padding(24).presentationDetents([.medium])
        }
        .confirmationDialog("Start Spotify playback?",isPresented:Binding(get:{ station.startConfirmation != nil },set:{ if !$0 { station.startConfirmation = nil } }),titleVisibility:.visible,presenting:station.startConfirmation) { device in
            Button("Start on " + device.name) { Task { await station.start(confirmedDevice:device.id) } }
            Button("Cancel",role:.cancel) {}
        } message: { device in Text("Use " + device.name + " for this drive? Starting here can move Spotify playback to this device.") }
        .onChange(of:phase) { _,new in if new == .active { station.pulse() } }
        .alert("Road Trip Radio",isPresented:Binding(get:{ !station.notice.isEmpty },set:{ if !$0 { station.notice = "" } })) {
            Button("OK") { station.notice = "" }
        } message: { Text(station.notice) }
    }
}

private struct DriveScreen: View {
    @EnvironmentObject var station: Station
    @Binding var tab: Int
    @State private var selectingDestination = false
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:23) {
                Text("Road Trip Radio").font(editorial(44,.largeTitle)).foregroundStyle(ink).accessibilityAddTraits(.isHeader)
                VStack(alignment:.leading,spacing:15) {
                    HStack {
                        Label(station.driving ? station.status : "Your station",systemImage:station.driving ? "waveform" : "dot.radiowaves.left.and.right")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(gold)
                        Spacer()
                        if let conditions = station.conditions { Text(conditions.label).font(.caption).foregroundStyle(.white) }
                    }
                    if station.driving, let song = station.current {
                        SongRow(song:song,onDark:true)
                    } else {
                        Text(station.selectedDriveProgram?.name ?? station.route?.name ?? (station.driving ? "On the air" : "Drive now")).font(editorial(36)).foregroundStyle(.white)
                        if !station.planDetails.isEmpty { Text(station.planDetails).font(.footnote).foregroundStyle(.white) }
                        if !station.place.isEmpty { Label(station.place,systemImage:"location").foregroundStyle(.white.opacity(0.85)) }
                    }
                    if let next = station.next {
                        Divider().overlay(.white.opacity(0.35))
                        Text("Queued on Spotify").font(.caption.weight(.semibold)).foregroundStyle(gold)
                        Text("\(next.song.title) · \(next.song.artist)").bold().foregroundStyle(.white)
                        Text(next.reason).font(.subheadline).foregroundStyle(.white)
                        HStack {
                            Link("Open in Spotify",destination:next.song.link)
                            if let url = next.source { Link("Read source",destination:url) }
                        }.font(.footnote).tint(gold)
                    }
                    Button {
                        if station.driving { station.stop() }
                        else if !station.connected { Task { await station.connect() } }
                        else { Task { await station.start() } }
                    } label: {
                        Label(station.driving ? "End drive" : (station.connected ? (station.starting ? "Starting…" : "Start drive") : (station.busy ? "Connecting…" : "Log in with Spotify")),
                              systemImage:station.driving ? "stop.fill" : "play.fill")
                        .frame(maxWidth:.infinity).padding(.vertical,5)
                    }.buttonStyle(.borderedProminent).tint(gold).foregroundStyle(darkPine).disabled(station.starting || station.busy)
                }.padding(22).background(darkPine,in:RoundedRectangle(cornerRadius:22))
                VStack(alignment:.leading,spacing:10) {
                    HStack { Text("Route").font(editorial(26)); Spacer()
                        if station.route != nil { Button("Clear") { station.clearRoute() }.font(.subheadline) }
                    }
                    NavigationLink {
                        SoundtrackBuilder(cloud:station.cloud)
                    } label: {
                        Label("Plan a drive",systemImage:"map")
                    }.disabled(station.driving || station.starting)
                    if let route = station.route {
                        Map {
                            MapPolyline(route.line).stroke(pine,lineWidth:5)
                            Marker(route.name,coordinate:route.destination.placemark.coordinate)
                            UserAnnotation()
                        }.frame(height:160).clipShape(RoundedRectangle(cornerRadius:12))
                        Text("\(route.name) · \(distance(route.road.length)) · \(duration(route.road.duration))").font(.subheadline)
                        let highlights = station.highlights
                        if station.lookingAlongRoute { HStack { ProgressView(); Text("Finding music along the route…").font(.footnote) } }
                        else if highlights.isEmpty { Text("Local picks will update as you drive. You can also add a song pin for this route.").font(.footnote) }
                        ForEach(highlights.indices,id:\.self) { i in
                            Label("\(highlights[i].0) · \(highlights[i].1)",systemImage:"music.note").font(.subheadline)
                        }
                    }
                    Button {
                        station.gps.request(); selectingDestination = true
                    } label: { Label(station.routeBusy ? "Finding route…" : (station.route == nil ? "Navigate from my current location" : "Change destination"),systemImage:"location") }
                    .disabled(station.routeBusy)
                }
                VStack(alignment:.leading,spacing:8) {
                    Text("Soundtrack").font(editorial(26))
                    Link(destination:URL(string:"https://road-trip-radio-mixtapes.statelyrobin5.chatgpt.site/")!) {
                        Label("Open the trip studio for group listening",systemImage:"person.2")
                    }
                    if !station.drivePrograms.isEmpty {
                        Picker("Route soundtrack",selection:Binding(get:{ station.selectedDriveProgram?.name ?? "" },set:{ station.selectProgram($0.isEmpty ? nil : $0) })) {
                            Text("Everyday station").tag("")
                            ForEach(station.drivePrograms,id:\.name) { program in Text(program.name).tag(program.name) }
                        }
                        .pickerStyle(.menu).labelsHidden().disabled(station.driving || station.starting)
                        if let program = station.selectedDriveProgram ?? station.drivePrograms.first {
                            NavigationLink {
                                DriveProgramPreview(program:program)
                            } label: {
                                Label("Preview " + program.name,systemImage:"music.note.list").font(.subheadline)
                            }
                        }
                    }
                }
                VStack(alignment:.leading) {
                    Text("Energy").font(editorial(26))
                    Picker("Energy",selection:Binding(get:{station.energy},set:{station.energy = $0})) {
                        ForEach(Energy.allCases) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                }
                if !station.log.isEmpty {
                    Text("This drive").font(editorial(26))
                    ForEach(station.log) { item in
                        VStack(alignment:.leading,spacing:5) {
                            SongRow(song:item.pick.song)
                            Text(item.pick.reason).font(.footnote)
                            if let url = item.pick.source { Link("Source",destination:url).font(.footnote) }
                        }
                        Divider()
                    }
                }
            }.padding(20).frame(maxWidth:680,alignment:.leading)
        }.frame(maxWidth:.infinity).background(paper).foregroundStyle(ink)
        .sheet(isPresented:$selectingDestination) { PlaceSearch(title:"Destination",near:station.point) { item in Task { await station.setRoute(item) } } }
    }
    private func distance(_ metres: Double) -> String { Measurement(value:metres,unit:UnitLength.meters).formatted(.measurement(width:.abbreviated,usage:.road)) }
    private func duration(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        return minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(max(1,minutes)) min"
    }
}

private struct DriveProgramPreview: View {
    let program: DriveProgram
    @EnvironmentObject var station: Station
    var body: some View {
        let current = station.drivePrograms.first { $0.name == program.name } ?? program
        List {
            Section {
                if station.selectedDriveProgram?.name == program.name {
                    Label("Selected for this drive",systemImage:"checkmark.circle.fill")
                } else {
                    Button("Use this soundtrack") { station.selectProgram(program.name) }
                        .disabled(station.driving || station.starting)
                }
            } footer: {
                Text("The DJ follows your location and queues each cue at a song break. Personal pins take priority.")
            }
            if let schedule = current.webSchedule {
                Section {
                    Text("\(schedule.tracks.count) songs · \(Int(schedule.distanceKm.rounded())) km · about \(Int(schedule.durationMin.rounded())) minutes")
                    Text("Follow the route in its planned direction. The DJ joins at your position and lines up pins with song endings.")
                        .font(.footnote)
                } header: { Text("Full drive") }
                Section {
                    ForEach(schedule.tracks.indices,id:\.self) { i in
                        let track = schedule.tracks[i]
                        VStack(alignment:.leading,spacing:2) {
                            Text("\(i + 1). \(track.title)").font(.headline)
                            Text(track.artist).font(.subheadline)
                            Text("\(track.chapter) · \(Int(track.atKm.rounded())) km" + (track.pinned == true ? " · Pinned" : ""))
                                .font(.caption).foregroundStyle(.secondary)
                            if track.communityId != nil || track.sourceURL != nil, let reason = track.reason { Text(reason).font(.footnote) }
                            if let source = track.sourceURL {
                                Link(track.communityId != nil ? "Contributor’s source" : "Music connection",destination:source).font(.footnote)
                            }
                        }
                    }
                } header: { Text("Scheduled tracklist") }
            }
            ForEach(current.cues,id:\.id) { cue in
                Section {
                    ForEach(cue.tracks,id:\.key) { track in
                        VStack(alignment:.leading,spacing:2) {
                            Text(track.title).font(.headline)
                            Text(track.artist).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    if (cue.trigger == .region || cue.trigger == .longStretch) && cue.locked != true && !station.driving && !station.starting {
                        NavigationLink("Retune this stretch") { SavedChapterEditor(program:current,cue:cue,cloud:station.cloud) }
                    }
                } header: { Text(cue.label) } footer: {
                    VStack(alignment:.leading) {
                        Text(cue.reason)
                        if let link = cue.source.flatMap(URL.init(string:)) { Link("Music connection",destination:link) }
                    }
                }
            }
        }.navigationTitle(program.name).navigationBarTitleDisplayMode(.inline)
    }
}

struct SongRow: View {
    let song: Song
    var onDark = false
    var body: some View {
        HStack(spacing:12) {
            AsyncImage(url:song.artwork) { image in image.resizable().scaledToFit() } placeholder: {
                Image(systemName:"music.note").foregroundStyle(onDark ? gold : pine)
            }.frame(width:50,height:50)
            VStack(alignment:.leading,spacing:2) {
                Text(song.title).font(.headline).foregroundStyle(onDark ? .white : .primary)
                Text(song.artist).font(.subheadline).foregroundStyle(onDark ? .white.opacity(0.82) : .secondary)
            }
            Spacer(minLength:4)
            Link(destination:song.link) {
                HStack(spacing:3) {
                    if UIImage(named:"SpotifyIcon") != nil { Image("SpotifyIcon").resizable().scaledToFit().frame(width:17,height:17) }
                    Text("Spotify").font(.caption.bold())
                }
            }.foregroundStyle(onDark ? gold : pine).accessibilityLabel("Open \(song.title) in Spotify")
        }.fixedSize(horizontal:false,vertical:true)
    }
}

struct PlaceSearch: View {
    let title: String
    let near: Point?
    let pick: (MKMapItem)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var message = ""
    @State private var found: [MKMapItem] = []
    @State private var searching = false
    private func search() async {
        guard !query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
        searching = true; defer { searching = false }
        do { found = try await findPlaces(query,near:near); message = found.isEmpty ? "No places found." : "" }
        catch { message = error.localizedDescription }
    }
    var body: some View {
        NavigationStack {
            List {
                HStack {
                    TextField("City, address, or landmark",text:$query).submitLabel(.search).onSubmit { Task { await search() } }
                    Button("Search") { Task { await search() } }.disabled(searching || query.isEmpty)
                }
                if searching { ProgressView() }
                if !message.isEmpty { Text(message) }
                ForEach(found.indices,id:\.self) { i in
                    Button {
                        pick(found[i]); dismiss()
                    } label: {
                        VStack(alignment:.leading) { Text(found[i].name ?? "Place"); Text(found[i].placemark.title ?? "").font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }.navigationTitle(title).toolbar { ToolbarItem(placement:.cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

private struct PlacesScreen: View {
    @EnvironmentObject var station: Station
    @State private var addPin = false
    @State private var file = false
    @State private var research = false
    @State private var resumeChat:ChatTripRequest?
    var body: some View {
        List {
            Section("My song pins") {
                Button { station.gps.request(); addPin = true } label:{ Label("Pin a song",systemImage:"mappin.and.ellipse") }
                ForEach(station.pins) { pin in
                    VStack(alignment:.leading,spacing:5) {
                        Text(pin.place).font(.headline); SongRow(song:pin.song)
                        if !pin.note.isEmpty { Text(pin.note).font(.footnote) }
                    }.swipeActions { Button("Delete",role:.destructive) { station.removePin(pin.id) } }
                }
            }
            Section("Trip research") {
                Button { file = true } label:{ Label("Import trip file",systemImage:"square.and.arrow.down") }
                if let request=station.pendingChat {
                    Button("Resume my AI chat research") { resumeChat=request }.disabled(station.driving || station.starting)
                }
                if station.companion.paired {
                    Button { research = true } label:{ Label("Research a drive on my PC",systemImage:"desktopcomputer") }.disabled(station.researchBusy || station.driving || station.starting)
                }
                if !station.researchStatus.isEmpty { Text(station.researchStatus).font(.footnote) }
                ForEach(station.songContextPacks.keys.sorted(),id:\.self) { name in
                    Label(name,systemImage:"music.note.list").swipeActions {
                        Button("Remove",role:.destructive) { station.removeContext(name) }
                    }
                }
                ForEach(station.savedStories) { story in
                    StoryRow(story:story).swipeActions { Button("Remove",role:.destructive) { station.removeStory(story.id) } }
                }
            }
            Section("Roadside recordings") {
                ForEach(station.allStories.filter { !station.savedStories.map(\.id).contains($0.id) },id:\.id) { StoryRow(story:$0) }
            }
        }.navigationTitle("Places")
        .sheet(isPresented:$addPin) { PinEditor() }
        .sheet(isPresented:$research) { ResearchEditor() }
        .sheet(item:$resumeChat) { request in ChatTripEditor(request:request) { resumeChat=nil } }
        .fileImporter(isPresented:$file,allowedContentTypes:[.json]) { result in
            do { station.importPack(try result.get()) } catch { station.notice = error.localizedDescription }
        }
    }
}
private struct StoryRow: View {
    let story: Story
    var body: some View {
        VStack(alignment:.leading,spacing:5) {
            Text(story.place).font(.headline); Text("\(story.title) · \(story.artist)").font(.subheadline)
            Text(story.reason).font(.footnote).foregroundStyle(.secondary)
            if let source = URL(string:story.source) { Link("Read source",destination:source).font(.caption) }
        }.padding(.vertical,3)
    }
}
private struct ResearchEditor: View {
    @EnvironmentObject var station: Station
    @Environment(\.dismiss) private var dismiss
    @State private var names = ""
    var body: some View {
        NavigationStack { Form {
            Section("Cities or landmarks in driving order") { TextField("One place per line",text:$names,axis:.vertical).lineLimit(3...6) }
            Button("Research with my ChatGPT allowance") {
                let places = names.components(separatedBy:.newlines).map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }.filter { !$0.isEmpty }
                guard (1...6).contains(places.count) else { station.notice = "Enter one to six places."; return }
                station.researchTrip(places); dismiss()
            }.disabled(names.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
        }.navigationTitle("Trip research").toolbar { Button("Close") { dismiss() } }
        .onAppear { names = [station.place,station.route?.name ?? ""].filter { !$0.isEmpty }.joined(separator:"\n") } }
    }
}
private struct PinEditor: View {
    @EnvironmentObject var station: Station
    @Environment(\.dismiss) private var dismiss
    @State private var point: Point?
    @State private var place = ""
    @State private var note = ""
    @State private var query = ""
    @State private var message = ""
    @State private var position: MapCameraPosition = .automatic
    @State private var places = false
    @State private var searching = false
    @State private var songs: [Song] = []
    @State private var selected: Song?
    func center(_ p: Point) { position = .region(MKCoordinateRegion(center:p.coordinate,latitudinalMeters:2400,longitudinalMeters:2400)) }
    func search() async {
        guard !query.isEmpty else { return }; searching = true; defer { searching = false }
        do { songs = try await station.spotify.search(query); message = songs.isEmpty ? "No tracks found." : "" }
        catch { message = error.localizedDescription }
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button("Find a place") { places = true }
                    MapReader { proxy in
                        Map(position:$position) { if let point { Marker(place.isEmpty ? "Song pin" : place,coordinate:point.coordinate) } }
                            .frame(height:170).onTapGesture(coordinateSpace:.local) { tap in
                                if let coord = proxy.convert(tap,from:.local) { point = Point(coord) }
                            }
                    }
                    TextField("Name this spot",text:$place)
                } header: { Text("Place") } footer: { Text("Search for a landmark or tap the map to drop your pin.") }
                Section("Song") {
                    HStack {
                        TextField("Title or artist",text:$query).submitLabel(.search).onSubmit { Task { await search() } }
                        Button("Search") { Task { await search() } }.disabled(query.isEmpty || searching)
                    }
                    if searching { ProgressView() }
                    if !message.isEmpty { Text(message).font(.footnote) }
                    ForEach(songs) { song in
                        Button { selected = song } label: {
                            HStack { VStack(alignment:.leading) { Text(song.title); Text(song.artist).font(.caption) }; Spacer(); if song.id == selected?.id { Image(systemName:"checkmark") } }
                        }
                    }
                }
                Section("Personal note") { TextField("Why this song belongs here",text:$note,axis:.vertical) }
            }.navigationTitle("Pin a song").toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) { Button("Save") {
                    if let point, let selected { station.add(Pin(place:place,point:point,song:selected,note:note)); dismiss() }
                }.disabled(point == nil || selected == nil || place.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty) }
            }.onAppear { if point == nil, let p = station.point { center(p) } }
            .sheet(isPresented:$places) { PlaceSearch(title:"Find a place",near:station.point) { item in
                let p = Point(item.placemark.coordinate); point = p; place = item.name ?? ""; center(p)
            } }
        }
    }
}
private struct RotationScreen: View {
    @EnvironmentObject var station: Station
    var body: some View {
        Form {
            Section {
                Toggle("Top tracks",isOn:Binding(get:{station.includeTop},set:{station.includeTop = $0}))
                Toggle("Liked Songs",isOn:Binding(get:{station.likes},set:{station.likes = $0}))
                ForEach(station.lists) { list in
                    Picker(list.name,selection:Binding(get:{station.rotations.first { $0.id == list.id }?.energy.rawValue ?? "Off"},set:{station.setRotation(list,Energy(rawValue:$0))})) {
                        Text("Off").tag("Off")
                        ForEach(Energy.allCases) { Text($0 == .automatic ? "Any energy" : $0.rawValue).tag($0.rawValue) }
                    }
                }
                if station.connected { Button("Refresh my music") { station.reloadLibrary(); Task { await station.refreshChoices() } } }
            } header: { Text("Your Spotify rotation") } footer: { Text("Top tracks include recent favorites and regular listens over the past year. You can also pick playlists for particular moods.") }
            if !station.libraryStatus.isEmpty { Text(station.libraryStatus).font(.footnote) }
        }.navigationTitle("Music")
        .task { if station.connected && station.lists.isEmpty { await station.refreshChoices() } }
    }
}
private struct SongbookSettings: View {
    @ObservedObject var book: CommunitySongbook
    @State private var link = ""
    @State private var linkError = ""
    @FocusState private var enteringLink: Bool
    private func review() {
        enteringLink = false
        guard let url = URL(string:link.trimmingCharacters(in:.whitespacesAndNewlines)), book.review(url) else {
            linkError = "Paste the complete iPhone songbook link from the host, including the part after #."
            return
        }
        link = ""
        linkError = ""
    }
    var body: some View {
        Section("Community songbook") {
            if book.feed != nil {
                Text("Connected")
                Button("Refresh approved songs") { Task { _ = try? await book.planningEntries() } }.disabled(book.updating)
                Button("Disconnect songbook") { book.disconnect() }
            }
            SecureField("iPhone songbook link",text:$link)
                .focused($enteringLink).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.go).onSubmit(review)
            Button("Review songbook link",action:review).disabled(link.isEmpty || book.updating)
            if !linkError.isEmpty { Text(linkError).font(.footnote) }
            if book.updating { ProgressView() }
            if !book.status.isEmpty { Text(book.status).font(.footnote) }
        }
    }
}

private struct SettingsScreen: View {
    @EnvironmentObject var station: Station
    @State private var address = ""
    @State private var key = ""
    @State private var confirming = false
    @State private var checking = false
    var body: some View {
        Form {
            Section("Spotify Premium") {
                if station.connected {
                    Label("Connected",systemImage:"checkmark.circle.fill")
                    Picker("Play on",selection:Binding(get:{station.device},set:{station.device = $0})) {
                        Text("Automatic phone selection").tag("")
                        ForEach(station.devices) { Text($0.name).tag($0.id) }
                    }.disabled(station.driving)
                    Button("Find devices") { Task { await station.refreshChoices() } }
                    Link("Open Spotify",destination:URL(string:"https://open.spotify.com/")!)
                    Button("Disconnect Spotify",role:.destructive) { confirming = true }
                } else {
                    Button(station.busy ? "Connecting…" : "Log in with Spotify") { Task { await station.connect() } }.disabled(station.busy)
                    Text("Use your top tracks and saved music to program your drive.").font(.footnote)
                }
            }
            SongbookSettings(book:station.songbook)
            CloudRadioSettings(cloud:station.cloud)
            Section {
                if station.companion.paired {
                    Label("PC paired",systemImage:"checkmark.circle"); Text(station.companion.address).font(.footnote)
                    Button("Unpair PC") { station.unpair(); key = "" }
                } else {
                    TextField("Private HTTPS address",text:$address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Pairing code",text:$key)
                    Button(checking ? "Checking…" : "Pair Windows PC") {
                        checking = true
                        Task { await station.pair(CompanionConfig(address:address,key:key)); checking = false }
                    }.disabled(checking || address.isEmpty || key.isEmpty || station.driving || station.starting)
                }
            } header: { Text("Optional pre-trip research on Windows") }
              footer: { Text("Prepare a drive with your PC before departure, or import a trip file in Places. Your PC can stay off during drives.") }
            Section("Sources") {
                Link("MusicBrainz",destination:URL(string:"https://musicbrainz.org")!)
                Link("Weather by Open-Meteo · CC BY 4.0",destination:URL(string:"https://open-meteo.com/")!)
                Link("Setup and privacy",destination:URL(string:"https://github.com/intheaggregate/road-trip-radio#readme")!)
            }
        }.navigationTitle("Settings")
        .confirmationDialog("Disconnect and remove this account’s song pins and playlist choices?",isPresented:$confirming,titleVisibility:.visible) {
            Button("Disconnect and clear",role:.destructive) { station.disconnect() }
        }
    }
}
