# CMF Map

The phone half of the **CMF Watch Pro 2**'s map apps, and nothing else: **Maps** (search, places, routes, turn by turn),
**Navigation** (plan a route on the phone or paste a Google Maps link) and **Offline Maps** (save an area to the
watch; it works without the phone). Maps has three layers (the button up left): **Map**, OpenStreetMap's own map
with every shop and stop; **Sat**, the satellite view with roads and place names (Esri World Imagery); and **2D**,
drawn by the watch itself from OpenStreetMap data, with **buildings** when you zoom in close. The pictures come in
coarse first and sharpen; zooming stretches the last one at once while the next is made. One crown turn is one
zoom step.

**Ask AI**: say a question on the watch and read a short answer, made for the small screen (the answer first,
a few sentences, plain text). CMF Map writes your words down, asks Gemini, ChatGPT or Claude with your own API key
(kept in the Keychain; set it on the Ask AI page), with web search for anything current, and can read the answer
aloud on the phone (to AirPods when they're in). A follow-up keeps the conversation; opening the app starts a new one. Hold the mic to talk, let go to ask; ✕ drops it and
starts again.

**Widgets and pages**: Transit and Ask AI can sit on the cards left of the watch face (long press the app in Apps ›
Add widget): Transit shows the best route ("Leave 08:05 · District, from Plaistow") or, following a journey, where you
are and the next stop; Ask AI the last answer. Either can also be the page beside the face (Add page), a swipe away;
there Transit has a ‹ at the top for back.

**Transit** (London), Citymapper's basic flow on the watch: **From** (where you are, or a saved place or station)
and **Where to?** on the same keyboard as Navigation (or
its rotary dial, or voice), or a saved or recent place (Home, Work…); then **Train**, **Bus** or **Any**. From wherever
you are you get the routes with their line badges, "08:05 from Plaistow" or the live "Next 2 · 6 min", and a "leave
in N min" countdown (a buzz when it is time). Tap one for it in full: the walk, the line and its way and platform
("District · Westbound", "Westbound - Platform 2"), the next trains and where they go, every stop, where to get
off. **Start** follows it stop by stop: the stop you
are at large in its line's colour, the one before and after small; a buzz to get on, a stop before getting off and
at it. It works with no signal in a tunnel: the watch has the stops' times (shared out by the distance between them)
and its clock, and the phone's position moves them whenever it is sure (above ground, stations' Wi-Fi); the crown
looks at other stops, and a tap on one says "I'm here". The phone's Transit page does the same. Routes and departures come from TfL's Journey Planner and arrivals
API (no account needed; an optional free app key). Powered by TfL Open Data.

Built for use with the phone in your pocket: set CMF Map's location to **Always**, and when a map app on the watch
talks, CMF Map wakes and keeps running in the background (a low-power location session) until two minutes after
the watch goes quiet.

Needs the patched app-loader firmware (fmc.tools) and Nothing X for pairing. Based on
[CMFX](https://github.com/InukaAsith/cmfx) by InukaAsith (GPL-3.0) and the watch apps of
[InukaAsith/cmf-watch-sdk](https://github.com/InukaAsith/cmf-watch-sdk), itself based on
[fmctools/cmf-watch-sdk](https://github.com/fmctools/cmf-watch-sdk).

## Install

1. **Actions › Build CMF Map**: the newest green run's **CMFMap-iOS** artifact holds `CMFMap.ipa` (unsigned).
2. Sideload it with AltStore (or SideStore / Sideloadly). Developer Mode on; trust your Apple ID in
   Settings › General › VPN & Device Management.
3. Open CMF Map: allow Bluetooth, then location (**Always**). With Nothing X showing the watch connected, press
   **Set up the watch**: the App Loader and the three map apps go on, with the watch on its watch face.
4. On the watch: Apps (the list style menu) › Maps, Navigation or Offline Maps.

## Build

Every push to `main` runs **Build CMF Map** (`.github/workflows/build-ios.yml`):

- **watch**: the map apps and the App Loader from cmf-watch-sdk at the pinned `SDK_REF`, with
  `watch-patches/*.patch` (buildings) applied: no downloaded binaries; the run's summary lists their SHA-256.
- **test**: HubKit and WireKit (the protocols, byte for byte).
- **ios**: `CMFMap.ipa` with those packages inside.

## Licence

GPL-3.0 (see LICENSE). Based on CMFX by InukaAsith. Contains code from FMC Companion (MIT, THIRD_PARTY_FMC_LICENSE)
and TwinDesk (GPL-3.0). Map data © OpenStreetMap contributors, OpenFreeMap. Satellite imagery © Esri, Maxar, Earthstar Geographics (Esri World Imagery).
Transit: Powered by TfL Open Data (contains OS data © Crown copyright and database rights).

## Updating (the short way)

1. **Mac, once:** `echo "alias cmf='bash ~/Downloads/CMFR/tools/cmf.sh'" >> ~/.zshrc && source ~/.zshrc`
2. **iPhone, once:** AltStore › Sources › + › `https://github.com/asmrayat/CMFR/releases/latest/download/source.json`
   (CMF Map then shows under that source; install it from there once so AltStore tracks it).
3. **Each change:** download the patch, type `cmf` in Terminal. About 10 minutes later AltStore shows
   **Update** for CMF Map (pull down in My Apps to check); tap it (the Mac's AltServer on the same Wi-Fi does the
   signing, as for refreshes). Open CMF Map and tap **Update the watch** if it shows.

Each push to main makes a release `build-<n>` with the IPA and the source (the newest 5 are kept); the run's
artifacts are still there too.
