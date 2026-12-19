# HackerBuddy for macOS

A native macOS app for working with [HackerRank for Work](https://www.hackerrank.com/work/), built on the shared `buddy-kit` foundation.
Work with the documented HackerRank API through native screens, with an embedded MCP server for automation.

## Upgrading from RankBuddy

HackerBuddy uses a new bundle ID, `com.adamdangoor.hackerbuddy`, and installs as a separate app.
This also applies if you tested HackerBuddy build 1091.
Keep the previous app until you have added your accounts again and copied any settings you need.
The new app does not automatically import tokens, preferences, favorites or saved searches.
If you configured a local MCP client, replace its old server entry with the HackerBuddy configuration from Settings.
Use the `list_accounts` tool to list configured accounts.
Demo launch variables now use the `HACKERBUDDY_` prefix.

## Requirements

- macOS 15 or later.
- A HackerRank for Work personal access token (added in Settings).
  HackerBuddy stores tokens in the login Keychain by default.
  To share accounts between your Macs, turn on **Sync accounts with iCloud Keychain** in **Settings → General** on each Mac.
  This includes personal access tokens, SCIM tokens, server addresses and profile details.
  Only enable it if your organization permits credential sync.
  HackerBuddy checks on launch, when you return to the app, after account changes and when you select **Sync Now**.
  If both devices edit the same account, select **Resolve Conflict** to choose which copy to keep.
  Account removals propagate while sync is enabled.
  Turning sync off keeps existing copies.
  HackerBuddy excludes demo accounts from sync.

## Features

- **Tests**, **Candidates** (per test), **Questions**, **Interviews**, **People** and **Teams**, with detail panes and editing flows.
- **Templates** with creation, settings, question selection, deletion, and sharing with people, teams, or the organisation.
- **Audit Logs** with offset and cursor pagination, **ATS Invitations**, and **Provisioning** for SCIM users and groups.
- Native editors and filters for the documented request options, including nested settings, callbacks, permissions, and accommodations.
- An account-wide **Candidates** view and a list of candidates for each test.
- An embedded **MCP server**, with read tools by default and explicit write access in Settings.
- Cursor-based **Account Activity**, with object and date filters.
- Per-list **search**, **sorting** (remembered across launches), pull-to-refresh, and loading / empty / error states.
- Right-click **context menus** to copy a row's primary text or open/copy its web link.
- Favourite tests, questions, and interviews from their list rows or detail toolbars, including standalone windows.
- Print or export **candidate** and **interviewer** question copies, with confidential content included only in interviewer copies.
- A ⌘K **command palette** with fuzzy ranking and full keyboard navigation.
- A **menu bar extra** for quick section switching.

### Keyboard shortcuts

| Shortcut | Action |
| -------- | ------ |
| ⌘1 / ⌘2 / ⌘3 | Jump to Tests / Questions / Interviews |
| ⌥⌘1 through ⌥⌘9 | Switch between saved accounts in Go → Switch Account menu order |
| ⌘F | Search the current list |
| ⌘K | Open the command palette |
| ⌘R | Refresh the current list |
| ⇧⌘K | Reset search and filters in the active list |

## Demo mode

HackerBuddy ships a deterministic, sanitized mock of the HackerRank API so the UI can be explored and screenshotted without a token.
Set environment variables in the run scheme:

- `HACKERBUDDY_DEMO=1` — seed a demo account and serve bundled fixtures (populated lists, including a multi-page tests collection).
- `HACKERBUDDY_DEMO_SCENARIO=<scenario>` — choose what the mock returns, to exercise non-happy paths:
  - `success` (default) — populated, paginated data.
  - `empty` — every collection is empty (empty states).
  - `unauthorized` — a `401` (authentication-failure state).
  - `malformed` — invalid JSON (decode-failure state).

The demo mock is installed only on a dedicated `URLSession`, so it never intercepts real network traffic.

For deterministic failure-state work, launch HackerBuddy with `HACKERBUDDY_DEMO_SCENARIO` set to `empty`, `validation`, `throttled`, `malformed`, or `server-error`, then use the demo account.
The override applies only to demo requests; configured live accounts continue using their authenticated network sessions.

## Development

The project uses Xcode's JSON configuration file, `hackerbuddy-macos.xcodeproj/project.xcproj`.
Use Xcode 27.2 or later to work on the project.

- **Preflight:** run `./scripts/preflight.sh` before pushing.
  It resolves the committed package graph, lints, checks formatting, validates release and analyzer scripts, builds the macOS app, runs the parallel Fast test plan, and checks staged and unstaged patches for whitespace errors.
  Nightly and manual CI also run the Full test plan on the current image and on macOS 15 using test products built with Xcode 27.
  Full logs and result bundles are retained under `.context/`.

- **Build:** open `hackerbuddy-macos.xcodeproj` in Xcode and build the `hackerbuddy-macos` scheme, or run the project's build via the Xcode tooling.
- **Lint** (matching CI):

  ```sh
  swiftformat . --lint --config .swiftformat  # formatting; ignore parent configs
  swiftlint lint --strict  # fast correctness rules
  scripts/check-dead-code.sh  # unused code (nightly/manual CI)
  ```

  Configure the checks in `.swiftformat`, `.swiftlint.yml`, and `.periphery.yml`.
  Analyzer-only SwiftLint rules run in CI against the compiler log captured from a clean macOS build.
  Module rules receive the complete shipping module once; import checks receive only individual Swift files changed across the full PR.
  Set `SWIFTLINT_ANALYZER_DIFF_BASE` to the branch base for a local PR audit, or `SWIFTLINT_ANALYZE_ALL_IMPORTS=1` for a full import audit.

- **Release type-check budget:** Release builds pass `-warn-long-expression-type-checking=250` and `-warn-long-function-bodies=500` to the Swift compiler.
  Because Release treats warnings as errors, expressions taking more than 250 ms or function bodies taking more than 500 ms to type-check fail the build.
  Keep these thresholds in the project-level Release configuration so they cover every Swift target and the scheduled CI Release build.

The HackerRank API contract HackerBuddy relies on is documented in [`docs/hackerrank-api.md`](docs/hackerrank-api.md); dependency notes are in [`docs/dependencies.md`](docs/dependencies.md), and the tagged Developer ID release process is in [`docs/releasing.md`](docs/releasing.md).

## Native API coverage

All 76 documented operations have native entry points.
The [coverage inventory](docs/native-api-coverage.json) records each screen, source entry point, parameter, nested body field, and enumerated choice.
Contract tests exercise requests from the native form state independently of the embedded MCP server.
See [API coverage](docs/hackerrank-api.md) for resource workflows and contract details.

## MCP access

The embedded MCP tools come from [HackerRankMCP](https://github.com/adamtheturtle/HackerRankMCP).
Its `api_` catalogue exposes the same operations and request schemas.
Write tools require **Allow the MCP server to make changes** in Settings.
In **All Accounts** scope, supply an explicit account label or UUID for tool calls.
SCIM tools use the account's saved provisioning credential.
The demo account supports the complete catalogue without live credentials.

The desktop and shared tools use the released HackerRankKit 0.11.1 and HackerRankMCP 0.4.1 packages.
