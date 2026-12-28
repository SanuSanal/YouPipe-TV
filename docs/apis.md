# Network calls

All calls go straight from the TV; they're signed out unless the user signs in (account.md). On Samsung, every origin below is also listed in `samsung/app/config.xml` (`<access origin>`), which replaces CORS there, and in the dev server's allowlist (`samsung/tools/dev-server.mjs`).

## YouTube (InnerTube, `www.youtube.com/youtubei/v1/…`)

| Call | Samsung | Android | Notes |
|---|---|---|---|
| `POST visitor_id` | `InnerTube.ensureVisitor` | `InnerTube.ensureVisitorData` | WEB. Cached as `yp.visitorData` |
| `POST search` | `InnerTube.search`, `searchMore` | `search`, `searchContinuation` | WEB. `params`: `EgJAAQ==` Live, `EgQIAxAB` this week's videos |
| `POST browse` `{browseId: UC…, params}` | `InnerTube.channel`, `browseMore` | `channel`, `browseContinuation` | WEB. Channel tabs and sort chips; `EgZ2aWRlb3PyBgQKAjoA` is the Videos tab |
| `POST browse` `{browseId: VL<id>}` | `InnerTube.playlist`, `playlistMore` | `playlist`, `browseContinuation` | WEB |
| `POST next` `{videoId}` | `InnerTube.next` (details, chapters, related, comments token), `nextMore` | `related`, `nextContinuation` | WEB |
| `POST next` `{continuation}` | `InnerTube.comments` | `comments`, `commentsContinuation` | WEB. Comment entities in `frameworkUpdates` |
| `POST player` | `InnerTube.player` | (NewPipeExtractor), then `IosProducer.streams` | Samsung: VISIONOS, then IOS_PRODUCER; Android: IOS_PRODUCER when NewPipe refuses the video or has no stream (streaming.md). Streams, captions, storyboards |
| `POST account/account_menu`, then `account/accounts_list` if it names no account | | `accountInfo` | Signed in: name, handle, photo. `loggedOut: true` means the session expired |
| `POST browse` `{browseId: FEwhat_to_watch}` | | `home`, `browseContinuation` | Signed in: the Recommended row |
| `POST browse` `{browseId: FEhistory \| FEplaylist_aggregation \| FEchannels}`, `POST guide` | | `accountFeed`, `subscribedChannels` | Signed in: Library rows, import |
| `POST like/like`, `like/removelike`, `subscription/subscribe`, `subscription/unsubscribe`, `browse/edit_playlist` (`WL`) | | `like`, `subscribe`, `editPlaylist` | Signed in: sync from `Library.remoteSync` |
| `GET www.youtube.com/feeds/videos.xml?channel_id=` | `ChannelFeed.latest` | `SubsFeed.latest` | Subscriptions feed; 404 for some channels, then the Videos tab (data.md) |

**A 403 from InnerTube** (2026-12-22):
- **Both apps** log the refusal, get a new `visitor_id` (at most once in 5 minutes, stored as `yp.visitorData`) and send the call once more.
- **Samsung, a refused stream:** the same renewal, then the video is resolved again (streaming.md).
- **Android, signed in:** if that's refused too, `search`, `next` and channel pages are sent once without the sign-in. The account's own lists, playlists, continuations of `browse` and changes (likes, subscriptions) aren't: signed out they'd mean something else.
- **The `Origin` header matters.** Probed from a PC: `https://www.youtube.com`, `null` or none gets 200; `file://`, `http://localhost:8090` and `app://…` get a 403 "Sorry…" page ("automated queries") on every InnerTube host. The packaged Tizen app sends **no** `Origin` (seen through the Web Inspector on the TV, Tizen 9.0), so it isn't affected; it does send youtube.com's cookies once signed in.

Signed in on Android, every InnerTube call carries the session cookie and `Authorization: SAPISIDHASH` (account.md).

## youtube.com pages (Samsung, signed in)

| Call | Samsung | Notes |
|---|---|---|
| `GET www.youtube.com/`, `/feed/history`, `/feed/playlists`, `/feed/channels`, `/playlist?list=WL\|LL` (`app=desktop&persist_app=1`, `credentials: 'include'`) | `Account.check`, `recommended`, `history`, `playlists`, `subscriptions`, `playlist` | `ytInitialData` from the HTML; about 1 MB each |
| `GET www.youtube.com/getAccountSwitcherEndpoint` (`credentials: 'include'`) | `Account.check` | The selected account's name, handle and photo: JSON after a `)]}'` line, about 4 KB |
| Navigation to `accounts.google.com/ServiceLogin…` and `accounts.google.com/Logout` | `Account.signIn`, `signOut` | The page loads from google.com, gstatic.com, googleapis.com (`<access>`); no `tizen:allow-navigation` (account.md) |

## Media

| Call | Who | Notes |
|---|---|---|
| `GET *.googlevideo.com/videoplayback` (ranged) | Shaka / `<video>` (Samsung); ExoPlayer, `PlaybackProxy.kt` (Android) | DASH segments, muxed stream |
| `GET manifest.googlevideo.com/api/manifest/hls_*` | hls.js; ExoPlayer | Live |
| `GET www.youtube.com/api/timedtext?…&fmt=json3` | `Captions.load` (Samsung) | VISIONOS caption tracks, no PO token |
| Caption tracks (WebVTT) from NewPipe | `Captions.load` (Android) | |
| `GET i.ytimg.com/vi/…`, `i.ytimg.com/sb/…` | `<img>`, CSS; `Image.network` | Thumbnails, storyboards |
| `GET yt3.ggpht.com`, `yt3.googleusercontent.com` | the same | Avatars, channel banners |

## Others

| Call | Samsung | Android | Notes |
|---|---|---|---|
| `GET suggestqueries.google.com/complete/search?client=firefox&ds=yt` | `InnerTube.suggestions` | `suggestions` | Search suggestions |
| `GET sponsor.ajay.app/api/skipSegments/<sha256 prefix>` | `SponsorBlock.segments` | `SponsorBlock.segments` | Only when SponsorBlock is on; only 4 hex characters of the hash leave the TV |
| `GET returnyoutubedislikeapi.com/votes?videoId=` | `Dislikes.count` | `Dislikes.count` | Unless turned off |
| `GET api.github.com/repos/SanuSanal/YouPipe-TV/releases/latest` | `Updates.check` | `Updates.check` | After Home loads, at most once a day, and from Settings → Version (release.md) |
| `GET github.com/SanuSanal/YouPipe-TV/releases/download/v<version>/<apk>` → `release-assets.githubusercontent.com` | | `_install` (`lib/ui/updates.dart`) | Only when the user chooses Install |

## Android platform channels

| Channel | Methods | Kotlin |
|---|---|---|
| `youpipe/stream_extractor` | `getVideoInfo {videoId, hl, gl, maxHeight}` | `StreamExtractorChannel` (copied from YouPipe) |
| `youpipe/playback_proxy` | `url {url, mimeType}` → loopback URL | `PlaybackProxy` (copied from YouPipe) |
| `youpipe/account` | `signIn` → cookie or null (opens `SignInActivity`), `clear` | `MainActivity`, `SignInActivity` |
| `youpipe/system` | `playing {playing}` (keep the screen on), `exit`, `abi` → the TV's first ABI, `install {path}` → null, `cancelled`, `signature` or Android's message, `tunnelingSupported` → bool, `tunneling {on}` → how many players were set (Settings → Audio sync), `attachVideo` → bool (the newest player's video on the surface behind the UI), `detachVideo`; for the phone link (link.md): `announce {port}`, `unannounce`, `key {key}`, `volume` → 0 to 1 or null, `setVolume {volume}` | `MainActivity`, `AppUpdater`, `Tunneling`, `VideoSurface` |

## On the Wi-Fi

- **Samsung:** `ws://127.0.0.1:8001/api/v2/channels/com.youpipe.tv.link`, the TV's own message server, for YouPipe on a phone (`link.js`, link.md).
- **Android:** the app is the server (`link.dart`, a free port, same path) while it's on screen, and announces `_youpipe-tv._tcp` over mDNS (`PhoneLink.kt`). A Fire TV's own DIAL server opens the app (`whisperplay.xml`).
