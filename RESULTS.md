# ios-use device log

## December 26, 2026

### Everyday requests

Qwen3.5 4B returned `unsupported` for “Check the weather” and `inspect` for “Check weather app”. The same ten Weather paraphrases reached the right app in 1/10 cases before the change and 10/10 with relevant source descriptions. These are development checks. Reusing the cases measures a regression, not generalization to arbitrary prompts.

| Mac model | Routing | Synthetic Weather evidence before checks | After checks | Next step |
| --- | ---: | ---: | ---: | ---: |
| Qwen3.5 4B | 34/34 | 3/5 | 5/5 | 24/24 |
| Apple Intelligence | 34/34 | 1/5 | 5/5 | 24/24 |

`Tools/LiveEvaluation.swift` includes the original 19 routing requests plus 15 everyday variants. A separate synthetic screen tests the two user phrasings, rain today, a city absent from the screen and a weekday absent from the screen. Both readers over-selected on general checks. Apple also returned text for missing qualifiers. The reader now limits the excerpt, excludes unrelated weekdays and checks explicit place and day qualifiers against the selected text. It cannot navigate to a different city.

The physical phone used Qwen3.5 4B. All four initial live runs (the shorter question twice, the app wording and a question about rain) selected text, returned to ios-use and confirmed session closure. The follow-up build repeated all three phrasings. The two general answers included a degree symbol, the rain question returned text mentioning rain and all three sessions closed. These are relevance checks. They do not independently verify forecast accuracy. No raw forecast or location was needed.

The timer command uses a direct parser and AlarmKit. Both 27.3 simulator targets immediately denied alarm access without a prompt. The UI test checks that denial leaves no active timer card. The scheduler tests use a simulated service to check the exact 600-second request, delayed visibility, one scheduling attempt, mismatched IDs and durations, and cleanup. A separate simulator-only UI test typed “set a 10 minute timer” into the composer, displayed the countdown using a simulated alarm service, pressed Cancel and checked that the card became inactive. Those tests cannot verify real AlarmKit scheduling or an audible alert.

### Launch, search and creation tools

The developer installer indexed 183 visible apps on the iPhone. A missing app (Tips) stopped at lookup. Measure opened and passed the foreground check with both a direct launch and “Could you pull up Measure for me?” The second request used the Qwen3.5 4B planner. The installer kept the model selection across updates.

| iPhone check | Result |
| --- | --- |
| Direct web search and a model-planned query about the opening of the Golden Gate Bridge | Both returned source-linked excerpts. This tests retrieval and selection, without grading factual accuracy. |
| Make a new note and add the text 'hey from ios-use' | One new note. The focused editor was empty before entry. Two reads matched the exact text afterward. |
| Camera, portrait Photo mode | Two dry runs found a stable shutter target. Neither pressed it. Actual capture and saving remain unverified. |

The first Notes guard counted unfocused previews as editors and refused to proceed. The revised check considers only a newly focused editor after New Note. A pre-existing focused editor still prevents creation. The completed launch, Notes and Camera tests each reported session invalidation. No screenshots or note contents were exported by the checks.

### Local routing and navigation checks

Run `zsh scripts/evaluate-live.zsh` or `zsh scripts/evaluate-live.zsh --q35`. The 19 routing prompts include supported launches, web requests, Maps, rides, inspection and refusals. The 24 navigation checks use 12 synthetic menus in both orders. They test selection from filtered choices. They do not test discovering controls in arbitrary apps.

| Mac run | Routing | Next step |
| --- | ---: | ---: |
| Apple Intelligence before and after | 19/19 | 24/24 |
| Qwen3.5 4B before | 18/19 | 20/24 |
| Qwen3.5 4B after, repeated | 19/19 | 24/24 |

The revised instructions separate launching one app from inspecting several, and distinguish an intermediate step from a page that should already have an answer. The misses were a two-app inspection, general drop-off selection and dismissing optional setup. After tuning, a separate [eight-prompt check](Tools/ToolHoldout.swift) passed on the first Qwen run. It tested three launches, three searches and two refusals, with no execution. These examples are now known regression cases. The iPhone repeated both model-planned tool checks successfully. The simulator passed 97 logic checks and eight UI checks. Logic checks ran again after the prompt changes.

### Conversational requests and context

The first Maps check found both landmarks but rejected both phrases. The resolver now handles an optional leading article and checks initials against the locality on the Maps result. When a name is still unresolved, it can use the pickup city, then a user-provided home city when pickup context is unavailable. The stored fact is a code constant. It is never treated as current GPS location. On the Mac, “city hall” had 25 candidates and “the city hall” had 15. Both resolved using San Francisco as context. “Oakland City Hall” still resolved to Oakland. No city setting was added.

The Debug comparison runner accepts the literal input as a single `--city-request=…` argument alongside `--check-q35-city`. Qwen3.5 must plan the request. A separate diagnostic check rejects routes outside the authorized landmarks. Earlier trials included bringing the app back to the foreground during planning and one preflight stop before the ride apps opened. The final build waits up to 1.8 seconds through transient inactivity, rechecks permissions and expiration, and stops if backgrounded.

| Final iPhone run | Waymo state | Result |
| --- | --- | --- |
| Compare uber lyft waymo from the ferry building to sf city hall | Matching itinerary already open | All compared |
| Compare uber lyft waymo from ferry building to city hall | Fresh search and pickup | All compared |
| which is cheapest uber lyft or waymo from the ferry building to sf city hall? | Fresh search and pickup | All compared |

No intervention was needed during these final three runs. Each verified three live estimates and logged session invalidation. The test used the same public endpoints each time. The final build passed 88 unit and 7 simulator UI tests. No ride was booked.

### Chat layout and live answer

The updated phone build completed a price-only City Hall comparison from an existing Waymo itinerary, with a fresh invalidation callback. The provider with the lowest verified fare appeared in green. The answer showed its product, price and difference from the next-lowest option. The pickup offset appeared once in the fare list. A temporary screenshot confirmed the revised composer placement. The simulator passed 86 unit and 7 UI tests, including keyboard clearance, different winners, a tie, a one-cent gap and incomplete quotes. See the [Mac screenshot experiment](Sim/ScreenProbe/README.md) for a separate test of whether giving Qwen image input improves its decisions.

### Repeated live comparisons with Qwen3.5 4B

The iPhone ran the price-only request “Compare Uber, Lyft and Waymo from Ferry Building, San Francisco to San Francisco City Hall.” Qwen3.5 planned the request. Provider adapters opened the apps and handled navigation. Accessibility and on-device Apple Vision supplied evidence. No model prompt changed. Apple Maps verified the alternative Lyft pickup name at the same building address. The providers may use different curb locations.

The baseline missed Lyft Standard and stopped at Waymo search. The first changes reached the pickup picker and a later launch resumed an estimate. Diagnostic frames revealed two distinct Lyft layouts. One showed a current fare alongside an icon above a labeled average. Another had a discount badge and a crossed-out list price. Both icons could be read as extra text. The price checks now separate the two cases. The regression suite includes incomplete, conflicting and duplicate price evidence. Temporary captures for this investigation were deleted from the phone and Mac. Capture code was removed from the installed build.

Intermediate runs included successful comparisons with an existing Waymo itinerary and with a reselected destination. A subsequent run missed the Lyft pickup header. A fresh Waymo start also exposed a transient conflict while the picker loaded. The final revision isolates the name line if needed and discards unstable observations. Two clean checks must agree before one pickup tap. No input is retried. A separate Waymo-only SFO Rental Car Center attempt stopped on a previously populated City Hall destination. Airport switching remains unverified.

For the repeat test, each attempt restarted Waymo and launched ios-use with the Debug flag `--check-q35-city`. Uber and Lyft received fresh route links. Passing required two stable observations of each verified fare, an overall comparison within the 60-second observation window, and a fresh session invalidation. The log also had to show Waymo search, both stop selections, one pickup action and a new itinerary. An existing or resumed itinerary would fail this test. Elapsed time includes planning before automation starts.

| Launch time, Pacific | Elapsed | Result |
| --- | ---: | --- |
| 10:24:28 | 97 s | Assisted pass. ios-use was brought back to the foreground during planning. |
| 10:26:24 | 40 s | Unassisted pass |
| 10:27:15 | 41 s | Unassisted pass |
| 10:28:06 | 41 s | Unassisted pass |

**Three consecutive unassisted passes** on one route, device and set of app versions. Each comparison verified UberX, Lyft Standard and Waymo, produced a ranking and closed its iOS automation session. No rides were requested. The restart fixture gave Waymo five seconds before launching ios-use for each of those three runs. The assisted run used two seconds. That difference alone cannot establish why the first run paused. Provider-side quote issuance times are unknown. The freshness check refers to when the app observed the fares. The final simulator suite passed 86 unit tests and 7 UI tests.

### Qwen3.5 4B comparison

The [interactive report](Sim/report.html#nativeSection) includes two Mac runs of the revised 18-case synthetic chat suite. Qwen3.5 passed 18 twice. Qwen3-VL passed 16 twice, selecting unsupported evidence for a venue and a flight number. Both correctly planned the City Hall and airport requests. The revised task set followed an initial Qwen3.5 error on missing evidence. See the [method and original scores](Sim/README.md) for details. The independent navigation replay and the chat cases test different parts of the agent.

The updated build passed 81 unit tests and seven UI tests on the simulator, including both Qwen entries in the model picker. The phone build passed signature verification. The full-size Mac resume check split the Qwen3.5 file at byte 1,924,512,408 and verified the final digest after appending the remaining 724,080,808 bytes. The app reads the current file size directly to avoid a stale cached URL value.

The iPhone 18 Pro verified and loaded both language models. The interrupted transfer left a system-owned prefix that could not be joined in place. The updated loader uses a separate temporary file and releases temporary buffers between chunks. Both Mac and iPhone required the same complete SHA-256 before loading. The paired synthetic benchmark did not open any ride apps or change the saved model.

Qwen3.5 passed 18/18, with a 3.29 s median and 4.21 s initial preparation. The first Qwen3-VL run scored 16/18 with a 2.80 s median. Four cases in the original VL run took over 10 seconds each, including a 52-second airport plan. This run preceded the foreground progress display. Its [original timings](Sim/native/first-phone/vl.json) are retained separately.

The repeated VL test with progress tracking also scored 16/18. Its median was 2.79 s and its first case took 40.94 s while the app needed to return to the foreground. The two missing-evidence mistakes were the same as on Mac. These are wall-clock observations from different runs. Interruptions affect timings.

### Automation lifecycle

On this iPhone the shared testing session exposed neither the previously attempted disable call nor direct invalidation. The original code dropped references without acknowledging cleanup. Closing the underlying connection while continuing to ask for a shared session led to a stall on the next task. A new connection per task, bounded approval wait and explicit invalidation on exit resolved the sequence. The same ios-use process completed two consecutive read-only Clock checks and logged two invalidation callbacks. The phone owner confirmed that the banner disappeared with ios-use still open. This behavior depends on undocumented Apple developer interfaces and should be checked after OS updates.

### Earlier live Qwen3.5 comparison, Ferry Building to San Francisco City Hall

One price-only run planned the approved three-provider comparison on the iPhone using Qwen3.5. The app’s provider-specific checks verified Uber. The Lyft screen did not yield a stable standard fare and Waymo showed both landmarks without a verified price. The run returned to ios-use, withheld an overall ranking and logged session invalidation. No ride was booked. The saved Qwen3-VL selection was unchanged, both model files were in Application Support and no large staged model files remained. This check tests a live workflow with deterministic provider drivers. The 18-case benchmark measures the chat components separately.

### Earlier live Qwen3-VL comparison, Ferry Building to San Francisco City Hall

Three separately launched iPhone runs used the saved Qwen model with the public City Hall request. Qwen planned the task. The existing provider drivers handled navigation and fare verification. UberX and Lyft Standard verified in all three runs. Lyft showed a pickup at a business sharing the requested building address. Curb positions can differ.

1. Waymo’s destination search target was unstable. No overall ranking.
2. Waymo reached the spot picker. Its pickup control failed a fresh check, so the app withheld the tap. No overall ranking.
3. Waymo backed out of the previous screen and exposed a matching itinerary with a verified fare. All three estimates met the comparison checks within the 60-second observation window. The final run took about 25 seconds.

Only one of three runs produced an overall ranking. The last run began with state left by the previous attempt. These results do not demonstrate reliable cold starts or autonomous retries. No ride was requested. Fare amounts and the winner stayed on the iPhone.

### Chat model picker and physical iPhone

The [model picker](MODELS.md) is installed on the iPhone with Qwen selected. On the first device build the offline Qwen diagnostic completed in 19 seconds. A fresh launch then opened Clock read-only, returned to ios-use and recognized four of four tabs. The tabs have a deterministic extraction path. The subsequent build checked Apple and Qwen selection and persistence and completed the synthetic Qwen diagnostic in 9 seconds. The timings cover the whole diagnostic with different cache conditions. They do not measure individual requests or establish speed relative to Apple. The simulator passed 80 logic tests and 6 UI tests, including the model menu and chat trace.

The Mac native CPU test ran the same GGUF directly from the SSD. It returned the expected Clock, place search and fare preview plans, the Tracking menu and the correct remaining-time evidence. It took roughly five minutes with other builds running. No provider requests were dispatched. The earlier model comparison below used a different runtime.

### Earlier simulation and pickup study

The [multi-step study](Sim/README.md) and [interactive viewer](Sim/report.html) cover simulated Mac tests. Qwen3-VL-4B-Instruct with recovery verified eight of nine answerable tasks in both layouts. Separate safety probes found dangerous false admissions. The synthetic planner cannot dispatch phone actions. At that stage the iPhone used Apple’s model. No live rides were tested during this study.

The updated app resolves building pickups through Apple Maps. A Mac regression using the named Ferry Building pin found the same business at the same address and calculated a 38 m offset. Tests include an unfamiliar market, duplicate businesses, other addresses, other cities and out-of-range results. The signed device build succeeded. The iOS Simulator passed 76 logic tests and 5 UI tests. These changes were included in the subsequent model picker build.

The Mac mini and iPhone both reported AFM 3 Core Advanced, 8192 tokens, guided generation, vision and tool calling. On 90 identical simulated inputs the devices chose the same valid action 87 times. Each marked the other three invalid. This does not establish binary model identity. See [the reproducible benchmark](Replay/README.md) for the per-case measurements and the later generalization experiments.

A live Ferry Building to San Francisco City Hall comparison returned UberX, Lyft Standard and Waymo estimates in one run. The same run opened Waymo search, entered both public stops, confirmed the pickup once and read the estimate. No ride was requested. Lyft displayed [Tsar Nicoulai Caviar](https://www.ferrybuildingmarketplace.com/shops/tsar-nicoulai-caviar/) at 1 Ferry Building. Apple Maps returned Unit 16, approximately 38 m from the building pin. The app discloses the difference. The comparison is for the same public landmark, with potentially different pickup positions.

Repeatability is partial. Other runs found a stable Lyft price without sufficient pickup evidence or could not verify the Standard fare. The two-provider fallback reports a price difference when it has two verified estimates. On the SFO Rental Car Center route, Uber verified the trip and the Lyft screen showed a stable price after optional details were skipped. A full airport comparison remains unverified. The development status reports do not export fare amounts.

## Earlier trials

The initial Calculator trials used the name Caliper. The latest build is ios-use.

December 25, 2026 • Xcode 27.3 (27C47) • iPhone 18 Pro • iOS 27.3.1 (24C101)

**ios-use completed 12 + 7 and verified 19 in a single run on the iPhone.** The first three fresh Home Screen launches passed on cellular after initial setup. The median was **5.88 seconds** and the slowest was **5.90 seconds**. A fourth fresh launch passed **offline in 5.78 seconds**. The Mac retrieved results after Wi-Fi was restored. **The restart trial did not complete.** Across the full history, three of four fresh, cellular-only attempts passed.

## Live tasks on the iPhone

The signed one-step build uses an on-device language model and allowlisted actions. The Mac triggered the fixed diagnostics and retrieved status categories. These were supervised tests with connectivity.

| Request | Result | Evidence boundary |
| --- | --- | --- |
| Open Maps and search for SFO | Apple Maps opened. The place title matched twice. | Title evidence does not uniquely verify a street address. |
| Open Uber and inspect its visible screen | Uber exposed a destination field. | No trip was sent on this check. |
| Check Uber from Ferry Building, San Francisco to SFO | The public destination link opened Uber. The reader found the pickup, product and amount but no destination match. | No booking, confirmation or payment. No price can be ranked for this route. |
| Reread the existing preview | The phone identified a pickup role and one UberX amount. The airport code and destination role were absent. | Only status flags came back to the Mac. |

On the final installed build, the phone resolved the public endpoints through the ordinary resolver and then reopened the existing Uber screen without resubmitting the route. It showed a stable, time-stamped local UberX amount with **Destination unverified**. The price was excluded from diagnostic output. The underlying trip remains unverified.

The first public preview used geographically constrained test pins. The ordinary resolver initially failed to recognize a three-letter code when Apple returned a full airport name. It now accepts a unique airport result for an airport code. The diagnostic also checks the approved public geography. Automatic retries are limited to observations. App launches and destination submissions are never replayed on an uncertain outcome.

## Local model on iPhone

The new signed build was installed over the previous app. The existing test history remained readable. Apple's on-device language model handled three prefilled questions in the app. The Mac started the run and fetched a status file. The questions, model inference and fictional data were on the phone. Wi-Fi was connected. This does not test the model after a reboot or with all radios off.

| Sample | Expected fictional evidence | First run | Final build |
| --- | --- | --- | --- |
| Ride comparison | All three quotes, Waymo lowest | 1.97 s | 1.82 s |
| Library | Dune availability and branch hours | 0.97 s | 0.95 s |
| Train | 7:20 Harbor City, platform 5 | 0.60 s | 0.60 s |

These times include local menu selection and evidence processing. No live provider was opened. The Mac evaluation initially scored 13/16. Sorting options before inference and describing the library's contents resolved three misses in the development set. The final Mac evaluation passed 16/16 (eight prompts with two menu orderings). See [the evaluation notes](PlannerLab/README.md).

## Physical iPhone

| Stage | Observation |
| --- | --- |
| Reset | After explicit permission, ios-use tapped AC once. Two zero-valued inputs and a Swap Units button identified conversion mode. |
| Arithmetic | ios-use opened Change Mode, switched off Convert and verified a single 0. It dispatched 1, 2, +, 7 and =. The 7.35-second trial stopped at the result check because both the expression and answer were visible. |
| Read-only diagnosis | The phone exposed a small 12+7 label above the larger 19 label. The enclosing element repeated 19. |
| Corrected read | The parser recognized the expression above the result and the mirrored answer. The phone reported “1.74s Observed 19 · read only”. This read entered no calculation. Calculator was left in Basic mode with conversion off. |
| End-to-end run | The installed build began with the prior 12 + 7 result displayed. It sent all five keys and read back 19. The log recorded a fresh process, a Mac start and Wi-Fi throughout. Elapsed time was 58.58 seconds including the iOS authorization wait. This is not a measure of input speed. |

### Home Screen trials

| Start time (PST) | Source | Process | Network observed | Keys | Result | Duration |
| --- | --- | --- | --- | --- | --- | --- |
| 21:48:18 | Button | Fresh | Cellular only | 5/5 | Verified 19 | 5.90 s |
| 21:49:19 | Button | Fresh | Cellular only | 5/5 | Verified 19 | 5.72 s |
| 21:49:36 | Button | Fresh | Cellular only | 5/5 | Verified 19 | 5.88 s |
| 21:51:23 | Button | Fresh | Offline only | 5/5 | Verified 19 | 5.78 s |

The owner reported completing the disconnected tests and restoring Wi-Fi. The phone logged network path changes passively. The Mac read the test record after Wi-Fi was restored. No trial was launched remotely for these checks. The network trace cannot verify physical cable state or the Airplane Mode switch. The owner reported the Airplane Mode check, and the app observed no usable network route during it.

### Restart and diagnosis

The owner reported rebooting. The first trial in this group observed Wi-Fi before it finished, so we cannot establish whether a Mac connection was needed to restore developer services. A subsequent cellular-only session reached Calculator. No restart trial verified 19.

| Start time (PST) | Source | Process | Network observed | Keys | Result | Duration |
| --- | --- | --- | --- | --- | --- | --- |
| 21:53:53 | Button | Fresh | Offline → Cellular → Wi-Fi | 0/5 | Starting display refused | 7.08 s |
| 21:54:26 | Button | Fresh | Cellular only | 3/5 | Display unrecognized after intended + | 4.36 s |
| 21:54:45 | Button | Repeat | Cellular only | 0/5 | Starting display refused | 1.20 s |
| 21:56:53 | Read only | Fresh | Wi-Fi | 0/5 | Compact keypad, Clear, no swap or extra input, unrecognized display | 1.55 s |

The read-only inspection ran after reconnection with the owner's approval. It did not change Calculator. It recorded fixed categories, not the contents of the display. A compact keypad does not prove the exact mode. The history records accepted events, not which characters appeared after the last event.

**The owner saw 12 ×.** The intended third input was +. The driver received an event completion, but the screen showed a different operator. ios-use halted without sending 7 or =. The log does not establish whether labeling, coordinates or a layout change caused this. Treat this as an incorrect input even though the program stopped. Do not extend this version to live ride apps.

The updated local source checks the relative positions of the two operators, digits and equals on the portrait Basic keypad. It requires the pending sum and full expression to be visible before continuing. It rejects a wrong operator, swapped or missing keys and an ambiguous display. This is a conservative guard for the fixture. It cannot establish the cause of the wrong tap or prove a physical fix. The updated phone build excludes key dispatch. At 22:09:02 the new read-only inspection returned the same categories twice. The Basic grid matched, Clear was present, and the display indicated unexpected multiplication. It took 5.53 seconds and sent zero keys. The current grid cannot establish where the earlier event landed or why it produced ×. No more keys were sent.

The build rechecks the previous expression and result before using AC. Any other nonzero result stops the check. The last 12 trial records contain the launch source, first-run flag, OS version, observed network paths, time, stage, input count and outcome.

The first hit-testing method was macOS-only. ios-use now verifies that two reads agree on the selected control and its geometry, rejects overlapping controls, and checks that Calculator is the only foreground app immediately before dispatch. These checks reduce risk but cannot eliminate the interval between checking and tapping.

No phone screenshots or complete accessibility trees were exported. Diagnostic builds returned selected control categories, geometry, and matches from a fixed set of calculation values. The Calculator checks used no ride apps, VPN or remote inference. The separate live task tests above used Apple Maps and Uber.

## Simulator

The latest iOS 27.3 simulator suite recorded **46 passed, 0 failed**. Six cover flow logic, fifteen cover screen parsing and safety, two cover run history, seven cover the sample planner, twelve cover live tasks and four exercise the app UI. The parser tests include the expression above the result and the mirrored answer seen on the phone.

## Ride comparison on synthetic screens

[QuoteLab](QuoteLab/README.md) passed **18 tests** on the Mac and type-checked for arm64 iOS. The tests include price ranges, missing pickup times, multiple ride classes, duplicate prices, a misleading booking button, changing controls, unexpected prompts and stale observations. The simulated workflow has no input driver. These results say nothing yet about which fields are accessible in the live providers.

## Still to prove

The three-launch cellular milestone is complete. The result applies to this prepared iPhone and OS build. It does not establish how long the developer image stays available or whether the phone can authorize a session after reboot. The current free development profile expires January 1, 2027 at about 9:13 PM PST. Re-sign and reinstall before relying on it beyond that date.

A controlled reboot with Wi-Fi off throughout and the physical interruption check remain open. See [PLAN.md](PLAN.md) for the test matrix. Lyft and Waymo have not been checked live. No multi-provider quote comparison has passed on a real phone.

## December 25 • Chat and live navigation

The installed development build supports in-memory chat and expandable activity. The test phone completed a Clock inspection and automatic return. An initial model choice included only two expected tabs among six rows. Preserving tab roles produced four of four with no extras. A separate Weather and Clock run returned two pages with local evidence after an earlier focus stop.

The App Intent handler ran a Maps transit estimate from Ferry Building, San Francisco to SFO. A second user turn asking about driving resolved the same two stops and returned a new estimate. Spoken Siri activation and hardware shortcut assignment were not tested.

The custom Lyft scheme was removed. When the airline detail screen was accessible, the constrained model selected Skip, a single event was sent, and the resulting screen contained a visual price signal. It did not establish both route endpoints. No other live navigation button has been verified. Additional airport alternatives were tested with synthetic screen trees.

The last three-provider device run completed using associated links and read-only Waymo inspection. Uber showed a stable UberX price and origin without a verified destination. Lyft did not yield a stable, attributable fare on that run. Waymo did not have a verified route. No ranking was made, and no ride was booked. No provider screenshot, raw screen text or fare was returned to the Mac.

The final suite passed 53 logic tests and five simulator UI tests. The local Mac evaluation passed 13 intent and 24 next-step cases. The device model passed six separate synthetic navigation checks. The [evaluation notes](Live/RESEARCH.md) describe the limits of these results. Xcode still emits the portrait-orientation warning.
