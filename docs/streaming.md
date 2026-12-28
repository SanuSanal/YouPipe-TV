# Streams

## Which InnerTube client (`InnerTube.player`)

VISIONOS is the client NewPipeExtractor uses (constants from its `ClientsConstants`); IOS_PRODUCER is yt-dlp's `ios_producer`:

| Order | Client | Context | Used for |
|---|---|---|---|
| 1 | `VISIONOS` 1.02 (id 101) | `deviceMake: Apple`, `deviceModel: RealityDevice14,1`, `osName: visionOS`, `osVersion: 25.6.0.23O471`, `platform: MOBILE` | DASH (`adaptiveFormats`), live HLS (`hlsManifestUrl`) |
| 2 | `IOS_PRODUCER` 0.147.945 (id 92) | `deviceMake: Apple`, `deviceModel: iPhone16,2`, `osName: iPhone`, `osVersion: 18.3.2.22D82` | DASH (H.264 up to 1080p, AAC) and live HLS when VISIONOS refuses a video |

**Why VISIONOS** (probed 2026-10-28, from Ireland, signed out):
- Its formats carry plain `url`s: no `signatureCipher`, no `n` parameter, no `pot`.
- Range requests anywhere in the file return 206, including with a Tizen browser User-Agent and with no User-Agent. Throughput was 30–140 Mbit/s. A browser can't set the User-Agent, so this matters.
- The `/player` request itself works with a browser User-Agent and without the `X-YouTube-Client-*` headers.

**Why not the others:**

| Client | Result |
|---|---|
| `IOS` | Plain URLs, but on some videos (a made-for-kids one) every range past about 1 MB gets **403**: the PO-token cap |
| `TVHTML5` | "The page needs to be reloaded" |
| `WEB_EMBEDDED_PLAYER` | "This video is unavailable" |
| `ANDROID` | No plain URL; since 2026-12 no muxed stream (itag 18) either |

**Made-for-kids videos:** VISIONOS answers `UNPLAYABLE` "This video is not available". IOS_PRODUCER plays them, without captions or storyboards.

**An old `visitorData` cuts streams off** (2026-12-22, on the Samsung TV): with the one stored on the TV, `/player` answered OK, but for 2 of 3 videos every range from 50% of the file on got **403** (0% and 2% gave 206). With a new `visitor_id` all of them gave 206, twice in a row; the sign-in cookies made no difference. So when Shaka reports a 403, `Watch.recover` gets a new `visitorData`, resolves the video again and goes on from the same place, once per video.

**Why IOS_PRODUCER** (2026-12-22; until then the fallback was ANDROID's muxed 360p, which YouTube stopped sending): on the Samsung TV, 13 of 13 made-for-kids videos gave H.264 up to 1080p and AAC, and every range from 0% to 95% of the files returned 206, so there's no 1 MB cap. Kids' live streams have an HLS URL. `WEB`, `MWEB`, `TVHTML5`, `ANDROID_VR` and the KIDS clients all refused the test video.
- **Android:** NewPipeExtractor v0.27.2 has no such fallback: it refuses these videos altogether (v0.26.5 found no stream). So `IosProducer.insteadOf` runs NewPipe first and then answers with IOS_PRODUCER's streams and basic details, without captions, storyboards or chapters. `IosProducer.kt` and `StreamExtractorChannel.kt` are the phone app's files, minus its casting. Remove it when NewPipe adds the client (its pull requests 1597 and 1600).

## The DASH manifest (`Manifest.build`)

The same shape as YouPipe's manifest builder:
- **Video:** one AdaptationSet of **H.264** Representations, one per height up to 1080p. Where a height comes twice, the higher frame rate wins, then the higher bitrate.
- **Audio:** the best AAC (`audio/mp4`) of the original track. DRC copies (`isDrc`, `xtags` "drc") are dropped.
- **Ranges:** each Representation has its `BaseURL` and `SegmentBase` (`indexRange`, `Initialization` from `initRange`). Shaka then requests bounded ranges, which googlevideo doesn't throttle.
- **Loading:** the manifest goes to Shaka as a `data:application/dash+xml;base64,…` URI.

## Playback engines (`Player`)

| Source | Engine | Why |
|---|---|---|
| VOD with plain DASH formats | **Shaka Player 4.16** (MSE) | ABR, SegmentBase/sidx, seeking |
| Live (`isLive` + `hlsManifestUrl`) | **hls.js 1.7** (full build, MSE) | The video renditions are MPEG-TS, but the audio is an **alternate rendition** (`EXT-X-MEDIA`, itags 233 HE-AAC and 234 AAC-LC), **packed ADTS AAC with an ID3 PRIV timestamp**. Shaka parses both as TS: video buffers, audio never appends, playback never starts. hls.js handles packed audio. Its **light build leaves out alternate audio**, so with it live played without sound (found on the TV, 2026-10-29); the self test now fails a stream without sound (`Player.hasAudio`) |
| Muxed (itag 18, if a response has only that) | `<video src>` | Progressive MP4. Media elements need no CORS |

Only one engine owns the `<video>` at a time: Shaka is attached for a VOD and detached in `Player.stop()`.

**Quality:** Settings' Video quality caps ABR (Shaka `abr.restrictions.maxHeight`, hls.js `autoLevelCapping`); the player's Quality panel fixes a height (`Player.setHeight`) or goes back to Auto.

## Captions, storyboards, chapters (Samsung)

- **Captions:** the VISIONOS response's `captions.playerCaptionsTracklistRenderer.captionTracks`. Their `baseUrl` + `&fmt=json3` loads without a PO token (probed 2026-10-29). `Captions.parseJson3` turns the events into cues; the player shows every cue active at the time (auto-generated tracks roll two lines). The default track: the caption language (or the TV's), a manual track before an auto-generated one.
- **Storyboards:** `storyboards.playerStoryboardSpecRenderer.spec`: `url|level|level…`, each level `w#h#count#cols#rows#intervalMs#name#sigh`. The largest level is used; `$L` is the level, `$N` its name, `$M` the sprite page, plus `&sigh=`. `Storyboard.frame` finds a time's sheet and position.
- **Chapters:** from `next`: the `macroMarkersListItemRenderer`s in `engagementPanels` (title, `onTap.watchEndpoint.startTimeSeconds`, thumbnail), deduplicated and sorted.

## Android TV

The Android app plays like YouPipe (its docs/streaming.md), with the same copied code:
- `StreamExtractorChannel.kt` (NewPipeExtractor v0.27.2) returns the video's info: a static DASH manifest (H.264 up to the chosen height, or hardware VP9 above 1080p), the muxed stream, the HLS URL, captions (WebVTT), storyboards and chapters.
- `PlayerService` (`lib/player/player_service.dart`, a cut-down YouPipe `VideoPlayerService`): live → HLS; else the manifest file through ExoPlayer with the DASH client's User-Agent, falling back to the muxed stream through `PlaybackProxy.kt` (1 MB ranges at full speed). A mid-play error re-resolves once.
- **The video draws into a SurfaceView**, not a Flutter texture (2026-10-30). ExoPlayer opens the decoder at the stream's largest size so it can switch quality without a restart; on many TVs the hardware decoder then keeps its buffers at that size and crops each lower-quality frame out of them. Flutter's texture path on Android 10+ (ImageReader) ignores that crop, so the video filled part of the screen and the rest of the buffer showed as green. The emulator's decoder resizes its buffers instead, so it never showed this.
- **The SurfaceView sits behind the Flutter UI** (`VideoSurface.kt`, 2026-11-29), not in it. `MainActivity` gives Flutter a transparent surface above the window (`TransparencyMode.transparent`); `VideoSurface` puts a black frame with the SurfaceView behind the FlutterView, sized to the video's shape. The players are still built as `VideoViewType.platformView` (so no texture), but the app never shows that platform view: `PlayerService` sends `attachVideo` once a player is ready (the plugin's newest player: `video_player` keeps the id to itself) and `detachVideo` before disposing it, and `VideoSurface` sets the plugin's ExoPlayer (read from `videoPlayers`, like `Tunneling.kt`) on its own SurfaceView. While the player screen is on screen with its video ready, it and the app's root `Stage` are transparent (`Stage.seeThrough`); a full page over the player turns them black again.
  - Why: the platform view was shown with hybrid composition, which redraws the Flutter content above the video into extra image layers every frame. On a friend's older TCL Android TV those layers were left behind as faint copies of the player's buttons and Up next over the playing video. They also held several full-screen buffers each, so the system compositor's layering also saves memory.
- **Memory:** thumbnails are decoded at their card's size (`NetImage`), and Flutter's image cache is limited to 40 MB and 300 images (`main.dart`; the default is 100 MB), since many TVs have 1.5–2 GB shared with the video decoder.
- **Audio sync** (Settings, off by default; 2026-11-25): turns on ExoPlayer's **tunneled playback** for each video, set before it starts (`Tunneling.kt`, `PlayerService._tunnel`). The decoder and the TV's audio output then keep sound and picture together in hardware, as YouTube's own app does on Android TV. Normally ExoPlayer times each frame from the audio delay the TV reports, and some TVs report it wrongly, so the sound runs ahead of or behind the picture in every video (reported on a friend's Android TV with its own speakers, where YouTube's app was in sync; the Samsung TV and a Fire TV were fine).
  - `video_player` doesn't expose ExoPlayer's track selector, so `Tunneling.kt` reads the plugin's `videoPlayers` and each player's `trackSelector` by reflection (kept from R8 in `proguard-rules.pro`; the app compiles against `media3-exoplayer` at the plugin's version). Check it, and `VideoSurface.kt`, when upgrading `video_player_android` (written against 2.12.2).
  - Offered only where a hardware H.264 decoder lists `FEATURE_TunneledPlayback`; ExoPlayer still plays normally when a stream's decoders can't tunnel.
  - Playback speed may stay at Normal while it's on: ExoPlayer's audio sink doesn't change speed in tunneled mode unless AudioTrack playback params are on, and `video_player` builds the renderers.
  - The emulator's decoder can't tunnel. With the support check forced on, the setting reached the player and playback carried on (2026-11-25); whether it fixes the delay needs a TV that has it.
- No background playback, notification, downloads or casting: it's a TV app.

## The dev proxy

In a desktop browser, `Net.viaProxy` is on. Then:
- InnerTube calls, Shaka segment requests (a custom `https` scheme plugin) and hls.js requests (`xhrSetup`) go through `/proxy?u=` on the dev server, which sends a Tizen User-Agent.
- The proxy runs on the same machine, so stream URLs stay on its IP.
- Muxed `<video src>` plays directly, as it would on the TV.
