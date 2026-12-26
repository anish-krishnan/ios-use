# Planner lab

The same Swift code runs in the iPhone app and in the Mac evaluator. The planner reads invented menus. None of the code in this folder imports the Calculator driver, launches an app, sends input or reads network data.

## What the model does

[AppleSelector.swift](AppleSelector.swift) asks Apple's on-device [SystemLanguageModel](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel) to choose a list of exact menu labels. The question and eligible labels are passed to a new local session on each page. No pixels, accounts or previous questions are supplied. Stable alphabetical ordering reduces sensitivity to screen order. Chosen labels resolve against their original positions. Unknown or duplicate selections end the run.

[Planner.swift](Planner.swift) owns the limits. It hides prohibited actions and disabled sources before inference, checks the page again after inference, rejects loops and drops cancelled results. It visits at most eight pages and checks a 45-second budget before and after inference. This is a cooperative limit. It does not interrupt a stalled system model request precisely at 45 seconds.

[Samples.swift](Samples.swift) defines the available fictional screens and their answers. The model chooses paths through that data. Swift checks literal record identifiers, returns evidence text and compares integer prices. The sample price comparison requires all fares for the same comparison group and a unique lowest price. The separate [QuoteLab](../QuoteLab/README.md) tests ranges and freshness on synthetic accessibility trees. Those parsers are not connected to a provider.

The local model can miss part of a request, pick irrelevant facts or choose no option. A matching phrase alone does not prove user intent, especially with negation or multiple destinations. Security depends on the limited capabilities of the sample environment. Real app labels cannot supply their own permission or safety classification.

## Evaluation

From the ios-use directory, run `zsh scripts/evaluate-planner.zsh`. It uses a separate, in-memory museum menu as well as the app examples. Eight requests are evaluated in original and reversed menu order. The evaluator compares exact facts or checks that an unavailable route returns no findings. The two orderings share the same eight prompts. This is a small regression set used while tuning the selector. It does not measure success on arbitrary requests.

Use `zsh scripts/check-planner.zsh "Which platform for Harbor City at 7:45?"` for an individual Mac example. Both scripts run the real local model on Apple silicon. The Xcode simulator tests use deterministic selectors and do not require model availability.

## LocalChat ideas

The companion project uses [LocalModel.swift](https://github.com/anish-krishnan/local-agent/blob/HEAD/LocalChat/Core/LocalModel.swift) to manage Apple model availability and [ToolRun.swift](https://github.com/anish-krishnan/local-agent/blob/HEAD/LocalChat/Core/ToolRun.swift) to gate tools and finish pending work. The planner borrows the ideas of user-selected sources, visible tool activity, bounded work and dropping cancelled results. It does not use the chat archive, web search, memory, location, contacts or saved credentials.
