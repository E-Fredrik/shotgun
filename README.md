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
- **Google Maps in one tap.** Next to Go there is a Google Maps button. It opens the Google Maps app with navigation to the same place. No API key, no Google account setup.
- **Google when Apple does not know the place.** Search Google Maps inside Shotgun, tap a place, and drive there on Shotgun's own map. Google's live traffic is one tap away, and with a free TomTom key the same colours are on Shotgun's map.
- **Made for the car.** Siri's "Drive home with Shotgun", a guide to open it by itself when the car's Bluetooth connects, the parking spot saved when it disconnects, and a speed badge that turns red above your limit.
- **Music from any app.** On the iPhone, play, pause and skip reach whatever is playing: Spotify, Apple Music, YouTube Music, podcasts. Song names and covers come from Apple Music or Spotify. Spotify playlists and shuffle need Premium.
- **Works like the car screen.** Maps, Music and Phone each fill the screen. The last button of the strip shows the dashboard: next turn, player and map together. Swipe there for pages with your apps, and put the ones you use into the sidebar.
- **Handy on the road.** Nearby fuel, parking, food and toilets, the next two turns when they are close together, share your arrival time, find your parked car.
- **Calls and apps.** People you call often and a keypad. iOS does not let apps answer calls, so the Calls page shows the iPhone settings for answering by voice. Plus Google Maps, Waze, WhatsApp, YouTube Music and others when they are installed.
- **Made for a mount.** Landscape or portrait, the screen stays on, light by day and dark by night. The driver's side is right by default, change it in Settings.

## Two versions

| | Web | iPhone app |
| --- | --- | --- |
| Install | Open the link, then Share, Add to Home Screen | Build with Xcode |
| Map | OpenStreetMap | Apple Maps |
| Search | 309,000 places in East Java, OpenStreetMap elsewhere | Apple Maps |
| Live traffic | With a free TomTom key, or one tap to Google Maps | The same. Apple has no live traffic for Indonesia, its travel times use typical traffic for the hour |
| Battery under the clock | No, Safari does not share it | Yes, in landscape |
| Voice while another app is open | No | Yes |

The web version lives in `docs/`. It has no server and no tracking. Places you save, phone numbers and the Spotify login stay in the browser on your phone. The map, search and route services (OpenFreeMap, Photon, OSRM) see the places you look up.

The East Java places come from [Overture Maps](https://overturemaps.org) (CDLA Permissive 2.0 and Apache 2.0). `tools/build_places.py` builds them. Change `BOX` in it to cover another area.

## Install the iPhone app

You need a Mac with Xcode 26 or newer and an iPhone on iOS 26 or newer.

1. Clone the repo and open `Shotgun.xcodeproj`.
2. Create `Local.xcconfig` next to it with one line: `DEVELOPMENT_TEAM = YOURTEAMID`
3. Pick your iPhone and press Run.

With a free Apple account the app stops opening after 7 days. Run it from Xcode again to renew it.

## Live traffic

Tap the traffic button. It opens Google Maps with live traffic where you are, without any setup.

To see jams and closed roads on Shotgun's own map, make a free account at [developer.tomtom.com](https://developer.tomtom.com/user/register) (no credit card), copy the API key and paste it there. The iPhone app then also shows how many minutes the jams ahead cost.

## Connect Spotify

1. Go to <https://developer.spotify.com/dashboard> and create an app. Tick **Web API**.
2. Add the redirect URI. iPhone app: `shotgun-login://callback`. Web version: `https://e-fredrik.github.io/shotgun/`
3. Open Music in Shotgun, paste the Client ID and log in.

Spotify asks you to log in again every 6 months. If Spotify has not been used for a while, iOS puts it to sleep: tap **Open Spotify**, press play once and come back.

The Spotify login is kept in the iPhone's Keychain. It is never in this repo.

## Limits

- Turns inside Shotgun use Apple's map data. Google only allows its own turns inside other apps with a paid-account API key, so those open in the Google Maps app.
- This is not Apple CarPlay and it does not talk to the car. Sound goes through whatever the phone is connected to.
- iOS does not let one app show another app inside it. Opening Google Maps or WhatsApp leaves Shotgun. The voice keeps guiding, and the back link at the top left returns you.
- Set your route before you drive. Road signs win over the app.

## Tests

Web: `cd web-tests && npm install && npx playwright install webkit && npm test`

iPhone app: `e2e/run.sh` builds the app and runs the unit tests and the UI tests on two simulators at once. Maps, search and routes are the real ones. Spotify is played by `e2e/fake_spotify.py`.

Not affiliated with Apple, Google or Spotify. CarPlay is a trademark of Apple Inc.
