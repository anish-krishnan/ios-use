# QuoteLab

A local Swift package for testing decisions about ride quotes. The demo uses fictional prices, a fictional trip and invented accessibility identifiers. No ride app, account, model, network connection, device driver or location access is involved.

Run these commands from the ios-use directory.

```sh
swift run --package-path QuoteLab compare-demo
swift test --package-path QuoteLab
```

### What gets compared

[Demo.swift](Sources/QuoteLab/Demo.swift) creates three synthetic windows. Uber has a more expensive Premium card above UberX. Lyft has a cheaper Shared card below the standard option. Waymo has no pickup time. The examples exercise selection by class, grouping and missing data.

[FixtureReader.swift](Sources/QuoteLab/FixtureReader.swift) reads one group at a time. A button cannot supply a price or address. It rejects unexpected groups, alerts, nested windows and missing or duplicate prices. The foreground identity and capture time would need to come from a trusted observation outside the UI text. The fake identifiers and class names have no established correspondence to a real app.

[Comparison.swift](Sources/QuoteLab/Comparison.swift) requires an exact pickup and destination match and one standard offer. It accepts USD with two decimal places and an optional en dash range, keeps integer cents, and treats missing or unclear pickup times as unknown. Its conservative demo rule names a lowest estimate only if all providers have usable data and one upper price is strictly below both other lower prices. A different trip, ambiguous offer, missing provider or stale observation prevents a winner.

[Screen.swift](Sources/QuoteLab/Screen.swift) also models an optional dry run from an already-open provider. Two independently timed, identical mock layouts must agree before each simulated action. A discrepancy or an offer screen ends the session. There is no software connection to ios-use's device controls. The only events are simulated destination entry, matching destination choice, reading offers and stopping. This does not prove real UI safety.

### Assumptions to validate

The 60-second quote lifetime and two-second observation window are starting values for simulations. Quote age measures time since observation, not the provider's pricing guarantee. Addresses are unambiguous placeholders. A real trial should start with a manually opened quote screen, a public test route and all software input disabled. Verify the provider, trip, ride class, price, pickup time and timestamp against the screen before considering any navigation. Do not save addresses or screenshots in fixtures.

### First supervised comparison protocol

Use this checklist once the phone-only checks are complete and the owner is ready for a provider trial. The demo does not implement a live reader.

1. Pick one provider and a trip between two public places. Keep saved places, account prompts and payment screens out of the test. The owner enters the trip, verifies both endpoints and opens the fare screen.
2. Use a separate read-only build with no input dispatch code. Check the foreground app before observing it and again before accepting the result. Stop on a foreground change, overlay, unknown layout or missing trip. If the provider hides the route, record that the route could not be verified.
3. Match one standard ride card using structural identity. Read class, currency, total fare or range and pickup ETA from that card only. Keep a missing ETA separate from a missing fare. Never use an arrival time or in-car duration as pickup time.
4. Compare to a simultaneous manual reading. Record only categorical results and elapsed time. Clear the observation from memory after the owner checks it. Stop at the estimate and leave booking manual.
5. Repeat only after reviewing discrepancies. Run ten supervised checks across the providers and include an unavailable ride and a changed pickup. Report the number of matching eligible quotes, false acceptances, correct refusals, missing fields, median and slowest time. A refusal is a separate outcome from a correct quote.

| Trial | Provider | Scenario | Route matched | Class matched | Fare matched | Pickup ETA matched or absent | Elapsed seconds | Stop reason |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| — | — | — | — | — | — | — | — | — |
