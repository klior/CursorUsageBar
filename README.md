# CursorUsageBar

A small macOS menu bar app that shows your Cursor usage at a glance.

## What It Does

- Shows a chart icon in the menu bar with both **Today** and **MTD** spend in `<daily> / <MTD>` format (e.g. `$1.42 / $28.60`). While refreshing in the background with the popover closed, the menu bar icon switches to a sync/loader icon.
- Click the icon to open a popover with:
  - **Today**: spend and token count since midnight.
  - **MTD**: spend and token count from the 1st of the current month through now (same as the Cursor web dashboard).
- **Warning thresholds**: configure separate **Daily** (default `$10`) and **MTD** (default off) limits in Settings. When reached, the title, icon, and value turn **orange** in both the menu bar and the popover.
- Refreshes automatically on a configurable interval in Settings (default: every 15 minutes; options: 5m, 15m, 30m, 60m, or Manual only), and in the background every time you open the popover (keeping existing data visible with a subtle loader below the title while updating).
- Manual refresh anytime with the ↻ icon in the header.
- Account (person icon) to sign in with your Cursor account (SSO) or paste a session token manually, or sign out. The session is stored in the macOS Keychain.
- Settings (⚙) to configure auto-refresh frequency, Open at login, warning thresholds, and view the build timestamp.
- **Dashboard** (with an external-link icon) opens `cursor.com/dashboard?tab=usage`. **Quit** (with a logout icon) closes the app.
- Runs as a menu bar-only app (no Dock icon).

## Data Source

Usage comes from the same request the Cursor usage page makes:

`POST https://cursor.com/api/dashboard/get-filtered-usage-events`

Today is midnight to 23:59:59.999 UTC. MTD is the 1st of the month through the end of today, UTC. The request includes your team id. The app loads every page (100 events at a time, up to 100 pages) and sums each event's billed `chargedCents`. If a page repeats or comes back short, it stops. If the server reports more events than were loaded, the popover says the total is incomplete. This endpoint is not an official public API, so it may change.

## Setup

Choose either option from the Account page (person icon):

**Option 1 — Cursor app session (automatic):**
If you are signed in to the Cursor app on this Mac, CursorUsageBar uses that session. No cookie paste and no extra login.

**Option 2 — Single Sign-On (SSO):**
1. Click **Sign in with Cursor (SSO)**.
2. Complete your normal sign-in (SSO, Google, GitHub, or email) in the sign-in window.
3. Once the session is accepted, the window closes and your usage loads.

**If the sign-in page is shown and SSO does not work:**
1. In the sign-in window, select **Log in with email**.
2. Enter your **Corporate email address**.
3. SSO is then used automatically, and the window closes once your usage loads.

**Option 3 — Manual Session Token:**
1. Log in to [cursor.com/dashboard](https://cursor.com/dashboard).
2. Open DevTools → Application → Cookies → `https://cursor.com` and copy `WorkosCursorSessionToken`.
3. Paste it into the token field on the Account page and click **Save**.

If your session expires later, click **Sign in again** in the popover or update the token in Settings.

## Build and Run

```bash
cd ~/Projects/CursorUsageBar
./build-app.sh
open CursorUsageBar.app
```

`build-app.sh` compiles the sources in `Sources/CursorUsageBar/` with `swiftc`, creates `CursorUsageBar.app`, and ad-hoc signs it. Requires macOS 13+ and Xcode Command Line Tools.

## Project Structure

```text
CursorUsageBar/
├── Package.swift                  # SwiftPM manifest (build-app.sh uses swiftc instead)
├── build-app.sh                   # Builds and packages the .app bundle
└── Sources/CursorUsageBar/
    ├── CursorUsageBarApp.swift    # App entry point, MenuBarExtra and menu bar label
    ├── UsagePopoverView.swift     # Popover UI (Today/MTD cards, settings, footer)
    ├── UsageViewModel.swift       # App state, refresh logic, formatting helpers
    ├── UsageService.swift         # API client, pagination, date range helpers
    ├── SignInWindowController.swift # Native WKWebView SSO sign-in window
    ├── Models.swift               # Response and bucket models
    └── KeychainHelper.swift       # Save/load/delete the session token in Keychain
```

## Ideas for Next Steps

- Billing-cycle MTD in addition to calendar MTD
- Per-model cost breakdown
- Daily sparkline chart
- Budget threshold alerts
