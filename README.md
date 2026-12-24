# SteadyPlay

A macOS menu bar app that can reduce game-stream stutter by pausing nearby Apple connections. It runs on Intel and Apple Silicon Macs with macOS 13 or later.

## Install

1. If you’re replacing a previous copy, choose **Quit SteadyPlay** from its menu. Your existing app rules, process selections and recent activity carry over.
2. Open the DMG and drag **SteadyPlay.app** onto the **Applications** shortcut. Open the installed copy. To enable **Stream Smoothing**, choose **Set Up Stream Smoothing** when prompted and approve the macOS administrator prompt.
3. Turn on **Launch SteadyPlay at Login** in **Settings → General** if you want SteadyPlay to start automatically. SteadyPlay may show **Allow SteadyPlay to Launch at Login…** if it needs your approval.

Stream Smoothing controls Apple Wireless Direct Link (AWDL). Setup gives your account passwordless permission for two commands, /sbin/ifconfig awdl0 up and /sbin/ifconfig awdl0 down. The app uses a validated sudoers drop-in. Use **Settings → General → Remove Stream Smoothing Permissions** to remove the rule SteadyPlay added. You can retry with **Set Up Stream Smoothing** after fixing a reported sudoers issue.

The app is ad-hoc signed. If macOS blocks it because it cannot verify the developer, Apple describes the per-app **Open Anyway** option in [Privacy & Security](https://support.apple.com/en-au/102445).

## Use

- A **wireless controller** means Stream Smoothing is inactive. A **slashed controller** means it’s active. A **circled question mark** means the status is unavailable.
- **Stream Detected** lists streams detected for either feature. An app running under **While Open** alone does not count as a stream.
- **Automatic** (default) follows your Stream Smoothing rules in Settings → Apps.
- **Always On** keeps Stream Smoothing active while SteadyPlay runs. **Always Off** turns it off and restores nearby Apple connections. Both override app rules until you change modes. Game Mode follows its own rules.
- SteadyPlay restores connections it paused after the last qualifying app or stream ends. Dedicated detectors have about three seconds of grace. Traffic-based detection also has a quiet period before the stream clears.
- **Quit SteadyPlay** restores nearby Apple connections if the app paused them.

AirDrop and other Apple peer-to-peer features may be unavailable while nearby Apple connections are paused. Regular Wi-Fi stays enabled. If you force-quit SteadyPlay while it has paused those connections, reopen it and choose **Always Off** to restore them.

## Settings

- **Apps** has one row per configured app. Choose **Add App…** to pick a running app or **Browse Applications…** to find an installed one. **Remove from List** clears the selected app’s rules and leaves the app installed. Under **Stream Smoothing**, choose **While Open** to pause nearby Apple connections whenever the app runs, **While Streaming** to pause them during a session, or **Off** to skip smoothing for that app. Set **Game Mode** independently in the next column.
- **While Streaming** uses dedicated signals for Steam Remote Play, Nightjar and Moonlight, and incoming traffic for other apps. Steam, Nightjar and Moonlight also offer **While Streaming (Network Detection)** under **Stream Smoothing**. Existing combinations of dedicated and manual detection stay selected until you choose a new rule.
- Select an app and open **Monitored Processes…** to choose which executables count for traffic-based detection. Start a session first if a helper appears only during a connection. Clear all selections to watch all detected processes. Your selection is saved when the helpers restart and applies to traffic detection for both Stream Smoothing and Game Mode.
- **General** contains Launch SteadyPlay at Login, the Stream Smoothing mode and permission setup. **Activity** shows the last 25 events, including stream detection, Stream Smoothing changes, Game Mode changes and errors. History is saved locally across restarts.

## Game Mode

On an Apple silicon Mac with macOS 14 or later, open **Settings → Apps** and use the **Game Mode** column. If you see **Setup Required**, open **Settings → General** and choose **Set Up Game Mode…** or **Import from File…**. **Unavailable** means this Mac or macOS version does not support Game Mode control. Each app starts with **macOS Default**. SteadyPlay leaves Game Mode up to macOS for that app. Other apps’ rules still apply. Choose **While Streaming** to use the Steam Remote Play, Nightjar or Moonlight detector where available. Other apps and unavailable detectors use the shared traffic sampler. Choose **While Open** to use the client’s running state. These choices work independently of Stream Smoothing.

SteadyPlay restores the previous Game Mode policy after the last qualifying app or stream ends or when you quit. Reopen SteadyPlay after a force-quit so it can recover any pending restoration. If you change the system policy during an override, SteadyPlay lets that change take effect for the rest of the session. The menu shows **Game Mode · Active** when SteadyPlay confirms Game Mode is on for a matching rule. **Manually Overridden** means SteadyPlay detected a change outside the app and will leave it in place for the rest of the session.

## Updates

In **Settings → Updates**, see the installed version, turn **Check for updates automatically** on or off, opt in to **Include Beta and Pre-release Versions**, or choose **Check for Updates**. Automatic checks run when SteadyPlay opens and every 24 hours while it runs. SteadyPlay asks before downloading and installing an update. Open the installed copy from a writable Applications folder so it can replace itself and reopen.

Updates use the public GitHub release list and GitHub’s SHA-256 digest for the uploaded DMG. Name the asset after the release version, such as `SteadyPlay-0.2.5.dmg`. Drop the leading `v` and any build metadata from the tag and keep any pre-release suffix. The updater also recognises older releases’ `SteadyPlay.dmg` filenames. The DMG must contain the signed `SteadyPlay.app` at its root. Use a version tag that matches the app version. For a pre-release, set `STEADYPLAY_RELEASE_TAG` to the full tag when running `build.sh`, so later builds can compare their pre-release versions correctly.

## Stream signals

Steam detection looks for desktop Steam's streaming_client process in its installation. Nightjar detection follows the session-start and session-end messages in the current user's Nightjar desktop log. It was built against the log format in Nightjar 7.9.0 and ignores messages older than the running Nightjar process.

Moonlight detection follows video-start and disconnect messages in the desktop app’s current session log. If the log is inaccessible, Moonlight’s **While Streaming** rule falls back to traffic detection. When connecting to Apollo on Windows, SteadyPlay follows the Moonlight client running on the Mac.

Traffic-based detection estimates activity from per-process receive counts using macOS nettop. It includes helpers that macOS exposes inside the app bundle. A pair of strong samples is required to start, so detection takes a few seconds. TeamViewer uses a lower threshold, allows gaps between the two starting samples and holds the signal for 20 seconds after qualifying traffic. A sustained download can trigger the same rule. A mostly static desktop or traffic handled outside the app bundle can escape detection. **Monitored Processes…** shows the most recent sample in KiB when available. Use **While Open** to cover a client for its entire running time.

If Nightjar is running and the menu says **Nightjar log unavailable**, use **Settings → App → Logs → Open logs folder** in Nightjar. The expected location is ~/Library/Application Support/Nightjar/logs/nightjar.log.

- [Steam Remote Play client process reference](https://github.com/ValveSoftware/steam-for-linux/issues/13176)
- [Nightjar desktop documentation](https://github.com/RamazanKara/nightjar/tree/v7.9.0/protocol/desktop#using-nightjar)
- [Nightjar 7.9.0 session log source](https://github.com/RamazanKara/nightjar/blob/v7.9.0/protocol/desktop/src/app/session.rs)
- [Moonlight desktop log setup](https://github.com/moonlight-stream/moonlight-qt/blob/master/app/main.cpp)
- [Moonlight video start signal](https://github.com/moonlight-stream/moonlight-common-c/blob/master/src/VideoStream.c)

## Uninstall

Turn off **Launch SteadyPlay at Login** if enabled and quit SteadyPlay. To remove the Stream Smoothing permission it set up, run the following command from Terminal before moving the app to the Bin. Adjust the path if you installed it in a different folder.

~~~sh
"/Applications/SteadyPlay.app/Contents/MacOS/SteadyPlay" --remove-awdl-access
~~~

## Build and verify

On macOS with the Xcode Command Line Tools, run /bin/bash build.sh in the Source folder to build and sign the universal app in its build directory. You can run the portable policy tests from the same folder.

~~~sh
cc -std=c11 -Wall -Wextra -Werror -ISources Sources/StreamPolicy.c Tests/policy.c -o /tmp/steadyplay-policy-test
/tmp/steadyplay-policy-test
cc -std=c11 -Wall -Wextra -Werror -ISources Sources/TrafficPolicy.c Tests/traffic.c -o /tmp/steadyplay-traffic-test
/tmp/steadyplay-traffic-test
cc -std=c11 -Wall -Wextra -Werror -ISources Sources/GameModePolicy.c Tests/game-mode.c -o /tmp/steadyplay-game-mode-test
/tmp/steadyplay-game-mode-test
cc -std=c11 -Wall -Wextra -Werror -ISources Sources/UpdateVersion.c Tests/update-version.c -o /tmp/steadyplay-update-version-test
/tmp/steadyplay-update-version-test
~~~

The distributed app was cross-compiled for both Mac architectures.
