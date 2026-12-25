# Every credit and debit counts

Totals include every Credit and Debit exactly as SimpleFIN reports it. Nothing is left out for being a transfer, a card payment or a refund, so a total can always be checked against the bank's own list and never depends on the App's guess about what a Transaction was.

The cost is that paying a card bill appears as a Debit from checking and again as a Credit to the card, on top of the purchases themselves, so money in and money out each come out higher than what was earned or spent. The difference between them, the net, stays correct when both Accounts are included, so it is the main number wherever a period is totalled. (The Overview leads with Left to Spend instead: see ADR 0004.) Beside it, money in and money out each say how much was moved between the User's own Accounts and how much was not, so people still see the spending figure they expect.

## Considered Options

- **Leave transfers and card payments out of totals**, as most money apps do. Rejected: a wrong guess would silently drop real money from a total.
