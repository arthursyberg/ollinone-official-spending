# Its own look, led by Left to Spend

Spending looks like itself, not like the Hub or Calendar. Each OllinOne App should have its own feeling, so the plan to reuse Calendar's look is dropped. The look is Pop, set down in `docs/look.md`.

The Overview leads with Left to Spend, because what people most want from a money app is what they can still spend once bills are covered. Net stays on the Overview and stays the main number for any period, as ADR 0002 says. Left to Spend relies on the App's guesses about bills and paychecks, so it is marked as an estimate and always opens the sum behind it. Showing what is left can tempt people to spend it all late in the month, so bills and savings come out first and it is shown per day.

## Considered Options

- **Calendar's look**, so that the Hub feels like one place. Rejected: Apps should feel individual, and Calendar itself is to be redesigned.
- **Net as the Overview's main number.** Rejected there: it says how the month has gone, not what is still possible.
