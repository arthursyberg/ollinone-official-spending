# Spending

An App for [OllinOne](https://github.com/arthursyberg/OllinOne) Hubs that shows each person in a household where their money goes.

![The Overview: what is left to spend this month, day by day, where the money went, and the bills and paychecks coming up](apps/spending/screenshots/overview.png)

(The household in the pictures is invented.)

## What it does

- **Left to Spend**: what you can still spend this month, with the bills to come and your savings already taken out.
- **Accounts that stay up to date**: balances and purchases arrive from your banks several times a day. Cash, or a bank that can't be reached, you can keep by hand.
- **Categories**: purchases are sorted by themselves, and Spending learns when you correct one.
- **Bills and paychecks**: found from what repeats, with what is coming up and a warning when one is missing or costs more.
- **Budgets, Goals, a forecast, Net Worth and reports**, which you can save as CSV or PDF.

It is made for a computer, not for a phone.

## Who can see your money

Only you. Every Account starts out Private, and an Admin of the Hub can't see it in Spending either. If you want to, you can share an Account with somebody by name: they can look at it, but change nothing, and you can still hide single purchases in it from them.

Everything is stored and worked out on your own Hub. The only outside service that Spending contacts is SimpleFIN, to ask for your balances and purchases. There are no ads, and nothing is sent to us or to an AI service.

## What you need

- A Hub running OllinOne, and an Admin to install Spending.
- For your banks to come in by themselves, an account at [SimpleFIN Bridge](https://bridge.simplefin.org). It is a separate service that reads your banks and charges a small fee of its own. It can't move money. Check there first that it has your bank. Each person connects their own banks, with their own setup token.

## Installing it

1. As an Admin, open the Shop on your Hub and choose Spending. It is marked as not reviewed, as every App from the Community Source is.
2. Fill in the time zone most of you live in, such as `America/Chicago`, and install it. Everyone can change their own later.
3. Open Spending. You are signed in already, as Apps on a Hub use the Hub's own sign-in.

## Connecting your banks

1. In Spending, choose "Connect SimpleFIN", then "Open SimpleFIN in a new tab".
2. Sign in there, or make an account, and add your banks.
3. Make a new setup token at SimpleFIN and copy all of it.
4. Paste it in Spending. It works only once.

Your Accounts and as much of their history as your banks give out then come in by themselves. If a bank stops working later, Spending says which one and what to do.

## If you stop using it

You can disconnect SimpleFIN in Spending and keep what is there. When an Admin uninstalls Spending, the Hub keeps its data until an Admin purges it, so installing it again brings everything back. When somebody is deleted from the Hub, Spending erases what is theirs, except Accounts they shared, which stay for those they were shared with.

## Something is wrong

[Open an issue](https://github.com/arthursyberg/ollinone-official-spending/issues). Leave out names, amounts and SimpleFIN tokens, as anyone can read it.

## Working on it

[`AGENTS.md`](AGENTS.md) has the commands and the layout, [`GLOSSARY.md`](GLOSSARY.md) the words used here, and [`docs/`](docs) the decisions and the look. Spending is licensed under MIT.
