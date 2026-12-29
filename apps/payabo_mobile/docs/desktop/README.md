# Payabo Desktop · Windows x64 preview M5.16

## M5.12 · Trusted local edits

Open **Agent access** and enable **Category suggestions** for a paired client with transaction details and merchant access. Only enable **Allow direct category edits** for a client you trust. This starts off for every pairing. Anyone holding that key can then call `payabo_apply_local_edits` without a second confirmation. Reconnect the client if its tool list is cached.

The tool uses the same batch format and checks as proposals. Each batch succeeds or fails as one. It can apply ordinary labels, create categories and create, edit, pause or resume ordinary category rules. Categories and budget limits require complete account coverage. Budget changes also need direct budget access. This permission gives no account sharing, bank access or money movement. Held funds, transfers, refunds, beneficiary edits, repayment splits and deletions stay outside this tool. Existing proposals remain pending until reviewed.

Expand **Latest edits** under **Agent access** to inspect and undo the last direct batch. Undo restores the previous values together, including prior rules. It expires when a later workspace change or sync is saved. The audit records the batch ID, client, scope, decision, digest and number of changes. Turning off suggestions also removes direct category access. Separate budget and goal permissions remain independent.

## M5.13 · Learning

**Learning** shows a 90-day view by transaction date for the selected accounts. It counts new predictions with a stored original label and treatment. The percentage unchanged is a proxy for accuracy. It excludes old predictions without a baseline. A correction changes the count when the label or treatment differs. The optional stronger evidence switch applies across all accounts to future learned exact matches. It requires consistent corrections in three distinct months. Saved rules and explicit money treatments keep their existing controls.

## M5.14 · Review inbox

**Categorise** groups by account, payee and direction. Use **Strong matches** to find groups with an enabled saved rule or at least three months of consistent evidence. **Needs judgement** keeps weak and ambiguous matches visible. A suggestion for the whole group requires one ordinary label across every row. Open a group, select the suggested label and review the selection before saving. A suggestion never edits the transactions on its own.

## M5.15 · Local questions

Open **Insights → Ask Payabo**. Choose an account and month. Try “Where did my money go?”, “How much did I spend at Tesco last month?”, “Income”, “Refunds” or “Cash flow”. Select a chart row to inspect its entries. “Previous month” keeps the most recent subject and filter. The screen keeps up to eight turns in memory. Changing accounts or the selected report period clears them.

Answers use posted entries, the selected scope and split allocations. Cash flow includes refunds. Transfers and funds held for others stay separate. Coverage depends on imports. For other questions, copy the question to your paired agent or use the existing finding and commentary workflow. No question or data is sent automatically.

## M5.16 · Investments and planning

In **Accounts**, create an investment or pension and record dated valuations. In **Net worth**, review your share, dates, stale or missing values and movement since the prior observation. Remove duplicate manual asset entries if you already tracked the same asset elsewhere. A change in value includes deposits and withdrawals.

Compare your contributions with an illustrative nominal annual rate from −20% to 20% over 1–30 years. Interest is compounded monthly, rounded to pennies, then the contribution is added. Set a target to see the remaining gap. Without holdings you can model from zero. Add missing valuations before modelling existing holdings. Scenarios are temporary, exclude tax, inflation and fees and never update balances or goals. Keep dated savings goals in **Planning** and short-term cash scenarios in **Forecast**.

## Compatibility

Update the desktop, MCP and private helpers together. Existing v2–10 workspaces open without a conversion step. A tracked prediction or the stronger evidence switch uses workspace format 11, which older versions cannot open. Back up the workspace before upgrading. Permissions are unchanged by the upgrade.

## Split a payment

For recurring mobile bills, an agent can propose a rule from a previous debit and a shared device loan. Review the funding account, merchant, first month, device instalment and base airtime. Open the phone icon in **Rules** to edit, pause or remove the rule. Editing an individual payment changes only that bill.

The first eligible new settled payment in each calendar month is split on bank sync or statement import. The original payee and bank account must match. Payabo skips ambiguous matches in the same import, payments below device plus airtime, transfers, refunds, money held for others and months with a linked repayment. A previous loan observation is required. The last device allocation is capped at the estimated amount left, then the rule stops allocating principal. Review the lender balance periodically. Any excess goes to Mobile extras. Itemise calls and roaming manually from the itemised bill.

Saving an automatic rule requires workspace version 9. Update Desktop, MCP and the private bank tools together before use.

In **Transactions**, select the split icon beside a settled cash debit. For a financed purchase you can also use **Accounts → Match repayment → Split payment** on the loan. Check the payee, date and full debit against the statement. Leave **Spending only** selected for an ordinary purchase, or select a loan funded from this account and enter its principal.

Select **Mobile bill** on a blank form to add airtime, extras, calls and roaming. Remove unused lines, including zero charges. Enter only the individual charges once. If the provider collects the device and airtime separately, match the standalone device debit as a normal repayment instead. Never apply a bill to earlier months without matching evidence.

Choose up to 12 distinct spending categories. **Save split** becomes available when the positive amounts exactly match the debit. Each allocation affects this entry only. Click the transaction again to edit or remove the split. Use the regular repayment form for interest, fees or a matching credit card payment.

The bank history keeps the full payment. Only expense lines enter spending. Principal reduces the estimated outstanding amount for payments after the latest dated balance. The recorded balance and recorded net worth still use lender observations. Reversed or changed bank entries stop contributing their old allocations.

Saving the first split upgrades local data and subsequent backups to workspace version 8. Use a split-compatible build for Desktop, MCP, bank setup and daily sync. Older builds cannot open version 8.

## Insights

For a cross-account monthly summary, select a paired agent in **Insights → Settings**, enable **Allow insight summaries across accounts** and save. The permission covers the current account set only. Choose **All accounts → Reports**, select a month and preview the summary before sharing it. Review a returned draft from the report or in **Commentary**. The separate summary permission does not change the accounts available to transaction search, editing or budget management. Disable the option and save to end this permission.

Open **Insights** and choose All accounts or one account. Use **Refresh** to calculate a local snapshot from existing records. This does not contact your bank. Choose a month to save a dated report. **Overview** lists open items, **View all findings** includes reviewed and informational items, and the expandable section below the briefing retains the previous merchant and spending analysis.

- Open a finding to see the inputs, calculation and available supporting entries. Mark reviewed acknowledges that version. A later material change can reopen it.
- **Health** shows recorded wealth, available cash, reserve gaps, the 30-day outlook and missing observations. A stale value can affect the recorded position. A missing everyday balance prevents an available-cash total. Space balances contribute only once. Linked allocations use the current split policy.
- **Reports** shows posted cash flow, exclusions and comparison with current monthly budgets. The chart's income excludes identified refunds. Net flow includes them. Check which transfers, repayments and non-income receipts have been identified before relying on a total. **Print preview** saves an unencrypted HTML copy to a new location you choose. Open the copy locally and press Ctrl+P. Kept commentary is optional.
- **History** compares snapshots and preserves earlier explanations. New imports and corrections can revise earlier calculations. Current ownership, category mappings and budgets apply to recalculations. Missing statement periods and stale balances limit comparisons.
- **Settings** controls automatic calculations, monthly close, thresholds and agent preferences. By default Payabo calculates after saving or syncing and on the next launch. It does not call an AI provider. By default the spending alert requires both a £25 increase and 20% above the three preceding complete months. Feed coverage is estimated from the first recorded entry and last sync. A zero baseline uses the cash threshold alone.
- For optional commentary, choose a paired agent with patterns permission and enable drafts. Save, open a finding, then preview and confirm the share. Additional balance, planning and account permissions may be required. Ask the agent to list shared findings, read the selected calculation and submit a draft with cited figures. **Commentary** lets you keep or dismiss it. Follow-up copies a request for your agent. No funds move.

Shares expire within 24 hours. Saving settings, changing workspace data or revoking the grant invalidates earlier access. Enabling details cannot override a missing account or transaction grant. An agent may send shared information to its provider. Revoke an active share in Settings. Revocation cannot recall information already received.

Use matching M5.11 desktop, MCP and bank helper builds for automatic report refresh. The protected journal is separate from the workspace. Encrypted portable backups include history and kept commentary. Restoring revokes grants and excludes pending drafts and active shares. Clearing the workspace clears the local journal. Keep backups and printable copies private.

## Accounts and borrowing

Use **Tax liability** for an estimated amount still owed. Record a new dated amount when the balance changes. Categorising historic instalments does not reduce this estimate a second time.

When daily Starling Space balances are enabled, **Accounts** lists each Space separately. Their reported balances count towards assets but are excluded from everyday forecast cash. The main account uses its cleared balance, so pending transactions can cause differences from the bank's available total. Linked goals show how one Space is allocated without adding more assets. Changing either linked goal pauses automatic allocation.

1. Open **Accounts → Add account**. Choose the account type. Older bank accounts remain current accounts. Record full values and set your ownership percentage under **Edit terms** or **Ownership & details**. Use 0% to track a balance outside personal wealth. Keep funds held for others in Beneficiaries. Avoid duplicating items in the older manual Net worth list.
2. For loans enter the outstanding amount as positive, standard APR, monthly payment, due date and funding account. A mortgage can link to a property. **Simulate payoff** compares estimated monthly payments and interest, using APR divided by twelve and no new charges.
3. For a card, choose **Import card CSV** on that card. Use one GBP account per file with the full period, dates, merchants and signed amounts or debit and credit columns. Confirm signs, opening and closing debt. Mark payments separately from refunds. The importer checks totals, dates, overlaps and adjacent balances. Card PDFs and live lender connections are outside this release.
4. Choose **Match repayment** on the borrowing or receivable. Select the settled cash entry, then confirm any card credit or interest and fees. Estimates use the preceding debt reading and one month of interest. Verify against the lender. Choose **Link credit** when a missing card statement arrives. **Undo** restores the previous treatment. Original postings remain intact.
5. **Net worth** reconstructs twelve month ends with current ownership, latest known balances and beneficiary reserves. Typed assets retain a dated history. Older manual items retain one dated value each. Imported monthly statements provide closing balances where bank readings are missing. Forecasts require current available cash.
6. Planned payments from a funding account appear in bills and forecasts. Match previous payments to distinguish them from other repeating charges. Transactions and future commitments use full amounts even on shared accounts. Review incomplete histories, stale dates and unmatched payments. Share each new account explicitly under **Agent access**.

## What to review

- **Bank feeds → Connect or refresh Monzo** imports GBP transactions and the main available balance excluding Pots. Use **Refresh Monzo balance only** to update a linked account without importing activity. See `monzo-owner.md` in the private package. Under **Agent access**, share each account separately. Statement accounts with a matched statement identity and closing balance can join an existing pairing.

- **Overview** shows the latest available bank reading, personal cash flow over six months, missing beneficiary links and the review queue. Select a month to inspect its transactions. **Transactions** totals every matching row, including transfers when visible.
- **Merchants** groups personal purchases by account, keeping original labels available. Select a group and then a transaction to change the account-specific display name. Clear it to restore the original. Suggested names never authorise a category change.
- **Bills & income** separates current forecast items from possible and historical repeats. Three observations are needed. A skipped cycle, a second amount at a merchant or a shifted billing date can still produce a candidate. Inspect evidence before relying on a suggestion.
- **Beneficiaries** shows the complete statement through the selected date. The monthly selector filters the breakdown by category and the rows below it. Without an opening, movement is the net change in recorded activity.
- **Planning → Categories** opens the [stock catalogue](categories.md). Select a category to budget for it or create your own category or subcategory. In **Categorise**, choose **Browse categories**. Parent limits include children. Limits repeat monthly across accounts. Agents with category suggestions and all accounts in scope can propose categories and budgets in one batch. Planning reads require separate permission.
- **Bank feeds → Set up daily sync** is available with a mapped direct account and the matching private helper. Only enter a token in that helper. See the private owner's guide for storage, retries and removal.

Payabo works offline without registration. Unpack the ZIP into a new folder and open **Payabo.exe**. Keep the DLL, data folder and **PayaboMcp.exe** together. The preview is unsigned. Use a supported Windows x64 machine with the Visual C++ runtime installed.

## Try it in five minutes

1. Choose **Import statement**, select [starling-example.csv](starling-example.csv), name the account and review the figures. Only **Import transactions** saves the changes. Use a separate test workspace or account for the example.
2. In **Overview**, select the example account. Its 13 entries give £4,800.00 in, £2,229.95 spent and £2,570.05 net. The £90 internal transfer stays visible and has no effect on these figures. Net cash flow measures movement during the selected period. It cannot tell you your bank balance.
3. Select December 2026. Spending should be £1,171.53. Choose **View all**, search for Orchard and open the transaction. Change its category to Dining. Choose whether to update just this transaction or set a merchant rule for matching names across all accounts. Individual corrections win. The original category remains available.
4. In **Planning**, add a monthly £100 Dining budget. With only the sample and that correction, December has £67.05 remaining. Add a savings goal and enter progress manually. These actions never move money.
5. Close and reopen Payabo offline. Try importing the same statement to the same account. Payabo will flag the repeat. **Accounts** shows import history and merchant rules.

## Try the financial dashboards

For a six-month walkthrough, import [insights-example.csv](insights-example.csv) into a separate demo account. It has 85 synthetic entries from July to December 2026. Choose the demo account in each view. Historical figures are fixed. Recurrence detection uses today's date, so old activity eventually stops producing future estimates.

- **Insights** shows monthly spending, merchants, weekday patterns and potential repeats. Select a merchant or month to review evidence. The example has £9,707.14 gross spending and £5,930.36 net cash flow. Look for the £118 Orchard payment and two £4.90 Park Café charges. A match is a reason to review the entry. Payabo leaves it unchanged.
- **Transactions** includes filters for dates, amount and direction alongside merchant and category search. Correct transfers and refunds first. Income is an estimate based on other credits.
- **Bills & income** shows upcoming dates, repeated income, price changes and likely subscriptions. Select an entry to see its history. Three similar observations are needed. A repeated payment does not prove a mandate exists. This calendar cannot confirm what a bank will collect.
- **Net worth** combines all accounts. Use **Record balance** to enter settled and available amounts. Add dated assets and debts separately. Avoid double-counting bank balances, savings or loans. A missing balance leaves the total incomplete. A stale balance still contributes to recorded net worth. Update it before relying on estimates.
- **Forecast** uses the selected accounts. Choose **Model a scenario** to set a horizon, opening amount, everyday costs per day, reserve and extra expense. Automatic estimates need a recent available balance per account, four weeks of history and recent activity including a debit in the trailing window. Explicit inputs let you explore a scenario with incomplete history. Check the lowest projected balance before the next income date. Assumptions are temporary. Estimates exclude unknown costs and cannot establish affordability.
- **Planning** retains monthly budgets, goals and a separate next-month exercise where you choose the bills to include. It shares the recurring-payment engine with Forecast.

## Add your own activity

**Import statement** reads one GBP account at a time. Choose a file on this PC, confirm the destination, then check the dates, money in, spending, skipped matches and individual rows. Cancelling discards the preview and any new account. Existing agent permissions stay unchanged.

- **Barclays CSV** recognises Date, Account, Amount, Subcategory and Memo. An optional Number column is ignored. The memo supplies the transaction description. A fingerprint of the account column links later files, with only the last four characters suggested in the account name. A transfer label alone does not establish who owns the other account.
- **Barclays monthly PDF** recognises the UK current account layout with a statement date, previous statement date, account details and an At a glance summary. Import one file at a time in either date order. Payabo follows the transaction table across pages and retains PayPal merchant names printed on a second line. It checks the period, running balances, credits and debits against the summary, excluding future charge notices. The preview identifies missing periods. Overlapping periods and inconsistent adjacent balances stop the import. Closing figures belong to the statement period and do not establish today's available balance.
- **Starling CSV** recognises Date, Counter Party and Amount (GBP). Type and Spending Category help identify transfers and categories.
- **Other CSV files** can use commas, tabs or semicolons. Choose the date and description, a signed amount with negative debits or separate money in and money out columns, and an optional category. Use UK day/month/year or ISO year-month-day dates. The file must have unique column headers and use UTF-8 or Windows-1252. The limits are 5 MiB and 25,000 transactions.
- **Text PDF** uses the offline PayaboPdf reader. Use an unlocked GBP statement up to 20 MiB and 100 pages, with a date and description followed by a signed amount or separate debit and credit columns. Use one transaction per line and visible headings on each transaction page. Look for a pound sign or GBP on the statement. Running balances are compared where available. Check the entire preview against the original, especially wrapped descriptions, missing dates and amounts. An unrecognised layout, image scan or failed reconciliation needs a CSV or another text export. No OCR is performed. PDF descriptions can differ from CSV memos, so avoid importing the same period in both formats.

Build the standalone Windows PDF reader with `dotnet publish tool/statement_pdf/PayaboPdf.csproj -c Release -o build/statement_pdf` before running the PDF integration tests. The desktop packaging script bundles it next to Payabo.exe. The reader uses PdfPig 0.1.16 under Apache 2.0. The PDF and extracted text pass through local memory. Payabo never edits the selected file.

Use **Accounts** to add another account. Check the destination before importing. A repeated statement is rejected for that account. When exports overlap, Payabo matches by date, normalised merchant and signed pence, accounting for repeated purchases. Tick a match only if it is an additional purchase. Review the totals before saving. A changed merchant or date may require manual review. Use **Add transaction** for cash and other missing activity.

**Transactions** also lets you correct transfers and label refunds. Credits include refunds. Spending counts gross debits and excludes internal transfers. Use **Planning** for monthly category limits across accounts and a next-month scenario. Review estimated bills based on at least three recent matching payments. Enter the opening balance, other debits and expected credits. Avoid entering a selected bill twice. Incomplete statements can miss bills. The forecast is an estimate.

## Review uncategorised activity

Open **Categorise** in the sidebar or **Transactions → Needs categorising**. The queue covers all months for the selected account. It groups settled Payments, None and other missing labels by account, normalised payee and direction. Unknown payees stay separate. Existing corrections, identified transfers, refunds, pending items and reversals stay out of the queue. Add a manual transaction with its category blank to review it later.

1. Search for a payee or choose **Repeated amounts**. Open a group and enter a category. When past corrections for the same account, payee, direction and exact amount agree, you can reuse the suggested label.
2. The newest entry starts selected. An amount chip selects every matching amount in that group across all months. **All** selects the entire group, including varying amounts. Both replace the selection. Tick or untick individual rows as needed. Equal amounts alone cannot establish a subscription.
3. Use **Own account transfer** only after checking ownership. Matching credits currently labelled Income are shown separately and default to unchecked. Transfers are excluded from spending, income and the current recurring forecasts. Keep household contributions in an ordinary category if you want them included in your outgoing budget. Use **Refund** for verified refund credits.
4. Check the dates and totals, then choose **Review changes → Apply changes**. The edit affects only selected entries and keeps original imported values. **Undo last update** is available on this screen until you leave or the workspace changes. Use **Transactions** for later corrections.

## Learning and beneficiaries

For one person across several banks, choose held categories by bank under **Edit beneficiary**. Keep at least one category on the primary bank. Skip all categories on a secondary bank to remove it. To join existing records, open the person to keep and choose **Combine with**. The accounts must be distinct. Both openings must be unknown, or both must have the same date and reserve setting. Payabo adds compatible openings. Check the combined preview before saving. A pending proposal that creates a separate record can also be combined during review.

Each entry identifies its bank. Totals, the running statement and the opening cover all linked banks even when one bank is selected. The month selector filters the bank breakdown. The combined reserve is counted once in forecasts that include every linked bank. Single-bank forecasts exclude pooled reserves. Agents can see the combined statement only with permission for every linked account. A combined record upgrades the workspace to v6. Update the daily helper alongside the desktop and MCP host before saving.

Open **Learning** after an import. Payabo groups human corrections with the same account, payee, direction, original label, category and treatment. A pattern needs three different calendar months. Amounts in a cluster are within 5% of its lowest amount. The initial range covers the observed amounts and at least 3% either side of the middle amount, rounded outwards. The initial day window adds two days either side of the observed calendar dates.

Choose **Review pattern** and set inclusive amount and day bounds. Wider rules start in review mode. Matching the account, payee, bank label and direction earns 40 points, amount 30, day 20 and at least six months of history 10. This measures fit. Automatic mode needs 90 points, both conditions, no competing pattern and no conflicting decisions. A near miss can appear for review when the amount fits or the timing fits and the amount is within 10% of the range. An unrelated amount stays out. Exact and explicit variable rules retain priority. Pausing a pattern affects only its wider matches. Correct older activity explicitly. Automatically labelled entries never become training examples.

Open **Beneficiaries** and select **Add beneficiary**. Use different held categories for each person and payment route. Link each category once per bank account. Choose **Expense** for property costs and **Receipt or payout** for other labels. Incoming money adds to the running balance. Each payout or expense reduces it once. For an indirect payout, count a single leg. The statement can show a prior receipt within 35 days, including the same day. This is a timing association. Select a row to correct its transaction. Filter by role or through date without changing history.

With no opening, the displayed movement may omit earlier receipts, payouts or expenses. Choose **Edit beneficiary** to enter the amount held at the start of a known date. Entries on that date count. The optional **Deduct positive balance** setting reduces the personal forecast opening and net worth by positive reconciled balances. Negative balances cannot cancel someone else's reserve. The recorded bank amounts remain intact. Avoid adding the same liability as a manual debt or scenario reserve. A custom forecast opening must already allow for other people's funds.

**Agent access** updates when proposals arrive. Use **Review suggestion** in the page header for a single proposal or open the suggestions queue for multiple proposals. Payabo checks for local updates every three seconds while open. The proposal may link existing held categories and set expense labels after one explicit decision. Only the desktop user can reconcile an opening or enable a reserve. Learning includes a weekly review reminder, an agent prompt and **Mark reviewed**. No external schedule runs unless you configure one.

## Automatic categories and transfers

Choose **Held for others** for money collected or paid on another person's behalf. Payabo keeps the transaction visible and leaves the reported bank balance unchanged. Personal spending, income and recurring forecasts exclude these entries. An opening balance or net worth calculation can still include money you hold for others. Record any onward payment separately.

Open **Rules** to review what Payabo has learned from your saved corrections. A single correction can teach an exact match on the account, payee, direction, original bank category and amount. Payabo ignores differences in case and repeated spaces. Conflicting decisions pause learning for that match. Automatic results do not teach new rules. Existing history stays as recorded.

Review the matches and choose **Edit rule**, **New rule**, the on/off switch or **Delete rule**. A blank amount explicitly covers all amounts for that payee, direction, account and original category. This replaces learned amounts for that combination. Explicit exact rules take priority even when paused. Deletion suppresses learning for the deleted match. You can still save a replacement. The older all-account merchant rules in **Accounts** remain separate and can affect history.

Rules run locally on new posted imports, entries that settle after pending status and manual entries without a specific category. Opening Payabo does not contact Starling. Update via the current **Starling Owner Setup** helper, save the import and choose **Bank feeds → Reload local updates**.

For help from an agent, turn on **Category suggestions** under **Agent access** for a pairing with merchant and individual transaction permissions. Refresh suggestions after the agent submits a batch. **Review changes** shows affected entries, amounts and proposed rules. **Approve all** is a single decision for the whole batch. To change the selection, reject it and ask the agent for a revised batch. Revoking or disabling the permission clears pending suggestions.

## Protect, recover and upgrade

Windows protects financial records in `%LOCALAPPDATA%\Payabo\Desktop\payabo.db` under the current user. The database structure and record counts can be visible. Software running as you may read your data. Use one editing window. Reopen after a stale-write warning. There is no automatic cloud backup.

- In **Local data**, choose **Create backup** and a new local .payabo file. Payabo verifies the encrypted file before displaying a unique recovery key. Save that key separately in a password manager. Neither Payabo nor AONIK can recover it.
- **Restore backup** works with the file and its matching key. Back up the current workspace first. Disconnect feeds, review account and transaction counts, then confirm replacement. Pair agents and map feeds again after recovery. A wrong key or damaged backup leaves the current workspace unchanged.
- For an upgrade, create a backup, close Payabo and the MCP host, unpack the new release separately and verify accounts and totals before retiring the old version. Payabo reads v2 through v7 workspaces. Beneficiaries, review preferences and contextual policies require v5. Account profiles require v7. Use matching M5.10 or later builds of the desktop, MCP and Starling helpers. Never downgrade an active database in place.
- The first preview used statement.v1. Payabo offers to import it, reopens the new database and compares the row count and net before offering removal. If you retain the original, avoid importing it a second time.
- **Clear workspace** revokes agent grants and removes active accounts and plans after confirmation. It retains access audit records, previous preview snapshots, exports and backups. It cannot erase remote history or guarantee forensic deletion. If a database cannot open, preserve the entire data folder before recovering to a fresh location.

## Pair a personal agent

**Require desktop approval** starts on for each pairing. Turning it off in **Agent access** trusts that client to present and return one user decision for each proposed local batch. Anyone controlling the pairing in a compatible client can return a decision. Keep it on for untrusted clients. Confirmation expires after ten minutes and covers the exact proposal and any selected beneficiary combination. Cancel, timeout or changed evidence leaves the proposal pending. Desktop review remains available. This setting grants no bank, account-sharing, payment, opening or reserve permissions.

In **Agent access**, select **Pair agent**, name the client and choose one account or **All current accounts**. Leave optional permissions off for summaries only. Enable merchants and balances for forecasts. Select individual transaction details for search. Plans require all current accounts and include manual assets and debts when balances are allowed. Existing keys retain their original tool set. Pair again to opt in to the new tools. Configure the trusted client to launch the displayed absolute path to PayaboMcp.exe using stdio, with no arguments. Inject the one-time displayed key into that child process as `PAYABO_MCP_KEY` through the client's private secret store. Never put it in chat, shell history or source control. The host opens no listening port. A client may forward results to an external model.

Ask “How much did I spend in December 2026?” The example should yield 117153 pence. The agent reads only saved local activity. Refresh bank data in Payabo first. Review **Recent access** and use **Revoke** to block subsequent requests. Already shared responses cannot be recalled.

See the [64-tool MCP reference](agent-tools.md) for the exact names, arguments, access requirements and example questions. The server has no bank commands, arbitrary SQL or payments. The local audit keeps up to 1,000 entries and displays the latest 30.

## Optional bank feeds

**Private Starling owner feed** — Choose **Bank feeds → Open owner feed** and select a .payabofeed export created under this Windows profile. After mapping, the independent owner process can update the saved data using --sync or --watch. Click **Reload local updates** in Bank feeds to see external changes. Disconnect and stop the process to end refresh. The private connector is separate from the customer ZIP. Payabo never asks for Starling credentials. A direct customer OAuth integration requires separate approval. See the [Starling developer FAQ](https://developer.starlingbank.com/faq).

**Plaid via AONIK** — Use only a trusted, configured deployment. Before launching, set PAYABO_AONIK_URL to the HTTPS API base, PAYABO_TENANT_ID to your tenant and PAYABO_AUTH_CLIENT_ID to its registered client. The deployment must support the existing Payabo sign-in flow, enable Personal Finance and configure Plaid Hosted Link and Transactions. Keep provider secrets on the server. Use a sandbox tenant during evaluation.

1. Select **Sign in to AONIK**, verify the displayed host and tenant, then use your Payabo account. Leaving Bank feeds closes the desktop session.
2. Select **Connect bank**, review the disclosure, authorise in the system browser and return to **I finished in the browser**. Use sandbox credentials only in sandbox. AONIK retains linked accounts and transaction history and may refresh in the background. Local CSVs and plans stay on the PC.
3. Select **Refresh & review** for the GBP account. If access expires choose **Reconnect**. A failed refresh leaves the last saved local view available.
4. **Disconnect** revokes the AONIK connection for its linked accounts. **Forget locally** removes only the association on this device. Signing out or forgetting locally leaves the server connection active. Disconnecting preserves imported history. Manage remote deletion separately with the service operator.

**Mapping and switching** — Back up first. Map the feed to the corresponding local account. If switching providers, disconnect the earlier feed first. Choose the first day covered reliably by the new feed. From that day, Payabo excludes previous imported sources for that account and keeps manual records. Earlier history remains. Review the number excluded and the spending change before saving. A partial feed can understate spending. Use CSVs only before the active cutover date. Pending and reversed entries do not count as spending.

## Build and verify from apps/payabo_mobile

Install Flutter and Visual Studio Windows C++ tooling. Run these commands in PowerShell.

```powershell
flutter pub get
flutter run -d windows -t lib/main_desktop.dart
flutter test test/desktop
.\tool\build_desktop.ps1
```

The script creates build/Payabo-Desktop-M5.16-x64.zip. The optional -PrivateOwner switch builds a separate Starling-Owner-M5.16-x64.zip for the owner's private use. For a developer-only demo of the private owner path, use a new output filename.

```powershell
dart build cli -t bin/starling_owner.dart -o build/owner --verbosity=warning
.\build\owner\bundle\bin\starling_owner.exe --demo "$PWD\build\demo.payabofeed"
dart run tool/desktop_probe.dart "$PWD\build\windows\x64\runner\Release\PayaboMcp.exe" "$PWD\build\owner\bundle\bin\starling_owner.exe"
```

The synthetic demo includes £32.60 settled and £4.30 pending. The probe uses isolated temporary data. An independent owner with suitable Starling developer access can use --sandbox with STARLING_SANDBOX_TOKEN or --own-account with STARLING_OWNER_TOKEN for their own account only. Supply a read-only credential privately to the exporter process, never to Payabo or another person. Use only account, transaction and balance read permissions. With no balance permission, add --transactions-only. The first export requests GBP default-category changes since 365 days ago. Mapped updates overlap the previous successful refresh by two days. Confirm coverage against your statements. Revoke that access separately at Starling.

Open Sans comes from [Google Fonts](https://github.com/google/fonts/tree/main/ofl/opensans) under the SIL Open Font License included as OFL.txt. Branding uses the existing Payabo design system and web favicon.
