# Monzo Direct for Payabo Desktop M5.10

For your own UK personal or joint GBP account. Install the Desktop and Private folders side by side. The private helper also handles Starling. No AONIK or Plaid account is required.

1. Resolve any outstanding category or budget proposals first. Workspace changes require the proposing agent to cover all accounts.
2. Select **Bank feeds → Connect or refresh Monzo** or run **Monzo Owner Setup**. The private helper accepts `StarlingSetup.exe --monzo`.
3. Sign into [Monzo developer tools](https://developers.monzo.com/), approve access in your Monzo app and use the API Playground access token immediately. [Monzo limits older history after five minutes](https://docs.monzo.com/#list-transactions). This importer requests 365 days. A 403 on transaction history offers an optional 89-day retry with `SHORT`. For six months of analysis, reauthorise instead.
4. Paste only the token into the hidden local prompt. Treat the token as sensitive because it can carry wider permissions. Payabo reads accounts, balances and transactions from api.monzo.com, uses the token for one run and never saves it. Keep it out of chat, scripts and command arguments.
5. Enter the list number. Check the returned dates and counts against Monzo. Type `SAVE` to keep the import or press Enter to cancel. This creates a separate local account on first import. Avoid importing the same account through another provider. Repeating setup updates matching transaction IDs. A later full import can extend a shorter one.
6. Select **Reload local updates** and choose the Monzo account. Imports use UTC creation dates. Pending and reversed items stay outside posted spending. Monzo refreshes are manual. Payabo uses [Monzo's available main balance](https://docs.monzo.com/#read-balance) for both the recorded account value and available cash. Pots are excluded. Pending authorisations can affect this figure.

## Refresh the balance alone

For a previously linked account, choose **Refresh Monzo balance only** or run `StarlingSetup.exe --monzo-balance` in the private folder. Use a fresh token, select the linked account and check the amount. Type `SAVE` to add the observation. This leaves transaction history, the activity import timestamp and agent access unchanged.

## Comparing transfers

Saving leaves agent access unchanged. To compare accounts, go to **Agent access** and choose **Share Monzo** on the intended pairing, then confirm. Review all permissions shown. Individual transactions can reach an online model. Revoke the pairing to remove access.

With details, patterns and category suggestions enabled, ask the agent to use `payabo_find_transfer_matches` with both shared account IDs and a date range. Matches use opposite signed amounts within two days. Multiple possible credits or debits are flagged. Inspect payees and subsequent Monzo purchases independently. Amount and timing alone cannot establish who benefited. No transaction or rule is changed by the search. Review any proposals in Payabo.
