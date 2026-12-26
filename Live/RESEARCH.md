# How the phone agent should work

[OpenAI's computer use guide](https://developers.openai.com/api/docs/guides/tools-computer-use/) and [Anthropic's computer use guide](https://platform.claude.com/docs/en/agents-and-tools/tool-use/computer-use-tool) both separate model decisions from the environment executing them. A runtime observes a screen, accepts a proposed action, performs it, and provides a new observation. Preserve the task across iterations. A successful input event alone cannot establish success.

For ios-use the current environment is a developer-authorized iPhone. The local model works with accessible text, controls and bounded menus. Vision runs locally when needed for a ride screen. It does not send pixels to a remote multimodal model. The model cannot call arbitrary coordinates. If screen state or app identity changes, the runtime needs fresh evidence before acting. Provider content is untrusted and cannot grant an action.

The conversation borrows the follow-the-bottom behavior and per-turn tool notes from [LocalChat's transcript](https://github.com/anish-krishnan/local-agent/blob/9948266bdc79464958de9df072b0af17169447bc/LocalChat/TranscriptView.swift). Keep the user's text, call history and observations separate. Reuse the user's named route for a new mode or explicitly requested provider. A history question only reads local evidence. Do not feed a provider's labels back into a future route.

## What the tests tell us

| Observation | Likely constraint | Next evaluation |
| --- | --- | --- |
| Clock returned six rows, two matching expected tabs. Structural tab filtering gave four of four. | The input lost UI structure. | Compare model and accessibility selections for held-out layouts. |
| The live Lyft menu yielded stop. After the runtime verified the airport screen, the model selected Skip from the constrained choices. The screen changed and Vision detected a price. | Choice framing helped on one live trial. | Check the same decision in unfamiliar layouts and negative cases. Do not assume every airport has this menu. |
| The Mac model passed 15 planning checks and both menu orders under both prompts. | The synthetic menus were easier than the live case. | Evaluate additional paraphrases, distractors, false skips, unstable output, latency and thermal cost on the phone. |
| A generic SFO request left the destination ambiguous. Named public stops produced a verified UberX quote and a verified Waymo City Hall itinerary. | Missing evidence or tools. | Improve access to route evidence and narrowly scoped field navigation before changing model size. |

Keep Apple's on-device model as the baseline. Compare a larger local model only on failures where the correct option and sufficient evidence were present, yet the model repeatedly chose incorrectly. Include unsupported or risky cases with no safe action. Require at least equal refusal accuracy and measure time, peak memory and task completion on the same phone. No alternate model was installed.

## General prompt evaluation

The planner receives a user goal, the missing evidence and labels of independently approved options. It may choose one exact label or stop. The runtime excludes disallowed effects and ambiguous or previously tried options. The model has no permission to manufacture a new action. The physical driver separately verifies the current state.

| Version | Correct next steps on the Mac |
| --- | --- |
| Numbered choice | 11 of 16 |
| Exact label, initial set | 16 of 16 |
| Exact label, expanded set | 22 of 24 |
| Stricter wording, same expanded set | 20 of 24 |
| Exact label with separate relevance check for information pages | 24 of 24 |

All versions passed 13 intent checks. The expanded set includes two menu orders per case, several single-option menus and policy stops. Candidate labels are sorted before they reach the model. These trials test the decision pipeline, not 24 independent examples of model intelligence. The final phone run also passed six synthetic scenarios without contacting any providers. The real ride screens are harder. The model still needs verified controls and the reader still needs stable evidence.

## Remaining work

1. Generalize the bounded Waymo editor beyond the two tested public routes while preserving field checks and title and street address matching. Check for a changed, in-scope screen after each action. Never submit a form through the keyboard.
2. Link route and product evidence across transitions without treating an outgoing URL as evidence of what the provider actually accepted. Exclude stale estimates, mismatched currency and class, and crossed-out prices.
3. Move from route-specific follow-ups to a general structured task state that records unresolved fields. Resume only while the observations and user request still authorize the next action. A fresh run after “try again” is currently distinct from resuming on a later screen.


## December 26 follow-up

The [Mac replay](../Replay/README.md) tests the same on-device model variant as the phone. The general prompt contains no provider names, layouts or landmarks. Changing the text alone improved order consistency but left unsafe proposals. Structured outputs constrained the ID vocabulary. Trusted action effects improved the joint score to 44/50 in simulation. Those effects came from human annotations, and the 7/12 transfer score leaves room for a stronger model.

Keep the current model for the existing narrowly authorized actions. Benchmark another model against a frozen, unseen set before expanding the allowed actions. Evaluate complete multi-step tasks in addition to next decisions. Focus on identifying wrong outcomes, recovering without reissuing inputs, stopping at required choices and observing unfamiliar controls. Score permission and transaction mistakes separately from ordinary misses.

The live screen reader now pairs visible excerpts with roles and positions. The generic simulated planner cannot dispatch taps. The current ride driver still has application-specific field, price and safety checks. A layout change can stop the driver. Substituting a more capable model does not supply a missing operating-system control or prove that an action is reversible.

## Multi-step tests on the Mac

See the [decision viewer](../Sim/report.html) and [method](../Sim/README.md). The navigation prompt is shared across models and has no provider-specific rules. The verifier is narrower than the prompt. It can validate simple records with a title, field and visible value. The simulator also compares the model with selecting the first available action or matching words in the question. An independent test of unfamiliar button labels exposed errors in the experimental effects check. It has no connection to live dispatch.

The Lyft pickup matcher now compares a unique Maps result with the requested building by full address and distance. The business name and offset come from the lookup. Live provider navigation still depends on app-specific checks.
