# Setup and scripts

Run the commands below from the repository root. Each script runs under `zsh`.

## Try it on a Mac

Open the saved [simulation report](../Sim/report.html) locally to step through model decisions without a phone or model download. The [QuoteLab demo](../QuoteLab/README.md) compares fictional fares using Swift.

```sh
open Sim/report.html
swift run --package-path QuoteLab compare-demo
swift test --package-path QuoteLab
python3 -B -m unittest discover -s Sim
```

## Build for iPhone

The project targets iOS 27 and was tested with Xcode 27.3. Open [ios-use.xcodeproj](../ios-use.xcodeproj) and select the shared **ios-use** scheme. The simulator supports logic and UI tests. Qwen and cross-app automation require a physical phone.

1. In Xcode, select your signing team and set unique bundle identifiers for the app and test targets. The original identifiers use the CaliperLab name to preserve existing installations.
2. Set `IOS_USE_BUNDLE_ID` to the app target’s bundle identifier if you changed it. Pair your phone with Xcode, enable Developer Mode and unlock it.
3. Find the device ID and replace `DEVICE_ID` below. The installer builds the app, installs it and copies a list of visible app names and bundle identifiers to its local storage.

```sh
export IOS_USE_BUNDLE_ID=com.example.iosuse
xcrun devicectl list devices
zsh scripts/install-ios.zsh DEVICE_ID
```

The first device build downloads and verifies the pinned llama.cpp framework. For an Xcode build, run `zsh scripts/prepare-runtime.zsh` first. If you regenerate the project with `xcodegen generate`, make your signing changes in [project.yml](../project.yml) so they persist.

After installing directly from Xcode or changing the apps on the phone, run `zsh scripts/install-ios.zsh DEVICE_ID --index-only`. Try **Which tabs are visible in Clock?** Only approve an automation prompt for a request you just started. See the [phone guide](../Live/README.md) for permissions and limitations.

## Command reference

Prefix each command with `zsh scripts/`. Keep the same `IOS_USE_BUNDLE_ID` for all phone commands. See [model setup](../MODELS.md) for the exact weights and storage requirements.

| Command | Purpose |
| --- | --- |
| `check-toolchain.zsh` | Check Xcode, the iOS SDK and XCUIAutomation imports. |
| `prepare-runtime.zsh` | Download and verify the pinned llama.cpp build. |
| `build-ios.zsh` | Build the Debug app for a physical iPhone. |
| `install-ios.zsh DEVICE_ID [--index-only]` | Install and refresh the app index, or refresh only. |
| `stage-qwen.zsh DEVICE_ID [vl\|q35] [BYTE_COUNT]` | Copy a local language model or resume a transfer. |
| `stage-vision.zsh DEVICE_ID [BYTE_COUNT]` | Copy the optional Qwen3.5 vision projector. |
| `check-qwen.zsh` | Check the native Qwen3-VL adapter on the Mac. |
| `check-vision.zsh [cpu\|metal]` | Test the vision adapter with synthetic images. |
| `benchmark-chat.zsh vl q35` | Run the native chat benchmark on the Mac. |
| `benchmark-phone.zsh DEVICE_ID q35` | Restart the Debug app and copy the benchmark report. Use `vl` for Qwen3-VL. |
| `check-navigation.zsh` | Test the native screen and input checks and Swift planning on the Mac. |
| `check-clock.zsh` | Run thirteen fictional scenarios including ferry, train, gallery and cross-app reads through native permission checks, then verify a simulated Clock countdown. Report scripted decisions, simulated gestures, recoveries, unsafe dispatches, approvals, extra prompts and elapsed time. |
| `check-general.zsh` | Run the frozen fictional navigation scenarios and negative checks. |
| `check-intents.zsh` | Print plans for sample requests. |
| `check-building.zsh` | Query Apple Maps for a public pickup landmark. |
| `check-planner.zsh [QUESTION]` | Run a [fictional planner](../PlannerLab/README.md) example. |
| `evaluate-planner.zsh` | Evaluate the planner in two menu orders. |
| `evaluate-live.zsh [--q35]` | Test routing and navigation on synthetic inputs. |
| `evaluate-objectives.zsh` | Run multi-step Qwen3.5 checks with simulated tools. |
| `replay.zsh --validate` | Validate [single-decision fixtures](../Replay/README.md). |
| `sim.zsh audit` | Audit the [multi-step simulation](../Sim/README.md). |
| `check-report.zsh /path/to/checks.json` | Review a local test history export. |

## Historical Calculator diagnostics

Keep Calculator input paused pending a supervised investigation of the [wrong operator](../RESULTS.md#restart-and-diagnosis). The report checker reads up to 12 attempts from a snapshot, including interrupted and mixed-network attempts. It calculates timings for successful fresh cellular attempts only. Use the latest export to avoid double counting.

For a restart check, disconnect USB and turn off Wi-Fi before rebooting. After unlocking, try a read-only request and record the result before reconnecting. Restore Wi-Fi and check the developer services without requesting a new mount.

```sh
xcrun devicectl device info ddiServices --device "<paired phone>" --no-auto-mount-ddis
```

This command reports the state after reconnecting. Only the earlier disconnected run tests restart recovery.
