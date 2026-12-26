# ios-use

ios-use is an experimental iPhone agent. It runs language models on device to read screens and control supported apps. It can create notes, set timers, plan routes and compare ride estimates.

> Compare Uber, Lyft and Waymo from Ferry Building, San Francisco to San Francisco City Hall.

On one iPhone, ios-use opened all three apps, verified the route and ranked the fares in [40, 41 and 41 seconds](RESULTS.md#repeated-live-comparisons-with-qwen35-4b) across three consecutive runs. It cannot book or pay for rides.

## Architecture

| Stage | Implementation |
| --- | --- |
| Plan | [LiveAgent](App/LiveAgent.swift) parses direct commands in Swift. For other requests, Apple Intelligence or [Qwen via llama.cpp](App/Qwen.swift) selects from a fixed set of tools. Qwen3.5 can [chain tools](Live/Objective.swift) using prior results. |
| Execute | Swift validates tool arguments and calls native APIs or an [Objective-C driver](App/Session.m) built on XCTest and XCUIAutomation. The model cannot tap arbitrary coordinates. |
| Verify | The driver checks the foreground app. [App-specific checks](App/Screen.m) use repeated accessibility reads and Apple Vision OCR to verify results. |

## Caveats

Cross-app control requires a developer-signed build, iOS authorization and undocumented interfaces. Layout changes and non-English labels can break workflows. A screen can change between a check and a tap.

Inference runs locally. Apple Maps and ride providers receive route details. Web searches go to Exa.

[Setup](scripts/README.md) · [Supported tasks](Live/README.md) · [Models](MODELS.md) · [Benchmarks](Sim/README.md) · [Device results](RESULTS.md)
