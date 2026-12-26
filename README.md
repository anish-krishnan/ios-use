# ios-use

ios-use is an experimental computer-use agent for iPhone. It uses Apple’s UI testing frameworks to open other apps, read their screens, tap controls and type text. Both model inference and UI control run on the phone.

## How it works

The [Objective-C driver](App/Session.m) loads XCTest and XCUIAutomation from the developer disk image and opens an `XCTRunnerDaemonSession`. iOS must authorize the session. A [time-limited background task](App/LiveAgent.swift) keeps the agent running while another app is in front.

Here’s what happens when you ask **“Switch to the Stopwatch tab in Clock.”**

1. **Read.** The driver launches Clock by bundle ID, verifies the foreground process and snapshots its accessibility tree. It extracts each tab’s label, bounds and selection state.
2. **Choose.** [Qwen3.5](App/Qwen.swift) runs locally via llama.cpp and returns a tab ID. [Swift](Live/TabNavigation.swift) checks that the ID matches the one tab named in the request.
3. **Tap.** The driver rechecks the app and button bounds, then sends a tap through XCTest. The model never supplies tap coordinates.
4. **Verify.** Two fresh snapshots must show Stopwatch selected. If nothing changed, the agent can retry once. With the optional vision projector, it first reviews a crop of the tab bar.

## Caveats

- Cross-app control requires a developer-signed build and undocumented iOS interfaces. iOS can suspend the app mid-task.
- Only [specific workflows](Live/README.md) are supported. Layout changes can break them, and the screen can change between verification and input.
- Apple Maps and ride providers receive route details. Web searches go to Exa.

[Setup](scripts/README.md) · [Models](MODELS.md) · [Live ride comparison](RESULTS.md#repeated-live-comparisons-with-qwen35-4b) · [Benchmarks](Sim/README.md)
