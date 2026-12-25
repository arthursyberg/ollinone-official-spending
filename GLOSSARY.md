# Spending Tracker

An OllinOne App where the people of one household see where their money goes, fed by their banks through SimpleFIN. Terms from OllinOne's own glossary (**User**, **Admin**, **Hub**, **App**, **App Data**, **Source**) keep their meaning here.

## Language

**Account**:
A place money sits or is owed, such as a checking account, a credit card or a wallet of cash. It belongs to the one **User** who added it. Never a person's login; that is a **User**.
_Avoid_: Bank, wallet, profile

**SimpleFIN Account**:
An **Account** whose balance and **Transactions** come from SimpleFIN and stay current without anyone typing.
_Avoid_: Synced account, linked account

**Manual Account**:
An **Account** a **User** keeps by hand, for cash or a bank SimpleFIN does not reach.
_Avoid_: Offline account, custom account

**SimpleFIN Connection**:
One **User**'s own link to SimpleFIN, made with a setup token they paste once. It feeds one or more **SimpleFIN Accounts**; a **User** may have several, and nobody else can see or use them.
_Avoid_: Integration, bank login, sync

**Transaction**:
One movement of money into or out of one **Account**. It is either a **Credit** or a **Debit**, and always counts in totals, whatever it was for.
_Avoid_: Entry, record, payment, expense

**Credit**:
A **Transaction** that brings money into an **Account**, as SimpleFIN reports it. A refund, a paycheck and a card payment arriving at the card are all **Credits**.
_Avoid_: Income, deposit

**Debit**:
A **Transaction** that takes money out of an **Account**, as SimpleFIN reports it. A purchase and a card payment leaving checking are both **Debits**.
_Avoid_: Expense, spending, withdrawal

**Category**:
What a **Transaction** was for, from one list the whole household uses. The list starts with ready-made ones, and any **User** can add to it.
_Avoid_: Tag, label, group

**Split**:
Parts of one **Transaction** that its **User** gave other **Categories**. What they leave keeps the **Transaction**'s own, so together they always come to its amount.
_Avoid_: Sub-transaction, allocation

**Receipt**:
A photo or PDF that a **User** added to one of their **Transactions**. Whoever can see the **Transaction** can open it.
_Avoid_: Attachment, document, upload

**Refund**:
A **Credit** that pays back a purchase, a **Debit** of the same **User**, and is linked to it. It still counts as money in, and lowers the total of the purchase's **Category**.
_Avoid_: Return, chargeback, reversal

**Transfer**:
A **Debit** in one **Account** and the **Credit** it became in another **Account** of the same **User**, such as paying a card bill from checking. Both still count; totals name them as moved, not spent.
_Avoid_: Payment, internal transaction

**Net**:
**Credits** minus **Debits** over a period, for the **Accounts** being looked at.
_Avoid_: Spending, savings, profit

**Left to Spend**:
What a **User** can still spend this month: what came in and is still expected, minus what was spent, the bills still to come and what their **Goals** planned to set aside this month, whether that is done yet or not. **Transfers** don't change it. Not **Net**, which looks only at what has happened.
_Avoid_: Safe to spend, balance, allowance

**Recurring Transaction**:
A bill, subscription or paycheck that repeats, found by the App from past **Transactions**, with an amount and date it expects next.
_Avoid_: Schedule, standing order, subscription (only one kind of it)

**Alert**:
Something about a **User**'s own money or connections that the App tells them inside the App, such as a broken **SimpleFIN Connection** or a nearly spent **Budget**. Not the **Hub**'s own **Alert**, which is for **Admins** and about the machine.
_Avoid_: Notification, notice, warning

**Rule**:
A **User**'s own instruction for what to do with **Transactions** that match it, such as giving them a **Category**. Nobody else sees it.
_Avoid_: Filter, automation

**Saved Filter**:
A search for **Transactions** that a **User** gave a name, to open again with the same settings. It changes nothing, and nobody else sees it.
_Avoid_: Rule, view, report

**Report**:
What came in and went out in a period, by month, **Category** and merchant, for the **Transactions** a **User** chooses. It can be compared with another period, saved under a name for only them to open, and exported.
_Avoid_: Statement, analysis, dashboard

**Age of Money**:
How many days money stays with a **User** before they spend it, taking the oldest first, as the average of 30 days of **Debits**. Money moved between the **Accounts** it is about isn't spent.
_Avoid_: Buffer, runway, days of buffering

**Budget**:
A **User**'s plan for what may go to each **Category** in a month, over the **Accounts** they choose. It is either a set of limits or, if they prefer, a plan that assigns all their money to **Categories** first.
_Avoid_: Envelope, allowance, target

**Goal**:
An amount a **User** wants to save, by a date if they set one, and the **Accounts** that count toward it. No dollar counts toward two **Goals**.
_Avoid_: Target, piggy bank, pot

**Possession**:
Something a **User** owns that isn't an **Account**, such as a home or a car. It is worth what they last typed, and nobody else sees it.
_Avoid_: Asset, property, thing

**Net Worth**:
Everything a **User** owns minus everything they owe, across their **Accounts** and **Possessions**. Not **Net**, which is about a period.
_Avoid_: Balance, total, wealth

**Pending**:
A **Transaction** the bank has reported but not settled. It counts at once, and the settled one replaces it.
_Avoid_: Uncleared, upcoming, **To Review**

**To Review**:
The mark on a **Transaction** or **Account** where the App acted on an unsure guess. Correcting it teaches the App; ignoring it holds nothing up.
_Avoid_: Unapproved, pending (a bank's word for a purchase that has not settled)

**Private**:
The state every **Account** starts in: only the **User** it belongs to can see it or anything in it. An **Admin** gets no exception.
_Avoid_: Personal

**Shared**:
The state of an **Account** its **User** has let one or more named **Users** look at but not change, as a separate step after adding it. There is no sharing with the whole household at once.
_Avoid_: Joint (a joint bank account can still be **Private** here), public

**Deleted User**:
The name shown on a **Shared** **Account** whose **User** was deleted from the **Hub**. It stays for the people it was **Shared** with, no longer updates, and nobody can change it. What only its **User** could see is gone, and so are its **Receipts**.
_Avoid_: Former user, orphaned account

**Hidden**:
A **Transaction** in a **Shared** **Account** that its **User** has kept from everyone else. They still see it themselves. What would give it away, such as its **Refund**, is kept from everyone else too; the bank's real balance is not.
_Avoid_: Private purchase, excluded, deleted
