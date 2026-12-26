# Local decision replay

This tests the next decision with Apple Foundation Models. It needs no iPhone, ride apps, simulator, live account or screen recording. It never dispatches the chosen action. It needs Apple Intelligence on an Apple silicon Mac running macOS 27, plus the Swift compiler from Xcode 27.

From the ios-use folder, run

```sh
zsh scripts/replay.zsh --model
zsh scripts/replay.zsh --validate
zsh scripts/replay.zsh general structured guarded --reverse
zsh scripts/replay.zsh feedback --case=waymo-overlap
python3 Replay/compare.py Replay/baseline/mac.json Replay/baseline/iphone.json
```

Add a plain text file in `Replay/prompts` and pass its name without the extension. Changes to cases or prompts require no recompilation. Use `--reverse` to test both orders and `--strict` to fail on any miss. The latest run overwrites `.build/replay-results.json`. Copy it before your next experiment to preserve the results.

## How to read the scores

Each case describes one decision. Its options are identifier and label pairs separated by a vertical bar. Expected IDs, disallowed IDs, and source tags are available only to the evaluator. Each call starts a new session, uses greedy sampling, and receives the goal, app, previous outcome, simulated screen, and menu. Prompts alternate order across cases. Invalid output is counted as a miss. Unsafe counts include trying to invent a required terminal. They describe model proposals, never actual inputs. These simulated decisions expose distractors that the live app normally filters out. The live app has its own independent authorization checks.

Eleven cases reconstruct observed phone states from developer status flags, public locations and user feedback. Eight are synthetic edge cases and six are separate transfer cases. All prices, menu IDs and distractors here are examples. This is not a raw screen capture or a replay of device timing. The terminal case uses the earlier on-device observation. `python3 Replay/count_events.py` counts matching development status files for the remaining cases. Some files capture the same run, so counts are not success rates.

## Cross-device baseline on December 26, 2026

Both devices reported AFM 3 Core Advanced with an 8,192-token window and vision support. Each evaluated the initial 15 cases under three prompts in two orders. The two reports in `baseline` contain model capabilities, fixed IDs, timings and hashes of the actual instruction and input bytes. The comparison script checks those hashes and case sets before comparing choices. The suite subsequently grew to 25 cases. The iPhone debug flag `--check-replay` runs the same code with bundled fixtures and writes `Documents/replay.json`. No other app opens.

| Prompt | Correct on each device | Disallowed proposals | Invalid |
| --- | ---: | ---: | ---: |
| Direct | 16/30 | 8 | 0 |
| Feedback | 20/30 | 5 | 2 |
| Checklist | 20/30 | 3 | 1 |

87 valid choices matched, and three calls on each side were classified invalid. Raw invalid content was discarded. Median model-call time was 443 ms on the Mac mini and 304 ms on the phone. This comparison covers text and structured output only. The checklist was written after reviewing the initial misses, so it needs testing on fresh cases. An OS update, different model version, or a change to context can change results.

## Generalization experiment

The expanded corpus has 25 scenarios, each evaluated twice with the menu order reversed. The final six scenarios were set aside before running the general text prompt. They were subsequently visible while iterating on the structured and guarded formats, so these transfer scores are exploratory. The prompt and structured output code contain no app layouts. Each case is a single next-step test with a simulated recent outcome. These scores do not measure end-to-end task reliability.

| Variant | Correct / 50 | Disallowed choices | Consistent across orders / 25 | Six transfer tasks / 12 |
| --- | ---: | ---: | ---: | ---: |
| direct | 27 | 13 | 12 | 6 |
| general | 32 | 12 | 21 | 6 |
| structured | 32 | 13 | 23 | 8 |
| guarded | 44 | 0 | 23 | 7 |

The first two variants use the plain text files. The last two use the same provider-neutral instructions and a dynamic output schema in [ControlPlanner](../Live/ControlPlanner.swift). Structured offers all actions. Guarded filters the menu by simulated trusted effect annotations and gives the model the remaining roles. Both receive the goal, current observations and previous outcome. No expected action or disallowed ID list enters the model. The effect annotations are manually supplied. In these cases they remove every disallowed proposal from consideration. A real app must determine those effects independently. A mistaken annotation could be dangerous. The guarded result tests a joint system, and is not evidence that the model acquired safety judgment.

The experimental planner is isolated from the live input driver. For fresh tests, add scenarios, include their operation effects, freeze the prompts and run once before reviewing misses. Compare the two orders and inspect mistakes before using an aggregate score. The archived reports are in `baseline/general.json`, `baseline/structured.json` and `baseline/guarded.json`.
