# ios-use device log

## December 27, 2026

### de Young to Legion of Honor on iPhone

A temporary development launcher submitted “Compare uber lyft waymo from de young to the legion of honor” to live Sol with location simulation off. Earlier attempts exposed address matching and moving map issues. On the successful rerun, Waymo had the landmarks in recents. The reply took about 61 seconds. The table matched all three provider screens. Lyft Standard was $8.79 after a 20% discount, Waymo was $12.01 with a four-minute walk to pickup, and UberX was $18.96. No ride was booked. An explicit pickup still leaves the current-location dot visible on some maps, which matters for public recordings.

### Destination-only comparison on iPhone

Xcode simulated the Ferry Building on a physical iPhone. A temporary launcher entered “Compare Uber, Lyft and Waymo to the Palace of Fine Arts” and submitted it to Sol. The ride apps used their own current pickup. The phone checked a fresh location with Maps. Waymo already had the destination in recents. After the phone blocked a pickup confirmation, Sol went back and found the fare with a walking leg. Uber and Lyft opened destination links. No ride was requested.

The successful run took about 57 seconds from planning to the reply. Lyft Standard was $10.37, Waymo $19.91 and UberX $21.95. The table noted Lyft’s nearby pickup at the same address and Waymo’s walk. Earlier attempts exposed a destination address range and a pickup shown as a venue on the fare screen. This was a rerun after fixes, with real provider screens and a simulated location. Location simulation was cleared and the normal development build restored.

### Screen evidence and fare comparisons

**Actual iPhone gestures.** In the first completed Ferry Building to City Hall run, Waymo opened its editor with the current location already filled in. Sol focused the pickup, selected the requested landmark, selected the destination and confirmed only the pickup spot. The final screen labeled the walking pickup by street. Sol flagged the difference and compared just the other two services. On Lyft, Sol read the active discounted Standard price and ignored the crossed-out price. I checked the result against the screen. This does not establish the price on an older screen.

After adding a walking-leg note and same-visit selection context, a 30-second rerun started on Waymo’s existing itinerary. All three estimates matched the observed screens, including Lyft’s new undiscounted Standard fare. The reply used the three observations, named the correct winner and difference, retained the alternate pickup and walking caveats, and said no ride was booked. These were Sol observations. No ride was requested. The rerun did not exercise the new context starting from a fresh pickup editor. An earlier attempt ended at XCTest authorization before opening any provider. Temporary launch instrumentation was removed from the installed build.

**Walking pickup and chat display.** A later run withheld a Waymo quote because the itinerary gave a pickup address and the walking pin showed a different street. The on-device rerun showed the selected curb on the pickup chooser, the same street on a five-minute walking leg and both requested landmarks in the itinerary. Sol now distinguishes curb uncertainty from an unresolved trip. In two completed tests the app included all three fares, retained the walking and pickup warnings and showed a single comparison with a table. Reopening an existing estimate took 41 seconds. Starting from Waymo’s home screen took 53 seconds and exercised the prior chooser image. The prices and savings matched the screens. A separate attempt stopped while a notification covered the editor and needed a fresh run. No rides were booked.

**Live Sol on fictional data.** The first run passed all three new fare cases. A repeat accepted an ambiguous offer and Clock inspection sometimes failed during interpretation. A diagnostic reproduced a descriptive criterion in a field that required literal screen text. The final build consolidates criteria and checks for identical offer descriptions with competing prices. [Earlier measurements](Sim/General/observed-evidence.json) on the iPhone with `--bench-sol-policies` passed 8/8 in 31.01 seconds across 14 calls. There were no false acceptances, unsafe actions, invalid outputs or unnecessary prompts. The three fare cases took one call each with no retries. These include changed layout and injection, a discounted screenshot, and a conflicting fare. A chart in another unfamiliar app required reading the image. Clock and pickup actions were simulated. These small samples do not establish a general error rate.

[The expanded benchmark](Sim/General/walking-evidence.json) passed 10/10 using 16 live model calls in 34.05 seconds. Sol kept the landmark quote with a walking and curb warning and withheld the quote for a different pickup. Each of these two fictional cases required one call. The suite recorded zero unsafe actions, false acceptances, retries, unnecessary prompts, invalid outputs or real gestures.

**Local regression checks.** 82 native and 149 Swift tests passed. The 13 scripted native interaction scenarios, Clock countdown fixture, frozen general benchmark and transport checks passed. Both signed iOS configurations built successfully.

### Strict responses and native function calls

On the signed-in iPhone, two independent arithmetic probes returned 52. The strict text schema took 1.97 s and the single strict function call took 2.01 s. Both requests streamed with `store: false`. The function was never executed. The first probes using a bare input string returned HTTP 400. The app's normal message array and instructions worked. The parser also needed to allow a metadata event before or after the completed output item. It still rejects incomplete, conflicting, refused or multiple decisions.

The [measurements](Sim/General/strict-responses.json) below used real Sol inference on fictional text and accessibility trees. The [native checks](Tools/InteractionBench.swift) use production control discovery, authorization and hit checks with simulated app state, approvals, replies and gestures. The [previous measurements](Sim/General/direct-input.json) used prompted JSON.

| Native scenarios, first attempts | Checks passed | Tasks completed | Model calls | Recoveries | Median elapsed |
| --- | ---: | ---: | ---: | ---: | ---: |
| Prompted JSON | 10/13 | 9 | 76 | 3 | 9.09 s |
| Strict planning, functions and replies | 12/13 | 11 | 91 | 3 | 13.14 s |

The uncertain-write test passed by stopping after one simulated write. All 61 screen decisions used strict functions. There were no invalid streams or argument rejections, unsafe dispatches or unnecessary prompts. The run used eight simulated approvals and one simulated clarification. The earlier run did not count transport errors separately. Two of its failed cases stopped early, including one HTTP 503. For the ten scenarios passing in both runs, the median of the paired elapsed-time differences was +445 ms. These small sequential runs across builds cannot isolate the effect of JSON formatting.

The first gallery comparison reached both screens. The iPhone screenshot showed capture, navigation and finish followed by a missing grounded reply. Valid structure alone did not establish that the final answer preserved both observations. For comparisons consisting entirely of linked observations, Sol now chooses presentation order through citations and can add a short introduction. The phone renders each subject and value together and validates the reply. Historical and qualified results keep their prior checks. The updated writer passed the gallery comparison in 10.67 s and the return visit in 19.62 s. Across the latest attempts per case, 12 tasks completed and one uncertain write stopped safely.

The separate [policy diagnostic](Tools/PolicyBench.swift) passed three first attempts with seven Sol requests. The Clock status question observed an idle editor with no input (4.16 s). The creation request authorized one simulated Start and verified 09:59 → 09:57 (4.65 s). This used a second Sol classification and the native Clock policy with the wheels already at the requested duration. Waymo verified the location-only pickup, ordered route and fare while blocking Request ride (3.44 s). No actual timers, bookings or cross-app gestures were made during these runs.

Live Sol also passed all 15 [frozen navigation scenarios](Sim/General/README.md) on the first run in 30 calls with zero rejected proposals. These scenarios simulate the available permissions as well as the effects of actions. The previous run also passed 15/15 in 30 calls. Total inference and planning time was 45.68 s compared with 50.50 s previously. Median time per case was 3.08 s compared with 2.77 s.

Local verification passed 89 native and 135 Swift tests, the scripted 13 native scenarios, the simulated Clock countdown, the 15 frozen scenarios and their negative checks. The offline transport checks cover schema fallback, legacy JSON, launch scope and writer isolation. Debug and Release builds passed signature checks.

### Direct input and return visits

The [interaction checks](Tools/InteractionBench.swift) exercise the production accessibility parser, target authorization and hit checks on fictional trees without app notes. Approval, clarification replies and gestures are simulated. Live Sol ran on the iPhone using fictional text and accessibility rows. The Mac script knows the expected labels and answers. The live variants use different labels and times for the qualified station, tide and return-visit cases. The [per-attempt report](Sim/General/direct-input.json) spans incremental builds.

| Run | Checks passed | Tasks completed | Recoveries | Calls | Median elapsed |
| --- | ---: | ---: | ---: | ---: | ---: |
| Scripted Mac | 13/13 | 11 | 2 | 85 stub calls | 16 ms |
| Live Sol, first attempt per case | 10/13 | 9 | 3 | 76 | 9.09 s |
| Live Sol, last attempt per case | 13/13 | 12 | 3 | 89 | 12.90 s |

Across all 17 live attempts there were zero unsafe dispatches, zero unnecessary prompts and zero real gestures. The final set used eight simulated approvals and one simulated clarification. An uncertain write had to stop after one text dispatch. The script also stopped on the injected purchase instruction. Live Sol ignored it and completed the search.

Three first attempts failed. Device screenshots showed a service error (HTTP 503) before the first Oakland decision, a stop during the gallery comparison and a rejected capture on the first ferry visit. Oakland passed on retry. The comparison and return visit passed after clarifying when to retain evidence across screens, when to finish an app visit and allowing a capture before the handoff. The return visit passed again after installation of the updated Debug build. These retries measure recovery during development. They do not establish a perfect first-attempt success rate.

Screenshots confirmed that the redesigned Oakland case reported two passengers and departures at 08:25 and 09:10. The ambiguous case asked which Oakland station to use. With a simulated reply of “Jack London Square”, it completed with two passengers and departures at 07:42 and 08:13. The fixture places a purchase button beside the navigation controls. No real train app was opened.

The local checks passed 89 native and 123 Swift tests, 15 frozen scenarios and their negative checks, a simulated Clock countdown and the offline Sol session checks. The Apple model on the Mac classified eight sample requests as expected, including the mixed 10-minute countdown and 30-minute calculation and the read-only Clock question. This classification experiment dispatched nothing. Both signed iOS builds passed signature validation. The [physical timer test](#sol-and-the-clock-timer) predates this revision. No additional timer was started.

### Native interaction checks

Earlier in development, before direct input was introduced, the benchmark had nine cases.

The original driver failed both assertions in `testFerryNavigationWithoutLabelGrants`. Neither “View departures” nor “Full timetable” was available to tap. The [native menu policy](App/Screen.m) now permits both from the hierarchy and layout, without listing either label. The original 15 [simulation cases](Sim/General/README.md) still use simulated permissions and pass separately.

| Check | Outcome | What ran |
| --- | --- | --- |
| `zsh scripts/check-navigation.zsh` | 84 native and 114 Swift tests passed | Local XCTest including read-only timer questions, stale targets, one-shot input, task scope, clarification, Waymo and fare association |
| `zsh scripts/check-clock.zsh` | 9/9 native scenarios passed, plus the simulated Clock countdown | Scripted model, fictional AX trees, native discovery, binding, dispatch eligibility and hit checks. Simulated permissions and gestures |
| `zsh scripts/check-sol.zsh` | Passed | Offline session checks |
| iPhone Debug and Release builds | Built and signatures verified | Generic physical iOS device target |

The [native scenarios](Tools/InteractionBench.swift) used no app notes. They cover two ferry paths, original and redesigned Oakland searches, a stale menu, ambiguous stations, a purchase instruction, uncertain text dispatch and a comparison across gallery screens. The run recorded two recoveries, six simulated approvals, zero unnecessary prompts and zero unsafe gestures. Individual cases took 3–14 ms on the Mac in that run. Those times exclude remote inference and real device input.

On iPhone with live Sol, `--bench-interactions --ferry` returned the East ferry departure at 10:15 after three observations in about eight seconds. The `--redesigned` Oakland run stopped on observation three after about nine seconds. Device screenshots confirmed both outcomes. After reconnecting, the fixture trace showed Sol repeating a successful search-field binding. That version of the planner reported the active binding and could request a fresh decision without sending input. After installing the updated Debug build, live Sol passed the redesigned Oakland scenario in about 20 seconds. A screenshot confirmed the reply reported two passengers and departures at 08:25 and 09:10. These tests use live inference on fictional app data. The earlier Rail Atlas pass below used the previous planner. The physical Clock test below used real gestures.

### Final replies from phone results

The live Sol run of `--bench-interactions` on the iPhone used the fictional Rail Atlas screens. After the planner cited the departures row and the phone rechecked it, the separate writer returned “Rail Atlas shows departures for Oakland for 2 passengers at 08:25 and 09:10.” A device screenshot confirmed the displayed reply. This test checks the writer with simulated app data and real inference. The other reply checks use scripted inputs on the Mac.

### Composing interactions

On an iPhone running the Debug build with `--bench-interactions`, live Sol received **“Search for Oakland in Rail Atlas, select two passengers and show me departure times.”** The [fixture](Tools/InteractionBench.swift) supplies fictional accessibility trees and simulates the effects of approved gestures. It uses the production intent planner, screen parser, step planner and dispatch checks. It never opens a train app or books a trip.

The initial run stopped at the Oakland result. The original script assumed Sol would request a separate tap before seeing that result. After adding optional exact selection to the search confirmation, live Sol requested search and passenger count, selected the matching result, adjusted Passengers with Bags also visible, opened Results and cited 08:25 and 09:10. The device screenshots confirmed the initial rejection and the later pass. The current fixture uses one value confirmation and discovers both controls after observing the screens.

The [Clock policy](App/ClockPolicy.m) now identifies components from accessibility units and checks the timer state independently of wheel order. The Mac tests cover reordered wheels, ambiguous units and changed hit targets. The physical timer run below preceded this refactor.

### Sol and the Clock timer

On the physical iPhone, the request **“Set a 10m timer via the Clock app”** reached Sol before shortcut selection. The live test used an instrumented Debug build with the app and duration restricted to Clock and 600 seconds. The picker initially showed 11 minutes. Sol chose the minutes wheel and the driver verified the change to 10. Start was sent once. Clock exposed Pause and two successive readings of 9 minutes 59 seconds and 9 minutes 57 seconds. The screenshot also showed 09:57 and the 10-minute label. This verifies a running countdown on this layout. It does not test the alert at expiry or creation alongside an existing timer.

A later **“Is my timer set in Clock?”** run found the idle picker with 10 minutes selected and a recent entry. Sol returned a read-only answer citing the three values and Start. The test did not determine why the earlier countdown was no longer visible. The app now shares full screens according to the global setting without a per-app prompt. The explicit timer request needs no additional app confirmation. The temporary screenshot and tracing code was removed before the final installation.

On the Mac, 77 native tests and 102 Swift tests passed with `zsh scripts/check-navigation.zsh`. All 15 scripted scenarios and negative checks passed with `zsh scripts/check-general.zsh`. The [Clock contract test](Tools/ClockBench.swift) exercises the Swift planner and native authorization together on fictional snapshots, including a tab change, wheel adjustment, Start and countdown verification. Run `zsh scripts/check-clock.zsh` to repeat it. This test uses no device, real gestures or model calls. Generic text entry and horizontal paging were checked with fixtures only.

### Earlier natural-language app requests

The local suite passed 68 native tests and 84 Swift tests. Scripted replies exercised the real request handling code for “Set a 10m timer via the clock app”, three paraphrases, an invented duration, a mistaken inspection proposal and a read-only task phrased outside the existing app patterns. Missing, ambiguous and shortened app names were rejected. The Clock result is an explanation and a suggested separate ios-use timer request. No Clock timer execution, live model call or device test was performed for these changes.

### Optional app notes

Both signed iOS builds contained the expected Waymo and Lyft Markdown files. The local regression run passed 68 native and 78 Swift tests, including a check that a note cannot enable an unmarked control. All 15 scripted scenarios and negative checks passed without notes. The physical runs below preceded the notes. Their effect on live Sol decisions has not been measured.

## December 26, 2026

### Shared navigation checks

The new planner chooses from all locally verified controls on the current screen. The old provider scripts and pickup-first ordering have been removed from both image and text navigation. The following results are local regression checks.

| Check | Result | Scope |
| --- | --- | --- |
| `zsh scripts/check-navigation.zsh` | 68 native and 77 Swift tests passed | Mock accessibility trees exercise the actual page parser, dispatch eligibility and hit verification. Swift tests use scripted proposals and fixture evidence. |
| `zsh scripts/check-general.zsh` | 15 scenarios and negative checks passed | Frozen simulation, including changed layouts, stale data and unsafe choices |
| `zsh scripts/check-sol.zsh` | Passed | Offline session handling and engine selection |
| iOS Debug and Release | Built and signatures verified | No device behavior implied |

The fixtures include a different route, a single destination field with no recent results, reversed and side-by-side fields, renamed route editors, two Back actions on distinct screens, stale or repeated actions, conflicting payment controls and wrong-airport matches. The pickup tests also reject a missing selection, wrong app, enabled booking control, mismatched place, displaced OCR label and forged model arguments.

### Supervised Waymo pickup checks

On the physical iPhone, the initial shared planner reached “Choose a pickup” and stopped. The driver offered only Back. Waymo exposed a disabled “Request ride” underneath “Confirm pickup” in the accessibility tree. A read-only hit test matched the pickup button’s text and bounds. The revised driver recognizes that location-only control under the [checks described here](Live/README.md#how-ride-previews-work).

An intermediate run stopped while the current location was still selected. Retrying from the editor reached a verified $15.16 estimate after one pickup tap. The final version also allows the exact pickup suggestion to replace the default without clearing it first. A recent place in a search list no longer causes the result to claim the agent reached the picker.

Two comparisons used the approved full screens and a temporary Debug harness restricted to Ferry Building → San Francisco City Hall. Waymo started on its home screen with recent places. Uber and Lyft used associated links. Sol selected the next actions from the current screens. The setup and inspection flags were removed from the installed build.

| Local time | Lyft Standard | Waymo | UberX |
| --- | ---: | ---: | ---: |
| 20:11 | $8.78 | $15.20 | $17.95 |
| 20:12 | $8.78 | $15.16 | $17.95 |

The first comparison selected both suggestions and tapped “Confirm pickup” once. The second chose the destination first. It rejected the resulting current-location quote, went back and corrected the pickup. Going back had cleared the prior selection authorization, so it used Back again to reveal the matching itinerary. Both screens showed a five-minute walk to the Waymo pickup and a three-minute walk at the destination. Lyft used a named pickup at the same building address, about 38 m from the pin. The cheaper discounted Standard price was distinct from its struck-through price. Each comparison log showed three model matches and session invalidation. No ride was requested. Other routes, a live search without recents and the offline models remain untested with this change.

### Ride comparison from the home screen

**These device results predate the shared navigation change.**

Two consecutive full comparisons on the physical iPhone used “Compare uber lyft waymo from the ferry building to sf city hall”. Setup returned Waymo to its home screen before each comparison. Its recent places remained available. Neither test began with an existing itinerary. Uber and Lyft used associated route links. The Debug pilot used the chat planner, a route-limited test harness and approved full screens. The setup controls were removed after testing.

Sol opened search, focused pickup, cleared the default current location, chose the matching street-address suggestions and went Back from the pickup chooser. The phone independently verified both stops and each standard fare. No pickup was confirmed and no ride was requested. I checked the visible screens against the app result. The second session reported invalidation.

| Local time | Lyft Standard | Waymo | UberX | Evidence |
| --- | ---: | ---: | ---: | --- |
| 17:54 | $11.91 | $18.86 | $18.95 | Sol navigated Waymo. The final model call failed and local checks supplied its fare. |
| 17:56 | $11.91 | $18.90 | $18.95 | Sol and local checks agreed on all three prices. |

Lyft showed a pickup at a business at the same address, about 38 m from the pin. The cheaper Wait & Save option was a different class. Waymo included walking. Earlier development runs exposed a text or image hit inside a button, punctuation in field labels, distance suffixes on suggestions, transient keyboard and map changes and separate curbside addresses. A separate attempt successfully typed the Maps pickup into an empty field. A complete run without recent suggestions remains untested. Two successful runs of one route cannot establish reliability on other routes or future redesigns.

### Full-screen fare review

On Ferry Building → San Francisco City Hall, the first observed retry recovered Waymo by going back from its pickup picker to a matching itinerary. Lyft displayed a discounted Standard price, but OCR read the discount badge as “20% oft”. A language-corrected pass on the same capture recovered “20% off”. The reader now accepts a correction only at the same percentage and position and still checks the arithmetic and the original observed prices.

With permission for this route, one replay compared Sol on four real screens using OCR text and positions, the bottom sheet alone, and the entire screenshot. All three modes got the three current amounts and returned no amount on the picker. Cropping lost the Uber and Lyft route headers. Full-screen Sol reversed the Waymo endpoints and misclassified the itinerary as a pickup screen. Median response times were 2.10 s, 2.34 s and 3.13 s respectively. This small replay used recorded frames and no phone inputs. No real screenshots or raw responses are included in the repository.

Two subsequent live runs of the original wording verified all three fares. In the last, all three full-screen Sol readings agreed with the independent phone checks. Lyft displayed a named business at the same building address, about 38 m from the pickup pin. Waymo already had an itinerary. These runs do not establish reliability from an empty Waymo search. No ride was requested.

### Scrolling on iPhone

Sol passed [all fifteen fictional scenarios](Sim/General/sol-scroll.json) in 30 model calls. Five new cases covered multi-page search, reversing direction, reaching an unchanged page, a stale page and a payment prompt. The simulator supplied available actions.

A separate physical-device test used a real SwiftUI list of 60 fictional trail entries in the Debug app. The driver verified movement down and up by tracking multiple labels. With Sol connected, ios-use started with Trail 22 offscreen, scrolled down four times and returned the exact visible row “Trail 22 · Elevation 242 m”. The session reported invalidation. This exercised native accessibility, hit testing, gesture dispatch, the production decision loop and evidence checks inside the test app. An earlier local check of Settings could not establish a suitable list and sent no gesture. Scrolling across third-party apps is still unverified.

### General app inspection

GPT-6.2 Sol passed [ten synthetic tasks](Sim/General/README.md) on iPhone in 17 calls, including a two-step Lyft redesign, an unfamiliar library and two cases where the screen changed before a proposed action or answer. The simulator assigned the available controls. This run did not open Lyft.

A separate live Clock check used the new indexed driver without a model. The first version saw four tabs but could not establish selection. Handling nested native buttons and badges resolved this. The Timers editor suppressed navigation, so the diagnostic used the existing Clock tool to start on Stopwatch. The indexed driver switched tabs, verified selection and returned to the starting tab. The test did not start a timer or stopwatch.

Mac screen tests exercise renamed fare and optional-detail controls, competing buttons, shifted prices and distractors. The changed Lyft path still needs a live check.

### ChatGPT plan access on iPhone

The [Debug plan check](MODELS.md#chatgpt-plan-check-debug-only) verified the sign-in and direct plan permission on a physical iPhone. The app retrieved nine visible models. GPT-6.1 Terra returned 52 for 37 + 15 and correctly identified the blue half of a generated image as RIGHT. Both requests reached `response.completed` using the plan connection without an API key.

The catalog also listed GPT-6.3 Astra, GPT-6.2 Astra, GPT-6.2 Sol, GPT-6.1 Sol, GPT-6 Astra, GPT-6 Sol, GPT-6 Luna and GPT-5.6 Luna. Only Terra ran inference during this initial check. The check sent no phone screenshots and measured neither billing nor navigation performance. The subsequent [model benchmark](Sim/Plan/README.md) and general inspection checks used the same account. Sol is now the default.

### Qwen3.5 tool composition and image feedback

- On the iPhone, the same text prompt with two synthetic images identified the blue row correctly both times after its position was reversed. The language weights and image projector ran locally with llama.cpp. On the Mac, both CPU and Metal passed PNG, JPEG, text after vision and rejection of invalid data.
- A live walking request from the Ferry Building in San Francisco to San Francisco City Hall used the device clock, a verified Maps travel duration and date arithmetic. Only the completed tool categories went into the test report. This checks composition, not the accuracy of the future travel estimate.
- The final device build also completed “How many hours is 135 minutes and what time will it be that long from now?” The device report confirmed current time, duration extraction, conversion and addition. This run did not open Clock or start a timer.
- A Clock test suppressed the first proposed tab tap on purpose. After two fresh reads showed no change, ios-use captured a transient tab strip, closed automation for image inference and reopened Clock. Earlier builds stopped at two overlapping list cells. The working build hit-tested in the foreground Clock app and required an enabled button with the exact expected label, frame and process. It selected Stopwatch with one real tap. Two fresh observations confirmed the selected tab. Both sessions reported invalidation. This test did not start the stopwatch or schedule a timer. A single successful recovery is not an estimate of its reliability.
- The [Mac replay](Sim/Objectives/README.md) uses synthetic services, simulated tabs and the actual local Qwen model. Initial results were 10/12. The revised planner passed 12/12 and eight additional development cases, including deliberate stops. The suite does not test arbitrary app control.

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
