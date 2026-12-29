# Private Starling owner connector · M5.10

This standalone Windows executable is for a developer accessing their own account. Keep it separate from customer packages. The private connector uses a personal credential and has no customer OAuth flow. Review the [Starling developer FAQ](https://developer.starlingbank.com/faq) and [API documentation](https://developer.starlingbank.com/docs) before connecting. This preview has been verified with simulated responses and synthetic local data. Live access depends on your account and permissions.

## Daily Space balances

With daily refresh enabled, use **Bank feeds → Starling Space balances → Enable**. Include `space:read` on the private token. The helper supports `--enable-spaces` and `--stop-spaces`. **Sync now** and the daily task use the same linked account. Pausing Space balances retains previous observations and leaves the main and Bills activity settings alone.

The importer checks the main effective balance plus all Space amounts against the bank's total effective balance. An incomplete or mismatched snapshot fails without overwriting Space history. Each listed Space becomes a savings account. Renames preserve history, a missing Space receives a zero observation on a reconciled refresh and new accounts require separate sharing. Balances do not import extra transactions. The existing Bills activity feed remains separate.

## Private Windows setup with Codex

Use this path for your own bank account in a fresh Payabo workspace or to refresh the same linked account. Unpack the private archive into **Private** and the matching desktop archive into **Desktop** in the same parent folder. The **Starling Owner Setup** helper is built from `tool/starling_setup.dart` and ships only in the private package. Use M5.10 or later for account profiles and repayments. The helper and Payabo run under the same Windows profile.

1. Open **Payabo Desktop** once to initialise the workspace. Leave it on **Bank feeds**.
2. Sign in to the [Starling Developer Portal](https://developer.starlingbank.com/personal/token) yourself. Link your own bank account and create a personal access token. Select only `account-list:read`, `balance:read` and `transaction:read`. Keep it private. Never send it to another person or agent.
3. From Windows Start, open **Starling Owner Setup**. Use the hidden prompt in that window only. Press Enter, then select a GBP account using its list number. The helper reads the selected main balance and requests up to 364 days of activity directly from Starling. Spaces balances are excluded. Review the date and counts. Type `SAVE` to import or press Enter to cancel.
4. Type `PAIR` at the next prompt to grant Codex access, or press Enter to skip. Pairing allows summary reports, named patterns, individual transactions and balances on one account. Codex can send tool results to its model. The grant excludes workspace planning, net worth and payment actions.
5. In Payabo, choose **Bank feeds → Reload local updates**. Review **Insights**, **Bills & income** and **Forecast**. Check the grant in **Agent access**. After the first pairing, restart Codex and open a fresh chat. Try “Use Payabo to check coverage and freshness, compare the last two complete months by category and estimate the bills due over the next 30 days. Flag missing data.”

For a one-off update, reopen **Starling Owner Setup** and repeat the import for the same account. This mode discards the bank credential. To remove agent access, revoke Codex in **Agent access**.

### Track all payments from the Bills Space

With the daily connection enabled and Spaces read access, run `StarlingSetup.exe --review-bills`. Review the external debit counts, amounts in pence and the preview against the bank. The first read requests 364 days of activity and respects the account's existing import start date. Payabo keeps the main account balance separate. Internal Space transfers are skipped. Pending and declined transactions stay outside settled spending.

On approval run `StarlingSetup.exe --import-bills=<review-id>`. A changed selection or workspace invalidates the ID. This enables daily updates for that specific Space with a separate change cursor and two days of overlap. Previously imported direct debits keep their transaction IDs, labels and rules. Only the previously selected direct debit reference receives its special rule category. Other payments use their bank categories and normal Payabo rules. A refund is included if Starling identifies the source as a refund.

Use `--check` to verify the setting and `--stop-bills` to stop Space refreshes without deleting the history. Use **Bank feeds → Reload local updates** in the desktop application. The updated local MCP returns `space` set to `Bills` on those transactions and `billsSpaceLastSync` in the linked account's coverage.

### Optional broadband-only import from the Bills Space

The private helper can review a single Virgin Media direct debit series on the linked Starling account. This needs an enabled daily connection with Spaces read access. It reads the Bills Space separately and keeps only settled outgoing Virgin Media direct debits. It does not import Space balances or count transfers into the Space as bills. Confirm the service against the bill before assigning it to a property.

1. Run `StarlingSetup.exe --review-broadband` for a one-off import, or `StarlingSetup.exe --review-broadband-recurring` for future matching direct debits too. Check the dates and pence. An ambiguous reference or a possible duplicate stops the import.
2. After approval, use `--import-broadband=<review-id>` or `--import-broadband-recurring=<review-id>` with the corresponding review ID. A changed workspace or selection requires another review. Imports use the original feed item IDs and preserve the main feed cursor.
3. Assign a category and beneficiary in Payabo. For variable prices, use a rule scoped to that account, merchant and **Bills Space · Direct debit**. For recurring imports, the scheduled task must run this version of the helper. It checks the account, Space, payee and reference before importing new debits. A changed reference needs fresh review. Reversals and refunds require separate review.
4. Run `--check` to inspect the setting or `--stop-broadband` to stop future Space imports while keeping the existing history and main daily sync.

## Daily refresh on this PC

With one Starling Direct account mapped, choose **Bank feeds → Set up daily sync** or run the installed private helper with `--enable-daily`. Enter a read-only token at its hidden prompt only. Entering a token authorises an immediate refresh and ongoing daily reads. Press Enter with no token to cancel. After a successful refresh the helper registers an interactive, limited-user Windows task for 07:00 local time and saves the credential bound to the local and remote account using Windows profile protection. Programs running as this user may access it. Neither the credential nor the task is in portable backups, Codex configuration, MCP results or task arguments. The task launches the private helper with `--daily-sync`.

Windows can catch up on a missed run while the user is signed in, even when Payabo is closed. The task ignores overlapping instances and allows two retries 30 minutes apart. The connector reads changes with a two-day overlap. A different mapping, concurrent workspace write or failed fetch prevents a partial refresh. Check the last successful sync in **Bank feeds**. Use **Sync now** to retry or **Replace token** to renew access. When upgrading, use **Replace token** to bind the task to the new installation.

**Turn off daily sync** or `--disable-daily` removes the local credential and the scheduled task. Disconnecting the direct mapping also turns it off. Revoke the token separately at Starling. A restored workspace must be remapped before enabling sync again.

### If Starling returns HTTP 400

The private helper reports balance and transaction requests separately. It requests changes from 364 days ago using UTC milliseconds. If Starling rejects that initial transaction request with HTTP 400, the helper tries 13 consecutive 28-day transaction ranges. Let it finish before retrying. That fallback uses transaction dates and may omit future activity or older transactions that changed recently. An incomplete request stops before saving. Check the imported period against your statement. For support, report only the status code and failed step.

### If Starling returns HTTP 403

The first request lists accounts and needs `account-list:read`. The balance and transaction permissions alone cannot list accounts. After a 403 the helper asks [Starling's token identity endpoint](https://developer.starlingbank.com/faq) for the granted scopes. It reports missing read permissions without displaying the identity or raw bank response. If a scope is missing, create a personal token with the three permissions above and retry in the private setup window. If all three are present, check that the linked account is correct and the token is for live personal access. Keep payment and edit permissions disabled.

### Local installation details

Build with `dart build cli -t tool/starling_setup.dart -o build/private_setup` from the mobile app directory. Place the resulting executable at `Private\StarlingSetup.exe` alongside a sibling `Desktop\PayaboMcp.exe` installation. Register the following command once if the server is absent.

```powershell
$helper = "$env:LOCALAPPDATA\Programs\Payabo\M5.10\Private\StarlingSetup.exe"
codex mcp add payabo -- $helper --mcp
& $helper --check
```

`--check` reports only whether a direct feed is mapped and a single-account Codex grant is active. Run `& $helper --pair` to pair after skipping the prompt when exactly one Starling Direct account is mapped. The local MCP key is Windows-protected in `%LOCALAPPDATA%\Payabo\Desktop\codex-mcp.dpapi`. The launcher passes it to the stdio server in the child environment. Neither credential belongs in Codex configuration. The server is registered at user level and can be available to other Codex chats on this PC. Run `codex mcp remove payabo` to unregister it.

## Test the workflow with no bank access

1. Unpack the private ZIP. Open a PowerShell session in the extracted folder. Generate a protected file using a fresh destination.

```powershell
.\starling_owner.exe --demo "$env:TEMP\starling-demo-$([guid]::NewGuid()).payabofeed"
```

2. In Payabo Desktop under **Bank feeds**, select **Open owner feed**, choose the new file in your temporary folder and create an isolated demo account. Confirm the preview. The sample contains £32.60 posted, £4.30 pending and a £2,500 cleared balance. Available cash is £2,495.70.
3. Run the following command from the same profile. In **Bank feeds**, select **Reload local updates**. Review the observations in **Net worth**. Repeat sync should leave a single posted purchase.

```powershell
.\starling_owner.exe --demo --sync
```

## Use your own developer access

Start with a Starling developer sandbox account. The exporter reads STARLING_SANDBOX_TOKEN for --sandbox and STARLING_OWNER_TOKEN for --own-account. Supply the token through your own process-scoped secret mechanism. Avoid persistent global environment variables, command-line secrets, source files or chat. Never share the token with Payabo, an agent or another person. Close the private session after use. Do not run other tools with the same environment.

Request account, transaction and balance read access only. Use --transactions-only to omit the balance request. Map each source independently. Sandbox, demo and owner credentials cannot update each other's mappings.

```powershell
.\starling_owner.exe --sandbox "$env:TEMP\starling-sandbox.payabofeed"
# Review and map the file in Payabo before updating.
.\starling_owner.exe --sandbox --sync
```

For your own authorised account, use a different file and replace --sandbox with --own-account. Keep the encrypted feed under the Windows profile that created it. The initial export requests up to a year of default-category activity. Check statement coverage and the cutover date before accepting. Only the Starling main account is captured. Balances in Spaces are excluded. Pending and reversed transactions stay outside settled spending. Starling effective balance is displayed as available and can already reflect pending debits.

After mapping, use --sync once or --watch to refresh immediately and once an hour while the process is running. Only previously mapped accounts are updated. All mapped accounts for that provider must be accessible to the credential. The connector stops if a refresh fails or all mappings are removed. It installs no service. Press Ctrl+C to stop. Disconnect in Payabo and revoke the credential separately in Starling. After a concurrent edit, reload and retry. A failed request leaves the last usable local view intact.

Keep backups before mapping or switching a real source. The unsigned preview stores observations locally using Windows profile protection. Never assume a missing balance is zero.
