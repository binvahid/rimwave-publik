# Rimwave

Rimwave puts music controls and system vitals in your Mac’s notch. Hover to skip a song, scrub through a track or check CPU and memory use. Move away and the controls tuck back into the menu bar.

## Light on your Mac

| Feature | How it works |
| --- | --- |
| Universal download | One disk image for Apple silicon and Intel |
| Animated bars | macOS Core Animation runs the compact loop without recording or analyzing audio |
| System vitals | CPU, memory and temperature sampling stops when you close Vitals |
| Optional live waveform | Audio analysis sleeps when the meter is hidden and stops when you pause playback |

[Privacy notice](PRIVACY.md) · [Terms](TERMS.md) · [MIT license](LICENSE)

## Try it

Get [Rimwave on Publik](https://publikhq.com/rimwave-publik) or download the DMG from [GitHub Releases](https://github.com/binvahid/rimwave-publik/releases/latest). Drag Rimwave Publik.app to Applications. The universal app runs on macOS 14 or later on Apple silicon and Intel. The build is locally signed and has not been notarized by Apple, so macOS may block it.

Open **Rimwave Publik.app**, review the privacy options and continue to sign in with Publik. An internet connection is required at launch. This edition uses no AI features. You can keep the original Rimwave app installed. While Rimwave Direct or Alcove is running, the Publik edition pauses its notch, earbud monitoring and key handling. Quit the other notch app to use this edition.

![Rimwave music controls](Preview.gif)

- Hover or click to expand. Move away or click the background of the open panel to collapse.
- Click play/pause, previous or next. Swipe horizontally to skip. Drag the progress bar and release to seek. The player decides which actions are available.
- The expanded player shows elapsed time and total duration under the seek bar. A pair of waves in the cover colors travels toward the round handle, inspired by [Samsung's One UI 9 music player](https://www.youtube.com/watch?v=NSei1aRUDk0&t=16s). The track flattens on pause, while dragging, or with Reduce Motion enabled.
- Click the source icon at lower left to bring the playing app forward. For browser media this brings up the app, which may have multiple tabs.
- Right-click the notch, click the ellipsis, or use the wave icon in the menu bar to change hover, artwork and haptic settings, refresh the connection, or quit.
- Turn off **Show Artwork When Closed** for a bare notch at rest. With no media session the notch stays bare and the expanded view shows **Nothing Playing**.
- During video playback or pause, the closed notch stays clear. Hover over the camera or click it to open **Vitals**, then select **Video** for playback controls. Moving away hides the notch again. Volume, brightness and device alerts still appear briefly.

Rimwave prefers the display with a camera cutout. If none is available it draws a floating island on the primary display. It follows macOS Reduce Motion.

## Settings

Rimwave uses the bundle identifier `app.rimwave.publik` and stores its own preferences. Your Direct preferences stay separate. macOS may require fresh approval for permissions after installing a locally signed build.

Choose **Settings…** at the top of the notch or menu bar menu. Opening **Rimwave Publik.app** again while it is running brings the same window forward. Use **⌘,** with Rimwave focused or **⌘W** to close the window and keep the notch running. Changes take effect immediately. The window and menu share the same preferences.

- **Appearance** adjusts the expanded width (340 to 396 points), corner radius (20 to 44 points), compact artwork, animation speed (0.70 to 1.40×) and music progress waves. The notch reserves space around the physical camera. **Replay** uses sample artwork and the actual notch renderer. Animation speed affects the interface springs only. Music timing and alert duration stay the same.
- **Behavior** controls hover, the opening delay (0 to 600 ms), the default Music or Vitals page, haptics and waveform mode. Try either page on the notch without changing your default.
- **Alerts** controls volume, brightness, battery and earbud notifications. You can turn off low earbud battery warnings independently. **Show** displays the current battery or earbud reading in the notch.
- **Privacy** lets you control optional counts, read the bundled notices, forget your local sign-in, or draft a request to remove previous counts. Restore Defaults leaves your privacy choice alone.
- **Permissions** shows Bluetooth access, HUD key handling and the current audio signal. **Open Settings** goes to the relevant macOS privacy pane. **Show in Finder** reveals the installed copy for re-adding after a local build. A silent or stopped player may show no signal even when access is granted.

**Restore Defaults…** asks for confirmation and only resets these preferences. It leaves macOS authorizations alone. Animation previews stop at rest, and closing the window releases the preview and status timer.

## System Vitals

Expand the notch and click **Vitals** in the top right. **Music** switches back without changing playback. You can also right-click the notch and choose **Show System Vitals** for a seven-second preview, or **Open Vitals First** to open directly to the gauges on hover or click. The player remains the default.

- CPU shows the percentage of total CPU capacity in use across all cores. The first reading needs two samples, about 300 ms apart.
- RAM shows the fraction of installed memory used, with the used and total amounts below. It includes non-purgeable anonymous, wired and physically compressed memory, excluding reclaimable file cache.
- CPU Temp shows the average of available CPU sensor readings in Celsius. The arc spans 0 to 100°C. The separate thermal status comes from macOS. These read-only temperature probes use a private AppleSMC interface with known Apple silicon sensor names. Unavailable readings show a dash.

Vitals samples locally about once per second while open. Switching back to music, collapsing, or sleeping cancels the task and releases the sensor connection. The live audio tap pauses while Vitals is visible.

## Battery, AirPods and Galaxy Buds2 Pro

Right-click the notch to switch **Battery Alerts** and **AirPods & Galaxy Buds Alerts** on or off. The earbud switch keeps your previous AirPods preference. Select the battery or connected earbud entry to see the current reading again. Connection and disconnection alerts animate inside the existing notch or the open player's timeline.

- Mac battery alerts cover plugging in, unplugging, reaching full charge, crossing 20% or 10% on battery, and changes to Low Power Mode. Vitals also shows the current battery percentage.
- To enable detailed readings, choose **Allow Bluetooth for Earbuds…** directly below **AirPods & Galaxy Buds Alerts**, then click **Allow** in the macOS Bluetooth dialog. The command disappears once access is granted. If the prompt does not appear, open **Bluetooth** under **Privacy & Security** in **System Settings**, click **+** to add **Rimwave Publik.app**, enable it, then reopen Rimwave. AirPods can show left, right or combined battery data depending on the model and macOS. The optional battery getters are private and may change.
- Earbud alerts appear only for connections, confirmed disconnections and low battery. Rimwave waits 1.5 seconds to confirm a lost audio route. It warns separately for each bud at 20% and again at 5%, including when the first reading is already low. A first reading at or below 5% gives just the critical warning. Each bud rearms at 25% or after a confirmed disconnect. Charging or docked Galaxy Buds stay quiet. Case and in-ear changes alone never trigger alerts. If only a combined percentage is available, the warning omits the side.
- If you miss the notch alert, open the Rimwave menu. A warning triangle replaces the wave until you open and close the menu. **Last earbud warning** shows the most recent warning and time for this session. Switching off low-battery alerts clears it.
- While earbuds are connected and low-battery alerts are enabled, Rimwave rechecks local macOS readings every 30 seconds as a backup to Bluetooth events. When Samsung stops updating and the system percentage drops, Rimwave confirms the low reading before warning. An incomplete per-bud report can also trigger a check of a critical system reading. Warnings based on the system level say **macOS** in the menu and never assign it to a particular ear.
- For **Galaxy Buds2 Pro**, keep “Buds2 Pro” or “SM-R510” in the device name if the Mac does not supply a model. The alert shows L, R and Case when reported. A lightning bolt indicates charging. [Watch a preview with example readings](Earbuds.gif).
- If detailed readings are missing, select the Buds as the Mac's sound output, then click the device in Rimwave’s menu to retry. On Macs that incorrectly report the paired Buds as disconnected, Rimwave checks the exact Bluetooth address of the active audio output. Another Buds app may already be using the Samsung channel. Rimwave falls back to a single macOS percentage when available, then to connection status. It clears missing readings on status updates and drops the detailed values when the channel closes.

Rimwave listens to Core Audio events and opens a read-only RFCOMM channel to an already paired and connected Buds2 Pro after Bluetooth authorization. It does not scan, pair, change settings or poll the earbuds. A failed connection gets two delayed retries. Turning off the alerts, sleeping or yielding to Alcove closes the channel. The local decoder uses the [Buds2 Pro service and feature definitions](https://github.com/timschneeb/GalaxyBudsClient/blob/master/GalaxyBudsClient/Model/Specifications/Buds2ProDeviceSpec.cs) and [status message format](https://github.com/timschneeb/GalaxyBudsClient/tree/master/GalaxyBudsClient/Message/Decoder) documented by GalaxyBudsClient. The system fallback uses the optional IOKit accessory power source interface.

## Volume and brightness

Change the volume, mute, or press a built-in display brightness key. The notch widens to show a symbol, label and level bar for 1.5 seconds after the last change. An open player shows the level in the timeline row instead. Right-click the notch to toggle **Volume HUD**, **Brightness HUD** or **Show HUD Percentage**.

**Replace System HUDs** is enabled by default in this build. To activate it, grant Rimwave the system control permission macOS requests. On macOS 27.2, look in **System Settings under Privacy & Security, then Device Control and Data Access**. On earlier macOS versions this is called **Accessibility**. You can use **Allow HUD Key Access…** in Rimwave’s menu to return to the settings pane. Rimwave detects the grant while running. A rebuilt, locally signed app may need permission again.

This is a broad macOS permission. Rimwave uses it to filter system-defined events for volume up, volume down, mute, brightness up and brightness down. The filter never requests normal typing events. It adjusts the current audio output or built-in display directly so a handled key displays only Rimwave’s HUD. Hold Option and Shift together for quarter steps. Other modified shortcuts, standard function keys and unrelated media keys stay with macOS.

Turn off **Replace System HUDs** to return all keys to macOS. Rimwave can still observe volume changes. Disabling either individual HUD also returns its keys to macOS. Without permission, when Rimwave is paused for Alcove, or if the device cannot be adjusted, the native indicator may appear. Fixed-volume outputs may not report a value.

Rimwave shows **Display** only when it handles a brightness key or you request a preview. Automatic adjustments, waking the screen and using the Control Center slider stay quiet. Rimwave reads built-in display brightness on demand through DisplayServices. External display brightness is not controlled.

## Waveform modes

Right-click the notch and open **Waveform** or go to **Music** in the **Behavior** section of Settings. Choose a mode while music is playing.

- **Animated** is the default on first launch and after **Restore Defaults**. It follows play and pause with a repeating pattern and needs no audio access. Core Animation runs the compact loop while Rimwave's display clocks sleep.
- **Balanced** measures five frequency bands, from bass on the left to treble on the right. It keeps each band's highest reading over 50 ms so brief peaks can still show up. In the compact notch, Rimwave sends 20 target heights per second to Core Animation, which fills in the frames between them. The bars ease into each new height over 50 ms.
- **Live** sends the latest readings directly to the bars up to 60 times per second. Choose this for the quickest response to the music.
- **Off** stops the bars and audio analysis and keeps the playback controls available. Turning **Show waveform** back on restores the last mode. An existing Off setting survives an upgrade.

On macOS 14.2 or later, start playback in Balanced or Live and allow Rimwave to capture system audio when macOS asks. Only system audio access is needed. To change this later, open [Screen & System Audio Recording in Privacy & Security](https://support.apple.com/guide/mac-help/mchld6aa7d23/mac) and check Rimwave under **System Audio Recording Only**. Choose **Refresh Now Playing** after changing access. If macOS asks for a restart, quit and reopen Rimwave.

Balanced and Live use the same analyzer, which updates about 60 times per second. After a quarter second of silence, the compact meter clock sleeps until the next audible level. While the meter runs and the pointer is far from the notch, Rimwave checks for an approaching pointer on those same frames. Regular mouse tracking resumes near the notch or when the meter sleeps. Reduce Motion stops both analysis and bar animation.

The seek bar uses the five levels to lift its crests. In Animated mode those levels follow the repeating pattern. With the waveform off or audio unavailable, the waves still move with playback at a steady height. Only the player's reported time controls the position of the handle. A stream with no known duration shows an inactive track.

Balanced and Live use a private Core Audio process tap during visible playback. It follows the player or its audio helper. Browser tabs and installed web apps may share one audio process, so other tabs in that browser can affect the bars. If no output matches, a source blocks capture, or audio permission is absent, the bars stay flat. Rimwave never falls back to tapping the entire system mix.

## Publik account and privacy

Rimwave checks your account with Publik at launch. Sign-in runs in a temporary web view. A network failure offers a retry. The notch and permission prompts wait for a signed-in account. The app registers with the label “Mac”, an installation ID, the app version, operating system and architecture. It keeps its installation key in a file accessible to your account under `~/Library/Application Support/publik/apps/`.

On first launch or upgrade from 0.12.8, the app waits for Continue before it contacts Publik. The usage switch starts off. A saved choice applies on later launches. When enabled after a successful account check, Rimwave sends a launch event and updates every 30 minutes. Turning the switch off cancels future updates. Publik associates the counts with your account and keeps daily records for 400 days.

The switch cannot override a shared Publik opt-out, `DO_NOT_TRACK=1` or `PUBLIK_TELEMETRY=off`. Rimwave does not change shared opt-out settings. The [privacy notice](PRIVACY.md) explains the shared usage ID, account and data deletion options. Direct has no Publik integration.

## Playback and privacy

Rimwave follows a single session selected by macOS. If a song is missing, check Now Playing in Control Center, start playback in the source app, then choose **Refresh Now Playing** in Rimwave. Some websites omit artwork, track details, duration or controls. Data can arrive in stages. A paused track can remain visible while macOS keeps the session available.

Rimwave distinguishes the installed YouTube and YouTube Music web apps and uses the media type when supplied. For sessions without a type, it uses the player, service, filename, artwork shape and album information. Browser tabs with no music cues are treated as video. Players with missing or inaccurate metadata can be misclassified.

The app receives playback metadata, images, timing and available commands locally. In Balanced and Live, Rimwave processes each audio buffer in memory and passes only five levels to the display. It never writes audio to disk, sends audio off the Mac, reads browser tabs, or accesses the microphone or screen.

Rimwave is available under the [MIT license](LICENSE). It bundles [MediaRemote Adapter v0.9.1](Vendor/mediaremote-adapter/README.md) under its [BSD license](Vendor/mediaremote-adapter/LICENSE). The helper uses the private macOS MediaRemote framework and system Perl. A macOS update can affect compatibility. No Homebrew, Chrome extension, or separate media utility is required.

## Build and test

Use macOS 14 or newer with Swift 6 and the macOS SDK. Quit a running Publik build before rebuilding. The tests use local responses for the Publik API and require no account.

The project includes the public application token for the `rimwave-publik` listing in `publik-app-token.txt`. It identifies the application during registration. Never replace it with a user credential, developer session or personal access token. Forks published under a different listing need their own application token and matching `Publik.appSlug` in `Sources/Rimwave/Publik.swift`.

```sh
swift test
./Scripts/build.sh
```

The script compiles the Swift app and the vendored helper, generates the icon, and ad hoc signs Rimwave Publik.app for local use. This build is not notarized for distribution. Launch the app bundle for real playback. A bare SwiftPM executable lacks the helper resources.

To verify registration after building, run the following from the project root. This registers the installation and checks the wallet with Publik. It never starts the notch or sends usage events.

```sh
PUBLIK_SELF_TEST=1 "./Rimwave Publik.app/Contents/MacOS/RimwavePublik"
```

## Package a release

Use a Swift toolchain and macOS SDK that can build for Apple silicon and Intel. Set the release and build numbers in `Scripts/Info.plist`, then run the following from the project root.

```sh
bash Scripts/test-release.sh
./Scripts/release.sh
```

The script stages a universal app in `.build` and leaves the running development copy untouched. It checks both architectures, the app signature and the bundled helper in the extracted ZIP and the mounted disk image. It writes the DMG, ZIP, installation notes and SHA-256 checksums to a versioned folder in `Releases`. Run `shasum -a 256 -c SHA256SUMS.txt` from that folder to check the two packages.

For a public release, add release notes in `Releases.md` and push a new tag such as `v0.13.0` that matches the version in `Scripts/Info.plist`. The [release workflow](.github/workflows/release.yml) tests the tagged source on macOS, runs the packaging script and publishes the verified DMG, ZIP, installation notes and checksums to GitHub Releases. Keep local builds for testing. To verify a download, use the checksums attached to that GitHub release.

These packages use an ad hoc signature. macOS may block downloads. See [Apple’s Developer ID and notarization process](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution).

## Test coverage

Run the full suite on a Mac with a desktop session before tagging. GitHub Actions skips one interactive Settings window test because opening that window can stall the hosted runner. It runs the remaining tests sequentially, including the consent and sign-in tests, before packaging.

Tests cover display geometry, animation, control routing, partial stream reads, example sessions, audio source matching, stereo layouts, frequency response and silence. The optional `Scripts/TestPlayer.swift` publishes a silent, temporary system session for testing media controls. It produces no audio. Run it only when no media is playing.

## Motion and preview

- `NotchGeometry.swift` and `Layout.swift` measure the cutout and position content and hit targets.
- `Motion.swift` controls dwell time, exit grace, springs and wave movement. `Timeline.swift` samples the album colors and draws the seek bar.
- `RimwaveSettings.swift` stores the shared preferences. `SettingsWindow.swift` provides the AppKit controls and `SettingsPreview.swift` renders the sample notch.
- `HUDKeys.swift` routes supported media keys. `HUD.swift`, `BrightnessMonitor.swift` and `VolumeMonitor.swift` handle system level changes.
- `NowPlaying.swift` and `MediaItem.swift` handle the system session and media commands.
- `AudioSource.swift` matches the active player. `AudioTap.swift` handles the tap and buffer formats. `Spectrum.swift` analyzes the five frequency bands.
- `RimwaveView.swift` handles input and display refresh. During steady compact playback, `CompactMeterClock.swift` updates just the five bar layers for Balanced and Live. It hands the latest levels and wave phase back to the view on interaction. `BalancedMeter.swift` interpolates peaks and `AnimatedMeter.swift` runs the playback loop. Both display clocks stop when paused and settled or during compact playback with Animated or Off selected.
- `RimwaveSurface.swift` uses a single image during transitions. Once settled, it keeps the artwork and controls in place, updates the meter and timeline independently, and redraws timestamps only when they change. `Renderer.swift` shares drawing code with the offline preview.
- The [animation preview](Preview.gif) and [timeline close-up](Timeline.gif) feed an offline test pattern into the same analyzer. They use the original sample artwork and controls. The real app replaces the star with the source app icon.

Regenerate the offline preview from this directory using zsh or bash.

```sh
mkdir -p .build
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" -parse-as-library \
  Sources/Rimwave/{Layout,Motion,HUD,NotchGeometry,PlaybackState,MediaItem,Renderer,Timeline,Artwork,Spectrum,VitalsDrawing,Vitals,Temperature,EarbudsMonitor,EarbudsAlerts,GalaxyBuds*,BatteryMonitor}.swift \
  Scripts/Preview.swift -o .build/preview
.build/preview
.build/preview --timeline
.build/preview --earbuds
```
