# The phone link

YouPipe on a phone (`D:\claude\YouPipe`, its docs/cast.md) can play a video in this app and be its remote. The TV streams the video from YouTube itself, as always. Both TV apps take the same messages: `samsung/app/js/player/link.js` and `android/lib/player/link.dart`. The phone's side is `lib/player/tv_app.dart`.

## Connecting

- **Samsung:** the TV runs a message server on port 8001. The app joins the channel `com.youpipe.tv.link` through `ws://127.0.0.1:8001`, the phone through the TV's address. Messages are `{method: 'ms.channel.emit', params: {event, to: 'broadcast', data}}`. No origin in `config.xml` is needed for it. The phone can open the app through the same server.
  - The phone needs version 1.0.13 or later of the app (it asks the TV for the version before opening it), so the first release with this must be at least that.
- **Android TV:** there's no such server, so the app is one itself, on a free port, with the same path and message format. It announces itself on the Wi-Fi as `_youpipe-tv._tcp` (`PhoneLink.kt`; the `ip` attribute is there because a phone may resolve only an IPv6 address).
  - It listens only while the app is on screen: behind another app it can't show a video. With the app closed the phone casts the normal way, except on a Fire TV:
  - **Fire TV opens the app for the phone** through its DIAL server, which YouTube uses too: `res/xml/whisperplay.xml` and its `<meta-data>` in the manifest name the app `YouPipeTV`, and the launcher activity needs the `DEFAULT` category. The phone POSTs to `<Application-URL>/YouPipeTV` and then waits for the announcement. No video goes along; that's the `play` command. Amazon asks for DIAL names to be registered; this one isn't, and it works, also sideloaded.
  - Google TV has no DIAL server for other apps. Its ways are Cast Connect (a Cast developer registration, and each TV's serial number for an app outside the Play Store) or a listener in the background, which needs "display over other apps" to open the app.
  - The remote's buttons go to Flutter's view as key events, so every screen handles them like the TV's own remote. Not through the activity: that only reaches a view with Android focus, and there's none until the TV's own remote was used. Back pops the route directly, like `_KeyboardBack`.

## Messages

| `cmd` event, `data.cmd` | Other fields | Does |
|---|---|---|
| `hello` | | Asks for a status; every 5 s while connected |
| `play` | `id`, `start` (s), `token`, `title`, `channel` | Opens the player |
| `resume`, `pause`, `stop` | | `stop` leaves the player |
| `seek` | `t` (s) | |
| `volume` | `volume` (0 to 1) | The TV's volume (Samsung: needs the `tv.audio` privilege; Android: the music stream) |
| `key` | `key`: `up`, `down`, `left`, `right`, `ok`, `back` | One press of the remote's button (`App.key`; `PhoneLink.press`) |
| `home` | | Goes to Home |

**`status` event,** every second while a phone was heard in the last 15 s: `{v, token, state, id, title, channel, t, d, volume}`. `state` is `idle`, `loading`, `playing`, `paused`, `ended` or `error`; `token` is the last play command's.

- **At a video's end** the phone picks the next one, so the countdown doesn't show (`Watch.onEnded`; `_WatchScreenState._onEnded`). If the phone isn't heard within 10 s, the TV goes on by itself. A playlist started on the TV keeps its own queue.
- **Security:** anyone on the Wi-Fi can join the channel. So in both apps `Link.parse` only lets the commands above through, with checked values, and a status never holds account data. The remote's buttons can reach everything the TV's own remote can, except typing on Google's sign-in page (on Samsung the app isn't loaded there; on Android it's another activity, so the link is closed). Android's server also refuses requests with an `Origin` header, which every web page sends, and more than 8 connections.
- **Keep both apps the same:** a new command or status field goes in `link.js`, `link.dart` and the phone's `tv_app.dart` together.
- **Tests:** `samsung/test/link.test.mjs` and `android/test/link_test.dart`, with the same cases.
- **Android:** checked on 2026-12-28 with the release build on an Android 13 phone (no TV or emulator was at hand), driven from a PC by the phone app's own session code: found by its announcement, play from a position, pause, resume, seek, volume, the end of a video, Home, picking a video with the remote's buttons, Back, a made-for-kids video, and refusing web pages. 
- **Fire TV:** checked on 2026-12-28 on a Fire TV Stick (AFTKM, Fire OS on Android 11) with the phone app: listed while the app was closed, opened and connected in about 6 s (1 s from the background), play, pause, the remote's Home and OK with the phone following, leaving the app (the phone lets go after about 25 s), and Disconnect. Used a copy with a temporary `applicationId`. **Not yet on a Google TV.**
- **Samsung:** checked on the TV on 2026-12-28 with a phone: every command above, a live stream, and the next video at the end.
