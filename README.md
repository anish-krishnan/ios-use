# ios-use

Tap **the model name ⌄** at the top of chat to switch between **Apple Intelligence**, **Qwen3-VL 4B** and **Qwen3.5 4B**. See [model setup and storage](MODELS.md) and [on-device benchmark results](Sim/report.html#nativeSection).

Ask a question in the chat and tap the arrow. Try **Which tabs are visible in Clock?** or **How long by transit from Ferry Building, San Francisco to SFO?** Follow up with **What about driving?** Expand the steps to see tool activity. See the [live guide](Live/README.md), [screens](Guide/index.html) and [computer-use research and prompt results](Live/RESEARCH.md).

Try **Check the weather** or **Will it rain today?** for a read of the current Weather screen. **Set a 10 minute timer** starts an ios-use countdown with [Apple AlarmKit](https://developer.apple.com/documentation/AlarmKit/scheduling-an-alarm-with-alarmkit). Allow Alarms on first use. The timer can alert even in Silent mode. Use **Cancel** in its chat to stop it.

Open installed apps by their visible name without configuring an app list. Try **Open Measure**, **Make a new note with “hey from ios-use”**, **Open the camera and take a photo** or **Search the web for when the Golden Gate Bridge opened**. Only press Send for a photo when the camera is pointed where you intend. Web queries go to Exa. The selected model reviews source excerpts on the device.

Use `zsh install-ios.zsh DEVICE_ID` for a developer install with an automatic app index. After adding, removing or hiding apps, use `zsh install-ios.zsh DEVICE_ID --index-only` to refresh the index without reinstalling. An Xcode-only install does not build the index. See [tool behavior and limits](Live/README.md#phone-tools).

The local model can search Apple Maps, inspect supported apps and preview rides. Apple receives searches. Uber and Lyft can receive both named stops. Lyft can skip optional airline information on a recognized airport screen. Waymo can search two public routes starting at the San Francisco Ferry Building and inspect an existing itinerary. A pickup confirmation requires independent on-screen and accessibility checks. The public City Hall run returned three estimates with a nearby Lyft pickup. Repeat runs can still omit a provider when the evidence is ambiguous. No booking or payment tool is available.

Open `ios-use.xcodeproj` with Xcode 27.3. The shared ios-use scheme contains the app, logic tests and UI tests. Run `xcodegen generate` after changing targets or sources in `project.yml`. The checked-in project is ready to open. The original Caliper bundle identifiers remain in place for signing and updates to existing installations.

## Chat history

Tap the menu in the upper left to search saved chats by their first message. Open any chat to read it or continue it. The square-and-pencil button starts a new chat immediately. To delete one, open its **…** menu and confirm **Delete chat**.

Completed turns are stored locally after each response, including questions, answers, tool steps, web sources, place results and fare estimates. Reopening a chat restores its follow-up context without running tools. Ask for fresh prices or directions when needed. The app starts with a blank chat on launch.

## Replay agent decisions on the Mac

[Open the interactive multi-step report](Sim/report.html) to step through unfamiliar synthetic tasks and compare local models. [Run the simulation](Sim/README.md) to test new prompts and layouts. This experiment has no phone input tool.

For the earlier single-decision benchmark, run `zsh replay.zsh guarded --reverse` for a local prompt experiment without live app interaction. See [Replay](Replay/README.md) for the Mac and iPhone comparison, limitations and how to add new tasks.

## Developer tests

The previous Labs screens are retired. The fictional planner and historical Calculator tests remain available to developers.

Run `zsh check-planner.zsh` on the Apple silicon Mac for the examples, or pass a quoted question. Run `zsh evaluate-planner.zsh` for eight evaluation cases in two menu orders. These commands print the questions and results to the terminal. Use fictional data. See [the planner notes](PlannerLab/README.md) for limitations.

A prior trial produced × when + was intended. The read-only check detected the unexpected operator while the keypad matched the expected layout. A later layout match cannot explain the previous wrong key. Keep Calculator input paused pending a new supervised diagnostic. See [the observed failure](RESULTS.md#restart-and-diagnosis).

## Review a local copy of the test history

Run `zsh check-report.zsh /path/to/checks.json` from this directory on the Mac. It uses the same qualification logic as the phone and prints every retained entry, including interrupted and mixed-network attempts. Timing statistics use successful fresh cellular attempts only. Each exported file is a snapshot of up to 12 attempts. Use the most recent one to avoid double counting. This command never contacts the phone.

## Scope

The iPhone tools use undocumented developer interfaces in `App/Session.m`. These depend on iOS authorization and may change. The app excludes its protected chat directory from device backups. Deleting chats removes the local transcripts. It has no effect on data already saved in other apps.

## Ride comparison demo

[QuoteLab](QuoteLab/README.md) is a separate Swift package on the Mac. Run `swift run --package-path QuoteLab compare-demo` for the fictional comparison and `swift test --package-path QuoteLab` for its tests.

## Checking a restart

If you choose to reboot, turn off Wi-Fi in Settings and disconnect USB first. Try a read-only request after unlocking, before reconnecting to the Mac. Record the phone’s result before using developer tools.

After restoring Wi-Fi, inspect the developer services before requesting preparation. The following command asks Xcode to leave the current developer image state alone. Replace the placeholder with the paired phone's name.

```sh
xcrun devicectl device info ddiServices --device "<paired phone>" --no-auto-mount-ddis
```

A service check after reconnecting describes the phone at that moment. The earlier disconnected run is the evidence for restart recovery. If authorization is denied, stop the test. Keep any system prompts and credentials on the phone.
