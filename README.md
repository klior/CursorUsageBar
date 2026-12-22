# Cursor Usage Bar

A lightweight menu bar-only macOS app (no Dock icon) that displays your Cursor spend and token usage at a glance.

## Functionality

- **Menu Bar Display**
  - Shows a chart icon alongside **Today** and **MTD** (Month-to-Date) spend in `<daily> / <MTD>` format (e.g. `$1.42 / $28.60`).
  - Switches to a loader icon while refreshing or silently signing in with the popover closed.
  - Can be minimized to show only the app/loader icon via **Minimize menu bar (icon only)** in Settings.
  - The icon keeps the same shape, size, and position in every state; only its color changes.
- **Hover Preview (Minimized Mode)**
  - When the menu bar is minimized, resting the pointer on the icon for 250 ms shows a small floating view just below it.
  - The same 250 ms hover delay controls both the floating view and a background usage refresh. The refresh starts only once the pointer has rested on the icon for the full 250 ms; if you move away sooner, neither the floating view appears nor is a refresh started.
  - The floating view shows the same values the full menu bar would show, `<daily> / <MTD>`, plus each value's percentage of your monthly limit (e.g. `$7.42 (3.7%) / $112.23 (56.1%)`) in the active warning colors, with an `Updated … ago` line underneath. The refresh that runs in the background does not show a loader in the floating view.
  - If you click the icon to open the popover during the same hover, the popover does not start a second refresh, because the hover already did. If you click before the 250 ms delay ends, the popover refreshes on open instead.
  - The floating view hides as soon as the pointer leaves the icon or you click to open the popover. It doesn't appear in full (non-minimized) mode or before usage data has loaded.
- **Usage Overview**
  - **Today**: spend, percentage of your monthly usage limit (e.g. `$7.42 (3.7%)`), and token count since 00:00 UTC.
  - **MTD**: spend, percentage of your monthly usage limit (e.g. `$110.65 (55.3%)`), and token count from the 1st of the current month through the end of today UTC (matching the Cursor web dashboard).
- **Warning Thresholds (Level 1 & Level 2)**
  - Displays your current monthly usage limit (from Cursor's usage summary) directly under **Warning Thresholds** in Settings.
  - Supports two severity levels—**Level 1** (default: Daily `4%`, MTD `80%`, orange) and **Level 2** (default: Daily `5%`, MTD `90%`, red)—with customizable inline color swatches that stay inside the popover.
  - Each Daily and MTD limit has both `$` and `%` inputs: editing either field automatically calculates and updates the other (rounded to 1 decimal place), and clearing either field clears both.
  - When a threshold is reached, the spend value switches to that level's color in the menu bar (leaving the icon and `/` separator in the standard color) and highlights the matching card in the popover. When the menu bar is minimized (icon only), the warning color is applied to the icon itself.
- **Auto-Refresh & Automatic Silent Re-Sign-In**
  - Refreshes automatically on a configurable schedule (5m, 15m default, 30m, 60m, or Manual only) and whenever the popover is opened.
  - If your session expires, the app automatically attempts a one-time silent sign-in in the background and continues fetching usage if it succeeds. If interactive login is required, it falls back to a **Sign in again** button.
- **Popover Views & Controls**
  - **Header navigation** (left to right): **Usage** (chart), **Settings** (`⚙`), **About** (`?`), and **Account** (person). The header title updates dynamically to reflect the active view.
  - **Footer**: manual **Refresh** (`↻`) button next to the last-updated timestamp, **Dashboard** (reuses an open Cursor Dashboard tab in Safari, Chrome, Edge, Brave, Arc, Vivaldi, or Opera and reloads it on `cursor.com/dashboard/usage`, or opens a new tab if none is open), and **Quit**.
  - Status text (`Updating usage…` / `Signing in...`) appears at the bottom of the popover when active.
- **Troubleshooting Logs**
  - Errors are written to `~/Library/Logs/CursorUsageBar/error.log` (session tokens and cookies are never logged).
  - Automatically rotates to a timestamped `error-<YYYYMMDD-HHMMSS>.log` file when exceeding 10 MB and starts a fresh `error.log`.
  - Safe to delete the log file or folder while the app is running—the next write recreates it automatically.

## Usage

### Signing In

Open the **Account** view (person icon) to check your sign-in status and choose one of three options:

1. **Cursor App Session (Automatic)**
   If you are signed in to the Cursor desktop app on Mac, CursorUsageBar detects and uses that session automatically.
2. **Single Sign-On (SSO)**
   - Click **Sign in** and complete sign-in in the sign-in window.
   - If SSO does not trigger automatically on the login page, select **Log in with email**, enter your **Corporate email address**, and SSO will proceed automatically.
   - Once the session is accepted, the window closes and usage loads.
3. **Manual Session Token**
   - Sign in to [cursor.com/dashboard](https://cursor.com/dashboard).
   - Open DevTools → Application → Cookies → `https://cursor.com` and copy `WorkosCursorSessionToken`.
   - Paste it into the token field on the **Account** view and click **Save**.

If your session expires later, the app tries once to sign in silently. If interactive login is required, click **Sign in again** in the popover or sign in from the **Account** view.

### Options

- **Settings (`⚙`)**: set the auto-refresh interval, toggle **Open at login**, toggle **Minimize menu bar (icon only)**, and configure Daily/MTD warning limits.
- **Minimized menu bar**: with **Minimize menu bar (icon only)** turned on, only the icon appears in the menu bar. Rest the pointer on the icon to see today's and month-to-date spend in a floating preview without opening the popover. Click the icon to open the full popover as usual.
- **About (`?`)**: view the app version and build timestamp, click **View log file** to open the latest `error.log`, click **Show in Finder** to browse the logs folder (including rotated logs), or click the copy icon to copy the log file path.
- **Dashboard tab reuse**: the first time you click **Dashboard**, macOS may prompt for Automation permission to control your browser—click **OK** to allow reusing an existing Cursor Dashboard tab instead of opening duplicates. Each click reloads that tab on `cursor.com/dashboard/usage` so you always see fresh usage data.

## For Developers

### Data Source & Pagination Limits

Usage is fetched from the same endpoint the Cursor web dashboard uses:

`POST https://cursor.com/api/dashboard/get-filtered-usage-events`

- **Date ranges**: Today is midnight to `23:59:59.999` UTC; MTD is the 1st of the current month through the end of today UTC. Requests include the user's team ID (fetched from `POST https://cursor.com/api/dashboard/teams`).
- **Monthly limit**: fetched in parallel from `GET https://cursor.com/api/usage-summary?teamId=<teamId>` (`individualUsage.overall.limit`). If unavailable or disabled, usage totals still load normally.
- **Pagination & limits**:
  - Loads 100 events per page (`pageSize = 100`) up to a client-side safety limit of 100 pages (`maxPages = 100`, i.e., **10,000 events** per range) and sums each event's billed `chargedCents`.
  - Pagination stops when all reported events are collected, when the server returns an empty or all-duplicate page, or when `maxPages` is reached.
  - If the server reports more events (`totalUsageEventsCount`) than could be loaded, the popover displays an incomplete-total warning and logs the exact counts and stop reason to `~/Library/Logs/CursorUsageBar/error.log`.
  - This endpoint is not an official public API, so its behavior or limits may change.

### Using `build-app.sh`

- **When to use it**: run `./build-app.sh` whenever you want to create the macOS app for the first time or produce an updated version after making changes to the project.
- **What it does**:
  - Safely renames any existing `CursorUsageBar.app` in the project folder by appending a timestamp so you can easily revert to an older version (old backups are kept until you delete them manually).
  - Packages a fresh `CursorUsageBar.app` ready to run on your Mac, stamped with the current build date and time.
  - Leaves `/Applications/CursorUsageBar.app` untouched until you copy the newly built app over to Applications.

### Build and Run

Requires macOS 13+ and Xcode Command Line Tools.

```bash
cd ~/Projects/CursorUsageBar
./build-app.sh
open CursorUsageBar.app
```

`build-app.sh` compiles `Sources/CursorUsageBar/*.swift` with `swiftc`, backs up any existing `CursorUsageBar.app` in the project folder to `CursorUsageBar-<YYYYMMDD-HHMMSS>.app` (never deleting old backups), creates a fresh `CursorUsageBar.app`, and ad-hoc signs it.

To install into `/Applications`:

```bash
ditto CursorUsageBar.app /Applications/CursorUsageBar.app && touch /Applications/CursorUsageBar.app
```

### Project Structure

```text
CursorUsageBar/
├── Package.swift                  # SwiftPM manifest (build-app.sh uses swiftc directly)
├── build-app.sh                   # Builds, backs up previous bundle, and packages .app
└── Sources/CursorUsageBar/
    ├── CursorUsageBarApp.swift      # App entry point, NSStatusItem, NSPopover, and minimized hover preview
    ├── UsagePopoverView.swift       # Popover UI (Usage, Settings, About, Account, footer, tab reuse)
    ├── UsageViewModel.swift         # App state, refresh/silent sign-in flow, formatting
    ├── UsageService.swift           # API client, pagination, UTC date range helpers
    ├── CursorLocalSession.swift     # Reads the local Cursor desktop session from state.vscdb
    ├── SignInWindowController.swift # Native WKWebView SSO sign-in window and silent re-sign-in
    ├── Models.swift                 # Response and usage bucket models
    ├── KeychainHelper.swift         # Save/load/delete the session token in Keychain
    └── AppLogger.swift              # File logger with 10 MB timestamped rotation
```
