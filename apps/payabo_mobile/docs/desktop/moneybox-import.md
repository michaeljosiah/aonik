# Moneybox statement import – local-first preview

## Use
In Net worth → Investments & pensions → Import Moneybox PDF statements, select local unencrypted Moneybox statements. Preview the product, date range and closing value, then confirm once. The Moneybox reference is hashed locally; no original documents, credentials or personal identifiers are retained in source. A notice account has no printed reference, so confirm it represents the same account. Existing manual Moneybox valuations are blocked to avoid accidental double counting.

The importer reconciles opening value, contributions, withdrawals, transfers, and the provider-reported after-charge earnings to the closing value. It checks holdings against the closing value where provided and sequential cash balances against dated debits/credits. A statement's cash balance is not the investment valuation. Bonuses and other components of reported earnings are displayed separately, not added again. Only date-stamped valuations are plotted; there are no inferred monthly market values. Repeated identical periods are skipped; conflicting observations fail closed; overlapping periods are never summed. Imported cash rows stay separate from the bank transaction ledger.

## Privacy and access
Workspace schema v12 stores provider statement snapshots and their cash rows in the existing encrypted local workspace. Earlier readers fail safely rather than silently discard the data. Notice savings and pension/investment balances are excluded from safe-to-spend cash. A backup and matching desktop/MCP builds are required before upgrading the installed app. The owner approves PDF selection and import in the UI. New accounts are not automatically granted to agents.

Read-only MCP tools:
- payabo_get_investment_overview (existing balance permission; shared account filter)
- payabo_get_investment_holdings (details and balances; explicit shared accountId)
- payabo_get_investment_transactions (details and balances; explicit shared accountId, paginated)

## Limits and next increment
The PDF's text descriptions can wrap over page boundaries. Numeric cash rows reconcile but descriptions are flagged for review; no automatic buy/sell categorisation, matching of bank transfers, performance calculation using those labels, or goal credit. The view shows opening/closing observations, provider-reported earnings and holdings and browsable recorded cash activity. Extended valuation time series require additional actual dated snapshots or an authorised market-data source. Build a human-reviewed reconciliation of contributions and bank transfers next, with an import-proposal tool accepting only owner-selected files; do not expose arbitrary filesystem paths. No trading or payment capabilities.

Synthetic fixtures contain no personal data. The private check CLI accepts source file paths supplied explicitly on the owner machine and reports only counts and reconciliation checks; do not commit the user's PDFs or extracted rows.
