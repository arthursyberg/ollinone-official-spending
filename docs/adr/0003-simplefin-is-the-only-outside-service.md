# SimpleFIN is the only outside service

The App contacts SimpleFIN and nothing else. Categories are worked out on the Core, by built-in merchant matching, rules and earlier corrections, and no AI service sees anyone's money. Exchange rates and investment prices are not fetched either: each currency has its own totals, and an investment is worth what SimpleFIN says it is.

## Considered Options

- **Fetch exchange rates and stock prices** from a public service. Rejected: it would tell an outsider which currencies and investments a household holds, for features the App can do without.
- **Categorize with a hosted AI model.** Rejected: it would send every purchase outside the Core.
