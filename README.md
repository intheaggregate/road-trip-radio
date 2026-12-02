# Road Trip Radio

A personal iPhone DJ for Spotify Premium. Connect Spotify, choose **Drive → Plan a drive**, enter a start and destination, and tap **Build and start drive**. The station scores the whole road against your listening history, local music, daylight and weather. For a future trip, choose **Build for later**. Both actions save and select the full soundtrack automatically.

**Map this drive** checks the road against a bundled index of 4,595 places with documented music connections. Where one of your Spotify artists formed or was born, the planner can pick a recording you actually listen to. It matches the performer’s Spotify ID and gives more weight to recordings that recur in your top tracks. It also looks for documented song subjects, settings, and recording sites. Open a chapter’s **Music connection** link to read the evidence. Long drives can have more of these moments. Your pins take priority. The index works on the phone, including when an online music lookup is unavailable.

Between those places, the planner draws the opening, road stretches and arrival from your rotation. It considers estimated local time, pace of the drive, your most-played tracks, any playlist energy labels you assigned, and artist genres when Spotify supplies them. Where style information is sparse it can pace a stretch using the recordings’ actual lengths. The live station also responds to current weather as you drive.

The index combines place names and coordinates adapted from GeoNames cities15000 under CC BY 4.0 with artist and recording statements from Wikidata under CC0. The geographic match and listening-history ranking run on the iPhone. [GeoNames](https://www.geonames.org/) · [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) · [Wikidata data license](https://www.wikidata.org/wiki/Wikidata:Licensing)

## Use a community songbook

In the private web studio, open **Songbook** to invite friends to suggest a recording, where or when it fits, and why. They can open the suggestion link on a phone without signing in. Review the suggestions in the studio. Approved songs become candidates for matching drives.

To use the same collection on iPhone, open the studio’s iPhone songbook link and choose **Use this songbook**. You can also paste the complete link into **Settings → Community songbook → iPhone songbook link** and tap **Review songbook link**. Each new full drive checks for approved entries. The phone matches them to your route and rotation locally. On a weak connection it can use its last complete download. You can disconnect under **Settings → Community songbook**.

## Install on your iPhone from Windows

1. Extract the Windows kit and locate **RoadTripRadio.ipa**. It runs on iPhone with iOS 17 or later. To get a fresh copy from GitHub, open the latest successful **Build iPhone app** run and download **Artifacts → RoadTripRadio-iPhone**. Extract that ZIP once. [Builds](https://github.com/intheaggregate/road-trip-radio/actions/workflows/iphone.yml)
2. Install AltServer on Windows and AltStore Classic on the iPhone. Trust the PC, enable Wi-Fi sync, and enable Developer Mode on the phone when prompted. Sign the installation with your own Apple account. [AltStore’s Windows guide](https://faq.altstore.io/altstore-classic/how-to-install-altstore-windows)
3. Open the IPA from Files with AltStore, or tap **+** in AltStore’s **My Apps**. A free Apple account requires refreshing within seven days through AltServer on your PC. Refresh before a long trip. [AltStore refresh guide](https://faq.altstore.io/altstore-classic/your-altstore)

## Connect Spotify

1. Open Road Trip Radio and tap **Log in with Spotify**. Sign in with the Spotify account you listen on. Once Spotify approves, the app reads your top tracks across the past four weeks, six months, and year, along with your Liked Songs. It keeps your connection in the iPhone Keychain. [Spotify listening periods](https://developer.spotify.com/documentation/web-api/reference/get-users-top-artists-and-tracks)
2. Open Spotify on the iPhone and connect it to the car. Under **Music**, you can refresh your music or add your own playlists. Spotify Premium supports the app’s playback controls. Download your rotation in Spotify before a drive with patchy coverage. [Spotify offline listening](https://support.spotify.com/article/listen-offline/)

### Set up the station’s registration (owner)

Create one Spotify app in the developer dashboard and select **Web API**. Register the iPhone redirect **roadtripradio://spotify-callback** and the web studio’s exact HTTPS callback. Set the public **Client ID** in `Resources/SpotifyApp.json` and publish that file on the service repository's main branch. The normal app build bundles this file. Already-installed builds with an empty registration read the official public copy the next time a listener taps **Log in with Spotify**. The document contains only the public Client ID. The native bundle identifier is **app.roadtripradio.personal**. [Spotify dashboard](https://developer.spotify.com/dashboard) · [Mobile redirects](https://developer.spotify.com/blog/2025-02-12-increasing-the-security-requirements-for-integrating-with-spotify)

During a development preview, add invited listeners under **Users and Access** in the Spotify dashboard. Spotify allows five authenticated accounts on a new development-mode app and requires Premium on its owner's account. Wider sign-in requires extended quota approval from Spotify. [Development and extended quota](https://developer.spotify.com/documentation/web-api/concepts/quota-modes)

## First drive

Tap **Start drive**. If Spotify is already playing on the active phone, the current song finishes. If Spotify lists a single idle phone, confirm its displayed name to start playback there. The app can resume a paused track, start your chosen rotation, or use a built-in song when the rotation is empty. If your iPhone is missing, open Spotify on it and retry **Start drive**. When several idle phones are available, select yours in **Settings → Play on**. If Spotify is playing elsewhere, switch to this iPhone in Spotify or explicitly select and confirm your desired device. [Spotify playback controls](https://developer.spotify.com/documentation/web-api/reference/start-a-users-playback)

Open **Places → Pin a song**, find a landmark or tap the map, and choose a track. **Drive → Plan a drive** accepts two map places from anywhere. **Navigate from my current location** uses a GPS fix for a live destination. Grant location access when starting playback so the DJ can follow the road. Personal pins have priority.

The app requests location updates for the duration of the drive, including while locked. It predicts when you will reach a place, selects filler songs by duration, and adds at most one of its own picks to the Spotify queue. Spotify honors the playback queue, so songs you already queued and last-minute detours can affect the timing. Pausing in Spotify pauses the DJ. **End drive** ends GPS tracking and future selections. Spotify can finish music already queued. MusicBrainz coverage varies by region, and the station falls back to your rotation. [Apple background location](https://developer.apple.com/documentation/corelocation/handling-location-updates-in-the-background) · [Spotify's queue](https://developer.spotify.com/documentation/web-api/reference/add-to-queue)

On stretches with few local music credits, a small set of handpicked songs supplies occasional mellow, cruising, or upbeat discoveries. This lets rain or nightfall change the station even if your Liked Songs have no energy labels.

## Route soundtracks

You can bring an entire mapped drive from the Road Trip Radio web studio to this iPhone. Export the full **drive JSON**, save it to Files, and import it with **Places → Import trip file**. It appears under **Drive → Soundtrack** with its complete tracklist, planned distances, and pins. Start the drive on its mapped road in the planned direction. The phone matches the imported tracklist to Spotify as you travel. A late start joins near your actual position. Scheduled pins get priority near the next song boundary. The station can play its usual rotation off-route and rejoins the schedule when you return. Ending the drive clears its playback progress for the next trip.

Tap **Drive → Plan a drive** to make a new route. Pick a start and destination, optionally add a place to drive through, and describe your taste. Your start can be anywhere. Apple Maps supplies the route. Rounded samples along it are sent to Open-Meteo to identify sustained changes in terrain. The planner uses trip length and the route when elevation data is unavailable. Terrain data comes from Copernicus DEM GLO-90 via Open-Meteo. [Open-Meteo elevation data and attribution](https://open-meteo.com/en/docs/elevation-api)

The planner lays out departure, stretches along the road, and arrival. It looks for named crossings in the driving directions and checks their location against the road. You can add a landmark, mark an approach on the map, or fix a specific song to a moment. You can remember a highway opener across drives or a departure song for a particular place. The regional music search can also suggest nearby recording sites and artist connections with a source you can read. Fixed songs remain on your phone. The optional **Generate** action sends chapter labels, music preferences and notes, eligible reference candidates, and previous suggestions you've asked it to avoid to your connected ChatGPT plan. This is a one-time request and works independently of the live-picks setting.

Review the picks before saving. Give one stretch a different direction, such as “less cymbal wash, more bass and space,” and ask for replacements. Other chapters keep their picks. You can replace a stretch in a saved soundtrack from its preview. The app remembers your general taste brief and recordings you explicitly choose to avoid on future trips. You can check catalog matches with Spotify before departure. The app also matches suggestions to Spotify before queueing.

Choose a soundtrack in **Drive → Soundtrack**, or tap its preview and **Use this soundtrack**. You can preview the songs before connecting Spotify. **Everyday station** returns to the usual rotation. To add a soundtrack from Files, use **Places → Import trip file**. A soundtrack included in a personal kit also appears in Drive on first launch.

The phone can distinguish departing a city, arriving from outside it, entering a highway, and approaching a landmark from a specific direction. It measures time spent driving along a road for long-stretch cues. Starting the DJ while already on the highway skips the opening ritual. Start it before pulling away to include departure songs. The DJ lines each cue up with a natural track boundary. A bridge or skyline cue estimates where you will be when the current song ends. Visibility and Spotify’s existing queue can shift that moment.

## Full-drive and group stations

**Build and start drive** and **Build for later** score the complete MapKit route. The phone finds regional artists and songs tied to particular places, and chooses road music from your Spotify rotation. For a saved movement or song in a documented sequence, it can look up the other tracks from that release and play the work in order when it fits. Forecast samples use Open-Meteo. The group studio in Drive lets passengers vote or contribute. Import a group drive from Files to play its exact schedule on the phone.

Town locations use [GeoNames](https://www.geonames.org/) under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Regional boundaries use public-domain [Natural Earth](https://www.naturalearthdata.com/) maps. Region, artist and song relationships include public-domain [Wikidata](https://www.wikidata.org/wiki/Wikidata:Licensing) statements and source-attributed music facts in the bundled catalog.

To use sourced song or suite research from the web studio, open **Places → Import trip file** and pick the song context JSON from Files. The next full drive uses its song settings, regional connections, moods and ordered works. Swipe a research pack in Places to remove it.

## Use your own AI chat

For automatic route research, go to **Settings → Continue with ChatGPT** and approve plan usage. When you build a drive, the iPhone asks your eligible ChatGPT plan to search the web for music connected to public towns, regions and road conditions. It accepts entries whose links appear in the search sources or citations and scores them alongside your Spotify rotation on the phone. Tap **Music connection** in the tracklist to read a source. Spotify history, coordinates and street addresses stay out of the ChatGPT request. **Research each new full drive** controls this preference. If your model cannot search, ChatGPT declines a request or the connection drops, the phone finishes with its own catalog and reports the fallback. [OpenAI’s local app guide](https://developers.openai.com/siwc/token-sharing-open-source)

For optional manual research in another chat, open **Drive → Plan a drive → More planning options → Research with my AI chat** after choosing both places. Choose ChatGPT, Claude, Gemini, Microsoft Copilot, Perplexity, or another chat. Review the request, copy it, and use your existing account to ask for songs connected to the places and road conditions.

Copy the reply back to **My AI chat**, review the songs and their sources, and tap **Use these music notes**. Build the full drive to use them. You can return through **Places → Resume my AI chat research** if you leave the app. Saved notes also work on later routes through the same places.

For automatic planning and optional live picks with Poe, go to **Settings → Automatic song suggestions → AI account → Poe**. Enter a key from your Poe account and the model you want. **Connect Poe** checks your balance and saves the key in the iPhone Keychain. Generate a soundtrack or turn on **Use Poe points during drives** to use your own point balance. Poe requires an eligible plan or add-on points for paid models. [Poe keys](https://poe.com/api/keys) · [Poe account usage](https://creator.poe.com/docs/external-applications/external-application-guide)

## Optional live picks with ChatGPT

In **Settings**, select **Continue with ChatGPT**, approve plan usage, and enable live picks for drives. The iPhone contacts OpenAI directly over Wi-Fi or cellular using your eligible ChatGPT plan. Your PC can be off. The phone sends the approximate town, weather, energy and, where enabled, the regional musical style. Spotify account information and exact GPS coordinates stay on the phone during this request. Spotify receives track searches and playback commands separately. [Sign in with ChatGPT](https://developers.openai.com/siwc/quickstart)

The station can request additional songs at most once every 20 minutes. It matches a suggestion against Spotify by track title and artist before considering it for the queue. Personal pins and timed soundtrack cues take priority. If the connection or your plan allowance runs out, the phone keeps the saved soundtrack available. New Spotify queue commands need internet access. Spotify can play downloaded music during coverage gaps. [Spotify offline listening](https://support.spotify.com/article/listen-offline/)

## Optional pre-trip research on Windows

The Windows companion runs the official Codex CLI under your own ChatGPT sign-in. It asks for music connected to named places and checks a supporting passage against each source page. The helper requires Python 3.11+ and the Codex CLI. Check your sign-in with **codex login status**. [Codex non-interactive mode](https://developers.openai.com/codex/noninteractive)

**Prepare a trip before departure.** From the project folder on Windows, run the following command and share the resulting JSON file to your iPhone. Open **Places → Import trip file**. The phone stores the suggestions for use along the route.

The Windows kit includes **Memphis-to-Muscle-Shoals.roadtrip.json** with five sourced picks. Save it in the iPhone Files app and import it to try this feature before preparing your own route.

~~~powershell
python Companion/research.py pack --place "Winslow, Arizona" --place "Flagstaff, Arizona" --output route.roadtrip.json
~~~

**Start pre-trip research from your phone.** You can optionally pair the companion at home. Start it on your Windows PC and copy the temporary pairing code. In a second terminal, share its loopback address privately with your iPhone. One option is Tailscale Serve, with both devices signed into the same personal tailnet. [Tailscale Serve](https://tailscale.com/docs/features/tailscale-serve)

~~~powershell
python Companion/research.py serve
~~~

~~~powershell
tailscale serve --bg 8743
~~~

Enter the private HTTPS origin and pairing code in Settings, then open **Places → Research a drive on my PC**. When research finishes, the phone stores the suggestions and you can turn off your PC.

## Build and verify

Open **RoadTripRadio.xcodeproj** in Xcode on a Mac, or run the included GitHub Actions workflow on a standard public macOS runner. The workflow tests the scheduling engine and companion, builds and verifies an unsigned arm64 IPA, launches the app on an iPhone simulator, and captures its Drive screen. [GitHub Actions billing](https://docs.github.com/en/billing/concepts/product-billing/github-actions)

~~~sh
swift test
python3 -m unittest discover -s Companion -p 'test_*.py' -v
bash scripts/package-ios.sh "$TMPDIR/road-trip-radio"
~~~

For the physical road test, start with a short Spotify queue and a pin near the route. Lock the iPhone while a track is playing. Listen for the pinned song at the next natural transition. Repeat with a detour, a pause in Spotify, and a gap in cell service. After reconnection, the DJ reconciles its pending selection and uses your latest position.

## Credits and privacy

Apple Maps supplies route previews. Open-Meteo supplies the current weather, and MusicBrainz supplies independent artist origins and recording credits. The starter landmarks link to their sources in **Places**. The app stores preferences, personal pins, and imported research on the phone. Routes and the drive queue are held in memory. Route requests use Apple services, weather requests use rounded coordinates, and regional music lookups use approximate areas. Spotify receives the normal authorized library and playback requests. **Disconnect Spotify** clears the local account connection and its pins and playlist choices. [Open-Meteo](https://open-meteo.com/) · [Weather data license](https://creativecommons.org/licenses/by/4.0/) · [MusicBrainz](https://musicbrainz.org/)

DM Serif Text is distributed with its SIL Open Font License. The Spotify mark identifies links to Spotify.
