<img src="Shotgun/Assets.xcassets/AppIcon.appiconset/icon.png" width="96" alt="Two car seats seen from behind, the passenger seat lit up">

# Shotgun

Your iPhone as the car screen, for cars without a CarPlay head unit. Mount the phone, open the app, and you get the map with the next turn, your music, your calls and your apps, all with big buttons.

The name is the front passenger seat: the one who handles the map and the music.

**[Open the web version](https://e-fredrik.github.io/shotgun/)** on your phone. Nothing to install.

![A route on the map with the next turn, music on the side](design/screens/driving.png)

| Route | Music |
| --- | --- |
| ![Route preview with Go and Google Maps buttons](design/screens/route.png) | ![Spotify player with playlists](design/screens/music.png) |

## What it does

- **Map and turns.** Search, pick a route, add stops, keep favourites, press Go. The next turn stays on screen on every page. New route when you leave the road. Spoken turns that lower the music for a moment.
- **Google Maps in one tap.** On the iPhone, **Go with Google** starts the trip inside Shotgun on Google's live map. The star menu still opens the Google Maps app with the same place, and so does the web version's Google Maps button. No API key, no Google account setup.
- **Google when Apple does not know the place.** Search Google Maps inside Shotgun, tap a place, and drive there on Shotgun's own map. One tap puts Google's live map with the traffic on your route under Shotgun's own cards. With a free TomTom or HERE key, colours are on Shotgun's map too. With your own Google key, the Google side becomes Google's real navigation.
- **Your whole Spotify.** Playlists, liked songs, albums, artists, the queue and search, without leaving Shotgun. Swipe a song to the right to queue it, tap the heart to like it, also the one playing now. Whoever was logged in before logs in once more.
- **Swipe the player.** To the left is the next song, to the right the previous one.
- **Parking saved by itself.** The iPhone app learns your car's Bluetooth on the first drive and saves the spot when it disconnects, also with another app in front. Shotgun has to be opened once during the drive.
- **The car glides.** Your position comes once a second. In between the car drives on along the road, and the map moves with it.
- **Big turn.** 100 m before a turn its arrow gets large on every page, also over the lyrics. On the iPhone a tap hides it until the next turn.
- **Lyrics.** The speech bubble on the Music page swaps the cover for the words. They follow the song when [LRCLIB](https://lrclib.net/) has times for it, and a tap on a line plays from there. Else the plain words are shown. No key and no login. LRCLIB gets the title, the artist and the length of the song.
- **TripRank.** Every drive gets a score from 0 to 100: hard braking, hard acceleration and driving above your limit lower it. Kilometres times score make points, a new season starts every month. Create a free account with your own username, add friends by their username or a link, and rank by points, distance, trips or score, on the iPhone and on the web. Phone and browser add up. Everything else in Shotgun works without an account. Friends see your username, car and this month's numbers, never your email. They see where you drive only if you switch that on. You can change your username, email and password and delete the account, all in the app. There is no ranking by speed. With warnings for the speed cameras OpenStreetMap knows. Inspired by the app of that name, not affiliated with it.
- **Friends on the map.** Switch it on in TripRank under Friends, and accepted friends see your car on their map: driving now, or parked and since when. It is off until you turn it on, and one tap takes your car off the server. Only the last place is kept, never the way or your speed, and within 300 m of your saved Home no place is sent. Pick a shape and a colour for your car. Take friends along to your destination, and hear when somebody falls behind or stops. Places are up to 20 seconds old. In the browser it works while the page is open, on the iPhone also behind other apps during a trip or while the car's Bluetooth is connected.
- **Trip log.** On the iPhone, every drive with its distance, time and fuel cost in rupiah, with or without a route. Set your car's fuel use and the price per litre in the log. Trips stay on the phone.
- **Dashcam.** On the iPhone, the mounted phone records the road in a loop. Pick the camera: normal, wide angle, zoom (if your iPhone has it) or cabin. Hard braking, a swerve or a knock keeps the minutes around it, and so does the red button on the map. iOS allows the camera only while Shotgun is on the screen. No sound, so music plays on.
- **Hints on the way.** On the iPhone: rain on your route when you get there ([Open-Meteo](https://open-meteo.com/)), a break after 2 hours with the nearest rest areas, reminders to fill up or for a service by the kilometres in the trip log.
- **Usual trips.** On the iPhone, Shotgun learns where you go from here at this time and offers the route. It learns on the phone only.
- **Crash check.** On the iPhone, after a hard knock and a sudden stop it asks whether you need help, with buttons for 112 and your location. It can miss a crash, never calls by itself, and does not replace Apple's Crash Detection.
- **Time to leave.** On the iPhone, turned on in Settings: Shotgun reads the next appointments with an address, shows when to leave with the usual traffic, and iOS warns you 10 minutes before. Open the app once a day so it sees new appointments.
- **Weather.** The dashboard's map shows the weather where you are, now and for the next hour with the chance of rain, from [Open-Meteo](https://open-meteo.com/) without a key.
- **Road news.** Fresh headlines from Suara Surabaya and Antara about jams, crashes and floods near you or on your route push the map aside for 15 seconds and are read aloud while you drive (iPhone app).
- **Made for the car.** Siri's "Drive home with Shotgun", a guide to open it by itself when the car's Bluetooth connects, the parking spot saved when it disconnects, and a speed badge that turns red above your limit.
- **Music from any app.** On the iPhone, play, pause and skip reach whatever is playing: Spotify, Apple Music, YouTube Music, podcasts. Song names and covers come from Apple Music or Spotify. Spotify playlists and shuffle need Premium.
- **Works like the car screen.** Maps, Music and Phone each fill the screen. The last button of the strip shows the dashboard: next turn, player and map together. Swipe there for pages with your apps, and put the ones you use into the sidebar.
- **Handy on the road.** Nearby fuel, parking, food and toilets, the next two turns when they are close together, share your arrival time, find your parked car.
- **Calls and apps.** People you call often and a keypad. iOS does not let apps answer calls, so the Calls page shows the iPhone settings for answering by voice. Plus Google Maps, Waze, WhatsApp, YouTube Music and others when they are installed.
- **Made for a mount.** Landscape or portrait, the screen stays on, light by day and dark by night. Everything moves by a few points every minute and what nobody touches gets darker, so nothing burns in. The driver's side is right by default, change it in Settings.

## Two versions

| | Web | iPhone app |
| --- | --- | --- |
| Install | Open the link, then Share, Add to Home Screen | Build with Xcode |
| Map | OpenStreetMap or Google Maps, one tap apart | Apple Maps or Google Maps, one tap apart |
| Search | 309,000 places in East Java, OpenStreetMap elsewhere | Apple Maps |
| Live traffic | TomTom or HERE with your own key, Google's while you choose a route | Google's live map without a key, Google navigation, TomTom or HERE with your own key. Apple has no live traffic for Indonesia, its travel times use typical traffic for the hour |
| Battery and mobile network under the clock | No, Safari does not share it | Yes, in landscape. The bars show how good the connection is, iOS does not tell apps the signal strength |
| Voice while another app is open | No | Yes |

The web version lives in `docs/`. It has no tracking, and no server except for TripRank friends, which use Google Firebase and only with an account. New passwords are checked against known leaks at [Have I Been Pwned](https://haveibeenpwned.com/Passwords), which only gets the first 5 characters of a fingerprint. Places you save, phone numbers and the Spotify login stay in the browser on your phone. The map, search and route services (OpenFreeMap, Photon, OSRM) see the places you look up.

The East Java places come from [Overture Maps](https://overturemaps.org) (CDLA Permissive 2.0 and Apache 2.0). `tools/build_places.py` builds them. Change `BOX` in it to cover another area.

## Install the iPhone app

You need a Mac with Xcode 26 or newer and an iPhone on iOS 26 or newer.

1. Clone the repo and open `Shotgun.xcodeproj`.
2. Create `Local.xcconfig` next to it with one line: `DEVELOPMENT_TEAM = YOURTEAMID`
3. Pick your iPhone and press Run.

With a free Apple account the app stops opening after 7 days. Run it from Xcode again to renew it.

## Live traffic

The button with the traffic light turns the colours on and off, on the dashboard and in Maps, on both maps. Blue means on.

Web version: tap the traffic button, it opens Google Maps with live traffic where you are. iPhone app: tap the Google icon on the map. Neither needs any setup.

For the smoothest traffic in the iPhone app, use your own Google key (Settings, **Google navigation**). Google wants a payment card on the account and gives 1,000 destinations a month for free. The app stops at 950. Limit the key to the app `com.elifele.shotgun`, and set a daily quota in Google Cloud to be sure.

To see traffic colours on Shotgun's own map, in both versions, paste one of these keys (iPhone app: Settings, **Traffic colours on Apple's map**. Web version: the traffic button, or **Traffic keys** in Settings):

- [TomTom](https://developer.tomtom.com/user/register): no credit card, 200,000 map pieces a month for free. Shotgun loads only what is on the screen, around the car and on the road ahead, and takes the fuller one of TomTom's two maps. Both versions have room for a second key, which takes over when TomTom refuses the first, and show how much of each is used. TomTom may close accounts made only to get more free requests.
- [HERE](https://platform.here.com/sign-up): asks for a credit card. Shotgun stops before the free amount ends, at 4,800 of 5,000 looks (iPhone app) and 28,000 of 30,000 map pictures (web version) a month. The iPhone app colours only roads with live data and shows how many there are around you.

The route itself turns yellow, red or dark red where its road is slow and stays blue where it flows (in the web version only with TomTom). With both keys, HERE is used. The iPhone app also shows how many minutes the jams ahead cost.

**Road cameras** in the apps opens the live cameras of [Dishub Surabaya](https://dishub.surabaya.go.id/sits_cctv) and, in the iPhone app, of the [toll roads](https://bpjt.pu.go.id/cctv/). The iPhone app hides them while the car moves.

## Sharing it

Everybody can use the web version. It starts empty: each person puts in their own keys and their own Spotify Client ID. They stay in that browser, Shotgun has no server for them. **Erase everything on this phone** in Settings removes them.

## Connect Spotify

1. Go to <https://developer.spotify.com/dashboard> and create an app. Tick **Web API**.
2. Add the redirect URI. iPhone app: `shotgun-login://callback`. Web version: `https://e-fredrik.github.io/shotgun/`
3. Open Music in Shotgun, paste the Client ID and log in.

Spotify asks you to log in again every 6 months. If Spotify has not been used for a while, iOS puts it to sleep: tap **Open Spotify**, press play once and come back.

The Spotify login is kept in the iPhone's Keychain. It is never in this repo.

## Limits

- Turns inside Shotgun use Apple's map data. Google's own turns need your own Google key, or open in the Google Maps app.
- This is not Apple CarPlay and it does not talk to the car. Sound goes through whatever the phone is connected to.
- iOS does not let one app show another app inside it. Opening Google Maps or WhatsApp leaves Shotgun. The voice keeps guiding, and the back link at the top left returns you.
- Set your route before you drive. Road signs win over the app.

## Tests

Web: `cd web-tests && npm install && npx playwright install webkit && npm test`

iPhone app: `e2e/run.sh` builds the app and runs the unit tests and the UI tests on two simulators at once. Maps, search and routes are the real ones. Spotify is played by `e2e/fake_spotify.py`.

Not affiliated with Apple, Google or Spotify. CarPlay is a trademark of Apple Inc.
