# Testing

Before a change is done:
- **Samsung:** `cd samsung && npm test`; when playback or InnerTube code changes, the self test in a browser and on a TV.
- **Android:** `cd android && dart format -l 120 lib test && flutter analyze && flutter test`; then run it on the TV emulator or a TV.

## Samsung app

### Unit tests

```bash
npm test
```

From `samsung/`: the parsers, manifest builder, storyboards, captions and the 403 recovery (`test/*.test.mjs`), on synthetic responses.

### In a desktop browser

```bash
npm run dev
```

- Opens http://localhost:8090 (the `tv` entry in YouPipe's `.claude/launch.json` starts it too). The 1920×1080 stage scales to the window.
- **Keys:** arrows move focus, Enter is OK (hold it for a card's options), Esc/Backspace is Back, Space is play/pause, letters type in Search, `` ` `` shows the diagnostics log.
- **Self test:** http://localhost:8090/?selftest, or Settings → Run the self test. Each result is logged as `SELFTEST|<case>|PASS|FAIL|<detail>`; test plays don't go into the history. It runs:
  - `visitor_id`, a search and a watch page (`next`);
  - 3 VODs played from 75% of their length through the player screen, so well past the 1 MB cap;
  - a made-for-kids video (the IOS_PRODUCER fallback);
  - a live stream found through the Live search filter.
- **The proxy stands in for the TV.** A desktop browser enforces CORS, so every call goes through `/proxy` (streaming.md), which allows the same hosts as `config.xml`. A pass here doesn't prove the TV's access policy; only a TV run does.
- 2026-10-29: 8/8 in desktop Chromium 152, and every screen checked by hand with the keyboard (Home, Search, player with storyboard previews, info, comments and captions, channel, playlist with queue, Subscriptions, Library, Settings).

### On a Samsung TV

#### One-time setup

1. **Developer Mode on the TV:**
   1. Open **Apps** and type **1 2 3 4 5** on the remote (or the on-screen number pad).
   2. Turn **Developer mode** on and enter this PC's IP address.
   3. Restart the TV: hold the power button until it turns off and back on.
2. **Connect:** run `C:\tizen-studio\tools\sdb.exe connect <TV-IP>`, then `sdb devices`. The TV should be listed as `device`.
3. **A Samsung certificate.** The TV refuses packages signed only with the Tizen author certificate (`YouPipeTV-dev`, which only proves the package builds).
   - **An existing one works.** A Samsung certificate isn't tied to an app. It needs to be for **TV**, list the TV's DUID (`sdb -s <TV-IP>:26101 shell 0 getduid`) and not be expired. YouPipe TV only uses Public privileges.
   - **To make one:**
     1. Install **Samsung Certificate Extension** (Package Manager → Extension SDK) if your Tizen tools don't list a Samsung option.
     2. Open the Certificate Manager (Tizen Studio, or the VS Code Tizen extension) and create a **Samsung** certificate for **TV**.
     3. **Sign in with your own Samsung account. Do this yourself; agents never type credentials.**
     4. With the TV connected, the distributor certificate picks up the TV's DUID.
   - **Certificates made in the VS Code extension** are listed in its own `%USERPROFILE%\.tizen-extension-platform\server\sdktools\sdk-data\profile\profiles.xml`. `tv.ps1` uses Tizen Studio's CLI, which reads `C:\tizen-studio-data\profile\profiles.xml`. Copy the `<profile>` element across; it points at the same files.
   - The certificate in use on 2026-10-28 is `MyProject-Samsung`, valid until 2027-10-20, for one TV (UE43CU7020, Tizen 9.0).

#### Each run

From `samsung/`:

```powershell
.\tools\tv.ps1 -TvIp <TV-IP> -Profile MyProject-Samsung -SelfTest
```

- **What it does:** builds, signs and installs the app. Without `-SelfTest` it then launches it.
- **With `-SelfTest`:**
  1. Stops the app (`sdb shell 0 was_kill YouPipeTV1`), because `shell 0 debug` hangs while the app is running.
  2. Relaunches it with the Web Inspector and forwards the inspector port to this PC.
  3. Runs `tools/tv-selftest.mjs`, which starts the self test over the DevTools protocol and prints the app's `YP|` log lines.
  It exits 0 when every case passes, and takes about 2 minutes.
- **Web Inspector:** the script prints `http://127.0.0.1:<port>`. Open it in Chrome to debug. `node tools/tv-selftest.mjs <port> "<expression>"` evaluates an expression in the app.
- **By hand:** Settings → Run the self test. The red button toggles the log.
- **A release package:** `tizen package -t wgt -s <profile> -- <file>.wgt` signs an unsigned `.wgt` from GitHub Releases (checked 2026-10-29), then `tizen install -n <file>.wgt -s <TV-IP>:26101`.
- The spike's self test ran 7/7 on the TV on 2026-10-28 (spike.md). The full app ran 8/8 on the TV on 2026-10-29 (1080p DASH, muxed 360p, live).
- 2026-10-30: Up next's Left and Right at a row's ends on the TV, driven through the Web Inspector (`tv-selftest.mjs <port> "<expression>"` dispatching keydown events): focus stays on the card and Up next stays open.
- 2026-11-25: Home's rows on the TV (UE43CU7020, Tizen 9.0), the same way: Right in the first row, Down, then Left opens the menu (it used to land on the first row's off-screen cards), Right returns to the second row's card, each row keeps its own position, and Right stops at a row's last card. Self test 8/8.
- 2026-11-25: the player's buttons on the TV, the same way: on v1.0.7 Left from Like dropped into Up next (its first card was nearer than Next, past the gap between the groups); now Play → Right → Right → Left returns to Next, and Left/Right stop at Previous and the channel button. The Android emulator never had it.
- 2026-12-22: on the TV (UE43CU7020) with an old stored `visitorData`, 2 VODs stuck on 403s (5/8); with the stream recovery (streaming.md) 7/8. The made-for-kids case failed everywhere, since YouTube no longer returns the muxed stream; with IOS_PRODUCER 8/8 (kids at 1080p).

## Android TV app

### Unit tests

```bash
flutter test
```

From `android/`: the library's JSON shapes and the WebVTT caption parser (`test/core_test.dart`), and the 403 recovery (`test/innertube_test.dart`).

### On the emulator

- The `YouPipe_TV` AVD (Android TV, x86_64). Use the SDK's adb (`%LOCALAPPDATA%\Android\sdk\platform-tools\adb.exe`), not the "Minimal ADB" on PATH.
- Build and install: `flutter build apk --debug --target-platform android-x64`, then `adb -e install -r build/app/outputs/flutter-apk/app-debug.apk` and `adb -e shell am start -n com.youpipe.tv/.MainActivity`.
- The AVD needs `hw.keyboard = yes` (in `~/.android/avd/YouPipe_TV.avd/config.ini`) for the PC keyboard to work in the emulator window; Esc is Back. Keys sent with `adb emu event send` never arrive; `adb shell input keyevent` does. Give it `hw.ramSize = 3072M`: with 1.5 GB it swaps during playback.
- Host graphics (`-gpu host`) once showed every video as green or broken blocks, for every build; it was fine on other boots, so restart it. `-gpu swiftshader_indirect` draws correctly but is too slow for video: choppy sound and rebuffering. The emulator's sound reached Windows on some boots and was silent on one.
- Drive it with `adb -e shell input keyevent DPAD_LEFT|DPAD_RIGHT|DPAD_UP|DPAD_DOWN|DPAD_CENTER|BACK`, type with `adb -e shell input text <text>` (Search's keyboard takes typed characters), and look with `adb -e exec-out screencap -p > shot.png`.
- 2026-10-29: Home rows, the left menu, Search (keyboard and suggestions), playback (DASH from VISIONOS through NewPipe), the player's controls, seeking with storyboard previews, Back, and Settings checked on the Android 16 TV emulator.
- 2026-10-30: Back from the menu (Home, then the exit prompt), Up next (the new video starts with its details and controls shown, the new list arrives), Esc and Backspace as Back, and DASH and live HLS through the SurfaceView checked on the TV emulator. Its decoder resizes its buffers on each quality change, so the green-area bug (streaming.md) only showed on a real TV.
- 2026-10-30: Up next's Left and Right at a row's ends hold focus on the card; Up from the first row returns to Play. `adb shell input keyevent` a second or so apart: the player's controls hide after a few seconds of playback, so pause first or a slow screenshot lets Right seek instead.
- 2026-10-30: the update prompt with a build made with `--dart-define=APP_VERSION=1.0.0` (Install focused, the download with progress, Android's installer asking to allow unknown apps, Cancel back to Home), and Settings → Version showing the newer version; Samsung's prompt and Version row in the dev server.
- 2026-11-01: opening the account or Search for the first time no longer rebuilds Home (it lost its place, and OK or Right from the menu left focus in the menu); Home keeps its row and the menu returns to it. Found on a Fire TV, checked on the TV emulator.
- 2026-11-25: the same row steps as on the Samsung TV (Right in the first row, Down, Left, Right, Up): Left opens the menu, Right returns to the second row's first card, Up returns to the first row's second card. The Android app never had Samsung's bug: each row is one focus stop. A quick-booted emulator had no network (Home showed only Continue watching); a cold boot (`-no-snapshot-load`) fixed it.
- 2026-11-29: the video on its own SurfaceView behind a transparent Flutter UI (`VideoSurface.kt`): DASH plays under the controls, the controls fade out with nothing left over the video, the next video from Up next starts black and then plays, Back returns to Home with no video showing. The controls now hide once a slow-loading video starts. Memory with the same video playing: about 357–361 MB PSS, against 372–378 MB with the platform view. The channel page over the player covers the video, and Back returns to it playing.
- 2026-11-29: Right along the player's buttons now reaches the channel button. From Like it used to move focus to the screen's own key-catching node (its full-screen rect, centred mid-screen, was the nearest candidate), so no button showed focus; that node now skips traversal.
- 2026-12-22: on a Fire TV Stick (AFTKM, 32-bit), a made-for-kids video (NO_STREAMS before), a kids' live stream and a normal video play with the IOS_PRODUCER fallback. A release from GitHub stays installed next to a test build with a temporary `applicationId`.

### On a TV

`adb connect <TV-IP>:5555` (with network debugging on), then `adb install -r` the APK, as the website explains. A debug build is signed with the debug key, so it won't install over a release from GitHub (`INSTALL_FAILED_UPDATE_INCOMPATIBLE`) without uninstalling it first, which clears the TV's library and sign-in.
