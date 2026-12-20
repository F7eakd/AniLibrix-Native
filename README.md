# AniLibrix Native

[По-русски](README.ru.md)

Swift 6, SwiftUI and AVKit for Apple silicon and macOS 15+. Run `bash build.sh` from the project directory with Apple Command Line Tools installed. The resulting app is signed ad hoc for local use.

Run model checks with `swiftc -swift-version 6 Models.swift Transfer.swift Tests.swift -o /tmp/ani-tests && /tmp/ani-tests`.
Run the isolated teardown check with `swiftc -parse-as-library Lifetime.swift -o /tmp/ani-lifetime && /tmp/ani-lifetime`. This checks weak references after detaching 50 AVPlayer items using a missing file. It does not measure live-stream or SwiftUI allocations.

⌘O opens a local movie. ⌘R refreshes. ⌘[ returns from details. ⌘, opens playback and notification settings. Right-click a history entry to remove it and its progress. New releases refresh every ten minutes while the latest tab is selected with an empty search.

Library data lives in ~/Library/Application Support/local.AniLibrix.Native/library.json. Favorites and progress are local. No account login, cloud sync or torrent engine. Live results depend on third-party API and stream availability.

Original project courtesy of AniLibria and the AniLibrix contributors, https://github.com/pavloniym/anilibrix (MIT). The dark icon source is AppIcon-Dark.png. Run `swift Icon.swift` to package AppIcon.iconset.

## 1.1

The top navigation replaces the sidebar. Use the carousel dots or arrow to choose a featured release. Browse rows by trackpad or arrow buttons.

In the player press F for full screen or Esc to close playback. When a marked opening or ending is playing, click the skip button or press S. The Главы menu shows the available time ranges and lets you jump to their start or end. The service supplies these timestamps per episode. If timestamps are absent, there is no timed skip prompt. Local files have no service markers.

## 1.2

Custom playback controls use AVPlayerLayer. Click Серии or press E for the episode drawer. Previous and Next move between available streams. Command plus Left or Right changes episodes. Plain Left and Right seek ten seconds. Space toggles playback, M toggles mute, and F toggles full screen. Esc closes the drawer first, then the player. The custom bar has no Picture in Picture control.

Live checks on Ледяная стена 2 covered switching 1 → 2, drawer selection of 4, previous to 3, opening skip to 2:55, ending skip to 23:34, resume at 0:14 on 1, navigation to 12, keyboard return to 11 and automatic advance to 12. Previous and Next were disabled at the respective boundaries.

## 1.3

Click the arrow beside one episode or use Скачать серии to select all, unwatched, or individual episodes. The picker shows the actual resolution available for each selection. A series and episode can have one queued or saved copy. Remove a copy before requesting another resolution.

Open Загрузки to pause, resume, retry, cancel, play, or reveal completed MP4 files in Finder. Transfers run serially while AniLibrix is running and resume from completed segments after relaunch. The app prefers a saved copy when playing that episode. Episodes without a saved copy still use the network, including during autoplay. macOS Trash receives removed completed downloads.

Files are under ~/Movies/AniLibrix in per-download directories. Keep the original in place for offline playback. Copy the MP4 to export it. The download index is stored beside library.json. Allow temporary free space for both the transport stream and the completed MP4.

The app supports finite, unencrypted, single-quality MPEG-TS HLS playlists. Packaging uses an existing FFmpeg executable from /opt/homebrew/bin, /usr/local/bin, or Downie 4 on this Mac. FFmpeg is not bundled. The app passes a local transport stream for remuxing without re-encoding. An expired stream link or a server limit may require a later retry.

## 1.3.1

In full screen, the title and playback controls fade after 2.5 seconds of inactivity. Move the pointer to bring them back. They stay visible while paused, buffering, adjusting the timeline, or browsing episodes. Windowed playback keeps both bars visible.
