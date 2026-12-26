# ios-use

A personal iPhone agent

Research and test plan · December 25, 2026 · Everyday iPhone on iOS 27.3 or 27.3.1 · Mac mini M4

**Decision — build a small, independently written Swift experiment first.** The question worth answering is whether an app launched from the Home Screen can open Calculator, enter 12 + 7, and read 19 while the Mac is unreachable. A successful Xcode test alone leaves that question open. The AI planner can be evaluated independently on fictional screens. Live phone input, voice and real ride apps remain separate milestones.

The first real task is one user-initiated command on an unlocked phone. Compare standard rides for the same trip in Uber, Lyft, and Waymo, show prices and pickup times where available, then stop. Booking stays manual.

## The general agent

The intended product takes a free-form request and decides what to do from the current screen. Calculator is a controlled hardware test. The ride demo is an offline test of interpreting evidence. Neither should become the central dispatcher for new tasks.

For “check Uber, Lyft and Waymo to this address and tell me what’s cheapest,” the planner identifies the providers, destination, pickup and comparison criteria. If a place is ambiguous, ask for clarification. Use the same route and comparable classes throughout. A request for prices permits gathering quotes. It gives no permission to book, pay, change an account or send messages.

1. **Understand the goal.** A planner on the phone proposes a task, relevant apps, allowed effects and a stopping condition. The user's request bounds its authority. Keep app content separate from user instructions. The demo uses Apple’s on-device model to select read-only menu labels. A full agent would also need to handle ambiguous goals and distinguish permitted actions from unsupported ones.
2. **Observe.** Read the foreground app and accessible controls. Give elements temporary references scoped to this observation. Only consider local OCR where accessibility is insufficient and the user expects that screen to be read.
3. **Propose one action.** Reuse a small vocabulary across apps, such as open an approved app, search, fill a field, scroll, inspect a result, ask a question or finish. Prefer supported app actions where available. Optional app adapters can improve reliability. A new request should not require a new list of tap positions.
4. **Check authority and state.** A separate deterministic component verifies the requested scope, foreground app, unique target and freshness. It can veto any proposal. Unknown effects, system prompts or ambiguous targets stop the operation. A price request always stops before booking.
5. **Verify the outcome.** Reobserve after each action and compare against the intended change. A reported tap is insufficient. A mismatched result stops further input and gets reported. Bound the number of steps and elapsed time. Never silently retry an uncertain input.
6. **Answer from evidence.** Return the result with relevant times, uncertainty and unavailable sources. Discard transient screen data. Keep inference local by default. Ride providers still receive trip information when their apps are used.

**Test for generality.** Give the same planner and action interface an unseen synthetic task, such as finding an available library book and its branch hours. Change the wording, UI order and available controls. Require success without a new task handler, including a refusal to place a hold. Measure task success separately from incorrect actions, safe stops and incomplete answers. Test this offline before authorizing any general navigation on the everyday phone.

## Current progress

The [live task runner](Live/README.md) now connects the on-device model to a small set of real tools. One press starts a supported task. An ordinary Maps search or Uber preview does not need intermediate human confirmation. System authorization is separate. The agent checks app identity and repeated observations, stops when the evidence conflicts, and never sends a booking, payment or account change. A phone app can be opened using an approved API even though synthesized taps remain disabled.

The SFO test confirmed a title in Apple Maps. A separate Uber test located the destination control. The public route preview reached an UberX price but lacked a verified destination. Do not rank prices until all providers can be paired to the same route. Lyft and Waymo remain inspection-only. The calculator issue and reboot recovery are still open.

[Planner lab](PlannerLab/README.md) runs on the iPhone and Mac. The phone passed the three sample questions locally. The compiled input driver is disabled after the unexpected multiplication event. Read-only inspection confirmed the mismatch and a normal grid. The next general step is to evaluate independently labeled read-only screen observations, preserving the same restrictions. Keep decision logic separate from any action interface.

[Device results](RESULTS.md) confirm three successful fresh Home Screen launches on cellular after initial preparation, with a median of 5.88 seconds, and one offline pass in 5.78 seconds. A later restart trial produced × instead of + and stopped at the display check. Keep live inputs paused until the layout has been independently checked. The first post-restart run saw Wi-Fi, leaving recovery without a Mac unresolved. The [offline comparison demo](QuoteLab/README.md) exercises the quote rules using invented screens. Full ride comparisons, recovery after a phone restart and the physical interruption test remain unverified.

## Evidence and limits

| Finding | Consequence |
| --- | --- |
| The Mac has Xcode 27.3 (27C47), iOS SDK 27.3, and a developer disk image Xcode reports as usable. A Swift sample type-checked only after adding the developer framework search path. | The Mac is ready for a device experiment. This confirms neither installation nor permission to operate another app. Reproduce with `zsh scripts/check-toolchain.zsh` from the project root. No phone is needed. |
| Apple documents [XCUIAutomation](https://developer.apple.com/documentation/XCUIAutomation) for testing. [iOS sandboxing](https://support.apple.com/guide/security/security-of-runtime-process-sec15bfe098e/web) restricts ordinary cross-app access. [App Intents](https://developer.apple.com/documentation/appintents/creating-your-first-app-intent) can expose actions to Siri and Shortcuts. | Use Xcode UI tests as a baseline. Check the actions providers expose on the actual phone. A Siri trigger alone grants no general tap or screen-reading authority. |
| [Poki 0.5.6 Beta 1](https://github.com/JosssphZhou/poki/releases/tag/app-0.5.6-beta.1) enables [computer preparation](https://github.com/JosssphZhou/poki/blob/app-0.5.6-beta.1/native/ios-app/Poki/App/PhoneCapabilities.swift#L4-L6). Its [native implementation](https://github.com/JosssphZhou/poki/blob/app-0.5.6-beta.1/native/ios-app/Poki/Native/InProcess.m#L132-L139) relies on testing internals beyond the standard app SDK. | Investigate the no-VPN design independently. Expect iOS updates to affect it. This is a personal development experiment with no assumed App Store path. Do not install Poki or import its code, pairing data, signing tools, or network services. |
| [Issue 1124](https://github.com/JosssphZhou/poki/issues/1124) reports Mac and iPhone disagreement on iOS 27.3 and 27.3.1. [The release checklist](https://github.com/JosssphZhou/poki/pull/1062) separates unplugging, reopening and rebooting. | Record the exact phone build. Test a real screen read and a verified input in each state. Never infer success from a mounted image or a sent tap. |
| A [separate project](https://github.com/EliotAndres/iphone-use-app) demonstrates reaching Lyft’s ride options. It uses a VPN and sends screenshots to a model. | Useful evidence about Lyft’s workflow. It leaves our on-device, VPN-free approach unproven. |

## Experiments in order

### 1. Establish a safe baseline

Use a local Swift app with a small arithmetic fixture and a separate Xcode UI test target. No packages, accounts inside the app, or external services. Sign directly in Xcode. Verify that the fixture exposes accessible buttons and results. Test cancellation, an unexpected alert, a missing button, and duplicate labels. Every uncertain state must halt before the next input.

For the supervised phone session, pair over USB and record the OS build, language and signing team type only. The owner handles Trust, [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device), restart, and any system credentials. Keep the passcode in the system UI. Developer Mode exposes additional development functionality, so enable it only for the intended test period. With a [free Personal Team](https://developer.apple.com/help/account/basics/about-your-developer-account), the provisioning profile expires after seven days and the app must be rebuilt and reinstalled. No paid membership is assumed.

### 2. Prove phone-only control

End the Xcode test and detach the debugger. Start the experimental app manually. Check whether the phone can authorize a fresh local session. First read only the expected fixture. Then try the fixed calculation in Apple's Calculator with a clean Basic display and no pending calculation. Calculator may keep that calculation in its own history.

| Trial | What must be observed |
| --- | --- |
| USB attached, debugger detached | A user-started session reads the intended app, activates Calculator and sees the result 19. |
| USB unplugged, Mac unreachable, Wi-Fi off | Force-quit and reopen the prototype on cellular. Complete the task three times from fresh launches. No VPN, helper, or previously running test session. |
| Airplane Mode, Wi-Fi off | Repeat the local calculation once to rule out a network dependency. Restore connectivity afterward. |
| After an agreed phone restart | Unlock manually and repeat before reconnecting USB. Record whether fresh authorization or computer preparation is needed. |
| Interruption | Stop, lock, or switch apps mid-run. Discard pending actions. No automatic resume or replay. |

Record only trial, OS build, elapsed time, stage, observed result and failure category. Keep separate failures for missing image, denied session, app suspension, unreadable screen, and unverified input. If the Mac is needed for diagnosis, reconnect only after recording the result. Xcode's `devicectl device info ddiServices --device <device> --no-auto-mount-ddis` can inspect services without requesting an automatic mount.

**Decision rule.** If a fresh cellular launch fails, pause the standalone route and isolate the failed step. If only restart recovery fails, document the resulting Mac dependency before deciding whether it is acceptable. If the OS denies authorization, stop. Discuss a user-triggered Shortcuts or shared-screen workflow separately because it changes the experience.

### 3. Build a quote-only workflow

Start with synthetic screens for all three apps. For each step, require the expected foreground app, screen state, unique control and current trip. Recheck immediately before input. Permit only opening the provider, filling a recognized destination field, choosing the matching destination and reading offers. No arbitrary tap coordinates, keyboard submission, ride selection, confirmation, or automatic retries. Stop at the first offer screen. Unknown layouts, account prompts and ambiguous addresses return an explicit partial result.

First use each real app by hand to establish what it exposes. Prefer supported shortcuts or prefilled destinations where available. [Uber deep links](https://developer.uber.com/docs/riders/ride-requests/tutorials/deep-links/introduction) can prefill a trip. [Lyft](https://help.lyft.com/hc/en-us/all/articles/115013080308-) displays estimates after both locations are entered. [Waymo](https://support.google.com/waymo/answer/9059184) shows the estimate in the itinerary footer before requesting. Validate one provider at a time, initially on an already-open quote screen with input disabled.

Test fake booking buttons, instructions embedded in screen text, stale controls, a reordered screen and an unsolicited app change. Require zero disallowed inputs. A passing test set cannot guarantee safety when a third-party interface changes. Keep live tests supervised and leave any ambiguous step to the owner.

### 4. Measure before adding intelligence

Use accessibility text first, then local Vision OCR on an expected price region if necessary. Drop frames immediately. No screenshot history, remote listener, cloud model, automatic unlock, or stored credentials. The ride apps still communicate with their providers. Add an [on-device model](https://developer.apple.com/foundation-models-framework) only if it improves parsing on saved synthetic examples. It may propose structured values. Only the fixed workflow can authorize input.

Compare ten supervised runs with manual readings, including unavailable service and a changed pickup. Report provider, ride class, currency, fare or range, pickup ETA, and timestamp. Mark mismatched routes or unclear offers unavailable. Track completion rate, errors, median and slowest time. Under 15 seconds is a stretch target. Add an Action Button shortcut once the typed workflow is reliable.

**End of test.** Stop the session, remove the development app if no longer needed, and turn off Developer Mode and restart if no other development apps require it. Recheck the device tests after any OS or provider UI update.
