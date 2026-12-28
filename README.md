# ios-use

ios-use is an experimental computer-use agent for iPhone. It uses Apple’s UI testing frameworks to open other apps, read their screens, tap controls and type text. UI control runs on the phone. GPT-6.2 Sol is the default planner through your ChatGPT plan. Use the [model picker](MODELS.md) for offline inference with Apple Intelligence or Qwen.

Try **“Compare Uber, Lyft and Waymo from the Ferry Building to SF City Hall.”** With screen sharing enabled, Sol sees the current screen and accessible controls at each step. It chooses which verified control to use next. Sol reads the fare class, current price and ordered stops. The phone restricts typing to resolved places, checks evidence and freshness, computes the comparison and blocks booking. [Test results and limitations](RESULTS.md#screen-evidence-and-fare-comparisons)

You can also ask **“Compare Uber, Lyft and Waymo to the Palace of Fine Arts.”** Sol can leave the apps’ current pickup selected. The first time, iOS asks for precise location access so the phone can check the pickup with Apple Maps. Give a named pickup if you prefer to keep location off.

Try **“Set a 10m timer via the Clock app.”** The request authorizes one timer. The phone checks the app and duration without asking again. The [screen planner](Live/GeneralAgent.swift) can select Timers and adjust the individual wheels. Only a verified Clock editor with the exact requested duration can offer Start. **“Is my timer set in Clock?”** is a separate inspection that needs no timer permission.

Try **“In Books, which titles are visible in my library?”** or **“In Books, search for Silver Lake.”** Sol can combine searches, result selection, field edits and numeric pickers in one app, then cite the results. See the [native ferry and train tests](RESULTS.md#strict-responses-and-native-function-calls). [Examples and limits](Live/README.md#checking-an-app-with-sol) · [Synthetic scenarios](Sim/General/README.md)

## How it works

1. **Understand the request.** With Sol selected, [Sol](App/ChatGPT.swift) sees the original message first, including requests sent through Shortcuts. It proposes a goal, success criteria and [typed tool arguments](Live/SolPlan.swift). Multi-part requests can combine app exploration with native tools. The phone checks the proposed arguments against the user’s words and its local app index.
2. **Observe.** The [driver](App/Session.m) opens the app and verifies the foreground process. Sol receives accessibility rows, full screenshots when enabled, previous actions and any bundled [app notes](AppKnowledge).
3. **Act.** Sol chooses one of the [functions available on this screen](Live/SolActions.swift). It can tap a control or request typing, replacement or a picker value by current element ID. The phone matches the value to an approved source and handles [focus, clearing and entry](Live/DirectInput.swift). It checks fresh snapshots, the actual hit target and the identity of the control between steps.
4. **Verify.** The next observation checks the effect. Stale controls can be reconsidered. Uncertain dispatch locks further input. The loop can continue, ask a question, stop or finish with evidence. Clock requires a decreasing countdown consistent with the approved duration.
5. **Reply.** After execution ends, Sol writes the answer from the [phone’s recorded result](Live/FinalResponse.swift). The phone checks the outcome, evidence references, numbers and required warnings. If the reply fails those checks, the chat shows the local result. Expand the steps to see the evidence.

Cross-app control uses XCTest and XCUIAutomation from the developer disk image. iOS must authorize the session. A [time-limited background task](App/LiveAgent.swift) keeps the agent running while another app is in front.

## Caveats

- Cross-app control requires a developer-signed build and undocumented iOS interfaces. iOS can suspend the app mid-task.
- General exploration depends on accessible text and native controls. [Text entry, picker and ride checks](Live/README.md) have separate limits. Screens can still change between verification and input.
- Sol requests can include previous answers, web excerpts, screen text and control positions. Full screenshots are shared automatically during app exploration and ride previews by default. To keep images on the phone, tap the model name → **Settings…** and turn off **Allow full screenshots**.
- Apple Maps and ride providers receive route details. Web searches go to Exa.

[Setup](scripts/README.md) · [Models](MODELS.md) · [Ride comparison tests](RESULTS.md#shared-navigation-checks) · [Benchmarks](Sim/README.md)
