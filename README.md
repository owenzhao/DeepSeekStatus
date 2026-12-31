<div align="center">

# 🐳 DeepSeek Status

**A tiny macOS menu bar app that tells you — at a glance — whether DeepSeek is in peak or off-peak pricing, and how much is left in your API balance.**

<img src="Preview/menubar-gray-peak.png" width="640" alt="DeepSeek Status in the menu bar">

[![Download](https://img.shields.io/github/v/release/owenzhao/DeepSeekStatus?label=download&color=4D6BFE)](https://github.com/owenzhao/DeepSeekStatus/releases/latest)
[![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-blue)](#requirements)
[![Swift](https://img.shields.io/badge/Swift-5-orange)](https://swift.org)
[![License](https://img.shields.io/badge/license-MIT-green)](LICENSE)
[![Network](https://img.shields.io/badge/network-limited-brightgreen)](#privacy)

</div>

Idle (off-peak) pricing is half the peak price, so "are we in peak hours right now?" is a question
worth answering without opening a browser tab. DeepSeek Status answers it with a whale.

- 🔵 **Peak hours** — a bright DeepSeek-blue whale, head up, bubbles trailing behind its tail.
- 😴 **Off-peak hours** — a pale, sleepy whale lying on its side, with little `z`s floating above it.

Click the whale to open a panel with one card per provider. The **DeepSeek** card holds the current
period, the price multiplier, a rate bar, a live countdown to the next switch and — once you paste an
API key — the balance left on your account, plus an estimate of what you have spent this month,
back-calculated from that balance. An optional **LithosAI** card adds your prepaid credits, this
month's billed spend, the tier prices of every model it sells and its own sign-in. An optional
**Aliyun Cloud** card adds your Alibaba Cloud account balance, currently available coupons and this
month's spend, read with a RAM AccessKey. Under the cards, the month's spend is added up per
currency — RMB and USD stay separate, never converted. Below that sit a monthly pricing calendar and
a weekly schedule heat map.
If you want, the countdown can also sit directly next to the menu bar icon.

---

## Screenshots

| Peak hours (`×1.0`) | Off-peak hours (`×0.5`) |
| :---: | :---: |
| <img src="Preview/live-panel-peak.png" width="330" alt="Panel during peak hours"> | <img src="Preview/live-panel-offPeak.png" width="330" alt="Panel during off-peak hours"> |
| *Current English build in peak preview mode.* | *Current English build in off-peak preview mode.* |

Each provider gets its own card — DeepSeek from the API key, LithosAI from its own sign-in, Aliyun
Cloud from an AccessKey — under one shared **Refresh**:

| All three cards | Nothing yet, no requests |
| :---: | :---: |
| <img src="Preview/balance-both.png" width="330" alt="DeepSeek card with its period, balance and monthly spend, a LithosAI card with its balance, monthly spend and per-model prices, the Aliyun Cloud card, and the monthly spend total in RMB and USD below them"> | <img src="Preview/balance-no-key.png" width="330" alt="Cards before an API key is entered"> |
| *DeepSeek holds the period, balance and this month's spend estimate; LithosAI its credits, billed spend and one line per model — cheapest tier's price and speed; Aliyun Cloud waits for an AccessKey. The last row adds the figures up, each currency on its own.* | *No key saved means the app never asks for a balance — every card sits idle until you add one: a DeepSeek API key, a LithosAI sign-in, or an Aliyun AccessKey.* |

Each model only shows its cheapest tier, plus the single-user output speed the provider advertises.
Hover a row and the rest of that model's tiers drop down in a bubble under it, always the same
direction, with the model name still visible above — nothing in the card moves or shifts:

| Hovering a model | Same card in dark mode |
| :---: | :---: |
| <img src="Preview/balance-both-hover.png" width="330" alt="LithosAI card with a bubble listing every Kimi K3 tier and its speed"> | <img src="Preview/balance-both-dark.png" width="330" alt="The same cards in dark mode"> |
| *Hovering Kimi K3 lists its Base / Fast / Ultra tiers, each with its price and speed.* | *The same card in dark mode — the rows and the hover bubble keep their places.* |

The key editor and a failed refresh, straight in the DeepSeek card:

| Key editor | Refresh failed |
| :---: | :---: |
| <img src="Preview/balance-key-editor.png" width="330" alt="DeepSeek card with the API key field open"> | <img src="Preview/balance-failed.png" width="330" alt="DeepSeek card reporting a failed balance request"> |
| *Enter, change or remove the key in place; it lives in the macOS Keychain, never in a plain-text file.* | *An expired key offers **Change API Key** right where it failed; a working key can be replaced too.* |

Each card shows this month's spend beside its balance, and the cards add up to a monthly total at the
bottom — RMB and USD counted separately, never converted. DeepSeek's number is an estimate, so its
info button opens the explanation and, only when it is actually needed, a top-up confirmation or the
official figure from the website; LithosAI and Aliyun Cloud read theirs from the providers' billing
APIs instead, so there is nothing to enter by hand:

| The spend popover | Same popover in dark mode |
| :---: | :---: |
| <img src="Preview/balance-usage-info.png" width="330" alt="DeepSeek card with the monthly spend popover open, showing a detected top-up rounded up to a whole amount and the calibration date"> | <img src="Preview/balance-usage-info-dark.png" width="330" alt="The same monthly spend popover in dark mode"> |
| *Explains the back-calculation, confirms a detected top-up (rounded up to a whole yuan), and only asks for the website figure when the month was not tracked from its start.* | *The same popover in dark mode — the scrim keeps the cards behind it readable.* |

The Aliyun Cloud card, with the AccessKey editor next to it:

| Aliyun Cloud card | AccessKey editor |
| :---: | :---: |
| <img src="Preview/balance-aliyun-loaded.png" width="330" alt="Aliyun Cloud card showing the account balance, available coupons and this month's bill"> | <img src="Preview/balance-aliyun.png" width="330" alt="Aliyun Cloud card with the AccessKey fields open"> |
| *Your Alibaba Cloud balance, its available coupons and this month's spend, read with a RAM AccessKey through signed requests.* | *ID and secret in place; both live in the macOS Keychain, used only to sign the requests.* |

The schedule views:

| Monthly calendar | Weekly hours |
| :---: | :---: |
| <img src="Preview/live-panel-calendar.png" width="330" alt="Panel showing the monthly pricing calendar"> | <img src="Preview/live-panel-week.png" width="330" alt="Panel showing the weekly pricing hours"> |
| *Public holidays and all-day off-peak dates at a glance in the monthly calendar.* | *The familiar 7×24 grid of peak and off-peak hours, exactly as the rule defines it.* |

Menu bar in both states and on different menu bar backgrounds:

| | Peak | Off-peak |
| :--- | :---: | :---: |
| **Dark menu bar** | <img src="Preview/menubar-dark-peak.png" width="330"> | <img src="Preview/menubar-dark-offPeak.png" width="330"> |
| **Translucent / light menu bar** | <img src="Preview/menubar-light-peak.png" width="330"> | <img src="Preview/menubar-light-offPeak.png" width="330"> |

---

## Pricing rule

> Off-peak pricing is half of peak pricing.
> Peak hours are **Monday–Friday 09:00–12:00 and 14:00–18:00, Beijing time**. Everything else is off-peak.

| Time (Beijing) | Period | Price |
| --- | --- | --- |
| Mon–Fri 09:00–12:00 | Peak | 100% |
| Mon–Fri 12:00–14:00 | Off-peak | 50% |
| Mon–Fri 14:00–18:00 | Peak | 100% |
| Mon–Fri 18:00–09:00 (next day) | Off-peak | 50% |
| Saturday and Sunday, all day | Off-peak | 50% |
| Chinese public holidays, all day | Off-peak | 50% |

Details:

- Ranges are **half-open**: 12:00 sharp is already off-peak, 18:00 sharp is already off-peak,
  and 09:00 sharp is already peak.
- The decision is **always made in Beijing time** (`Asia/Shanghai`, UTC+8, no daylight saving),
  regardless of your Mac's time zone. If your Mac is in a different time zone, the panel says so.
- Weekend make-up workdays remain off-peak all day. Weekdays included in the official Chinese
  holiday schedule are also off-peak all day.

---

## Requirements

- macOS **14.0 (Sonoma)** or later.
- Apple Silicon or Intel. The app is developed and tested on Apple Silicon (arm64); there is no
  architecture-specific code.

---

## Installation

### Build from source

Requires **Xcode 16 or later** — the project uses the file-system-synchronized group format
(`objectVersion = 77`). The Command Line Tools alone are enough for `Tools/build.sh`.
Developed with Xcode 27; the deployment target is macOS 14.0.

```bash
git clone <this repository>
cd DeepSeekStatus

./Tools/build.sh run     # build (Debug) and launch
```

Other options:

```bash
./Tools/build.sh          # Debug build only
./Tools/build.sh release  # Release build
```

The product lands in `Build/DerivedData/Build/Products/<configuration>/DeepSeekStatus.app`.

Or just open `DeepSeekStatus.xcodeproj` in Xcode, select the `DeepSeekStatus` scheme and press ⌘R.

### Prebuilt app

1. Grab the newest `DeepSeekStatus-<version>.zip` from the
   **[Releases page](https://github.com/owenzhao/DeepSeekStatus/releases/latest)**.
   The binary is universal — Apple Silicon and Intel — and needs macOS 14.0 or later.
2. Unzip it and drag `DeepSeekStatus.app` into `/Applications`.
3. The app is signed with a **Developer ID and notarized by Apple**, so it launches without a
   Gatekeeper prompt — no quarantine workaround needed.

Either way the app has **no Dock icon** — look for the whale in the menu bar, right of the
menu bar extras.

---

## Usage

| Action | What happens |
| --- | --- |
| **Left-click** the whale | Open / close the details panel |
| **Right-click** the whale | Quick menu: preview peak, preview off-peak, follow live time, show countdown in the menu bar, quit |
| **Account balance** | The panel always shows all three cards. The DeepSeek card's balance appears once an API key is saved. **Refresh** queries every enabled provider immediately; the time of the last successful refresh sits next to the button |
| **Monthly spend** | Beside each card's balance sits this month's spend. DeepSeek's (Beijing time) is estimated as *opening balance + top-ups you record − balance now*; the **info** button next to it explains the estimate, confirms a detected top-up, and — only when the month was not tracked from its start — takes the official **this month's spend** from platform.deepseek.com as a calibration. The API reports only the balance, so a top-up still has to be confirmed by hand — otherwise it eats into the estimate. LithosAI and Aliyun Cloud report the figure themselves: their cards read the console's billed spend and the month's bill, with no manual input. Aliyun Cloud's spend includes the part paid by coupons. The last row under the cards adds those figures up per currency — RMB and USD separately, no exchange rate — and names any provider that is on but could not report a figure |
| **LithosAI card** | The card is always there; its switch decides whether the app checks the balance. With a session, the card shows the prepaid balance, this month's billed spend, **Sign out** and one price line per model it sells — its cheapest tier and advertised speed. When the UTC month differs from your Mac's local month, a small clickable **UTC** badge appears beside the spend and explains the difference. Hover a price line to see every tier of that model in a floating bubble. Turning the switch off stops the queries — the WebKit session is kept, so turning it back on does not ask you to sign in again. **Sign out** clears this app’s WebView website data, including OAuth sign-in cookies |
| **Aliyun Cloud card** | The card is always there; its switch decides whether the app checks the balance. Paste an AccessKey ID + secret and the card shows your Alibaba Cloud account balance (available amount, plus the credit line when there is one), currently available coupons beside it, and this month's spend. Coupons are shown on their own and never added to the balance; the caption gives their count and nearest expiry. Once a coupon is used up or expires, the whole coupon column disappears again. The monthly spend includes the part a coupon paid for: it is the bill's `PretaxAmount` plus `DeductedByCoupons`, so using a coupon still counts as spend. The AccessKey is stored in the macOS Keychain; **Remove** deletes it and stops the queries |
| **Enter / Change API Key** | Opens the key field in the panel. The key is stored in the macOS Keychain; **Remove** deletes it |
| **Preview** picker in the panel | Force the app to *display* peak or off-peak so you can see both looks at any time. It only changes what is drawn, never the real pricing |
| **Show countdown in the menu bar** | Adds an `HH:MM:SS` countdown next to the whale (off by default) |
| **Launch at login** | Registers the app as a login item via `SMAppService` (off by default) |
| **Auto-check for updates** | Sparkle checks the appcast in the background (on by default). **Check Now** in the panel, or **Check for Updates…** in the right-click menu, runs a check immediately |
| **Quit** | Quits the app |

The panel contains one card per provider, so everything about a provider sits in its own card:

- **DeepSeek** — the current period and its price multiplier (`×1.0` / `×0.5`), a "current unit
  price" comparison bar, the countdown to the next switch plus how far through the current block you
  are, and then the balance once an API key is saved (with the granted part spelled out when there
  is any), with the month's spend estimate in the right-hand column and an **info** button for the
  explanation, top-up confirmation and an optional website calibration;
- **LithosAI** — an on/off switch, **Sign out** in the title row, the prepaid balance and this
  month's billed spend side by side, and one line per model it sells (Kimi K3, DeepSeek V4.1 Flash,
  GLM-5.3, GLM-5.3-Flash): the cheapest tier on sale with its advertised speed, with the rest of that
  model's tiers in a hover bubble. All of it is a limited-time offer. The card stays put with the
  switch off — it just stops asking;
- **Aliyun Cloud** — an on/off switch like LithosAI's, **Access Key** in the title row, your Alibaba
  Cloud account balance (available amount, plus the credit line when the account has one), available
  coupons in a separate column (never added to the balance), this month's spend (including the part
  paid by coupons), and the **AccessKey** editor. No key, no requests: the card just asks for one;
- **Monthly total** — the last row under the cards adds the figures up per currency, each on its
  own named line right-aligned with the spend column above; only providers with a figure are
  counted, and a provider that is on but has none is named underneath as *Not counted*;
- one shared **Refresh** button and the time of the last successful refresh, above the cards;
- a monthly pricing calendar for planning ahead, switchable to a 7×24 weekly heat map;
- the toggles above, a preview picker, and the update controls.

The panel closes when you click anywhere outside it, press <kbd>Esc</kbd>, or click the whale again.

---

## Privacy

The pricing panel needs no account or API key. The app talks to the network in five narrowly scoped places:

- **Balance** (opt-in) — if you save a DeepSeek API key, the app calls
  `GET https://api.deepseek.com/user/balance` on launch, every 5 minutes, and when the panel opens or
  the Mac wakes with stale data. Your key is sent only in the `Authorization` header of that one
  request. **With no key saved, no request is ever made.**
- **LithosAI balance** (switch off by default) — when the switch is on, sign-in happens in the app's
  WKWebView.
  Once the console session exists, the sign-in window closes. The app reads its own WebKit session
  cookies in memory and sends them only to `console.lithosai.cloud` for read-only `GET /api/me`,
  `GET /api/billing` and `GET /api/billing/spend`. It refreshes every 5 minutes while enabled.
  Cookie values are never logged or saved separately, and requests never follow redirects to
  another domain.
- **Aliyun Cloud balance, coupons and bill** (needs an AccessKey) — when one is saved, the app calls
  `GET https://business.aliyuncs.com/?Action=QueryAccountBalance`,
  `GET https://business.aliyuncs.com/?Action=QueryBillOverview&BillingCycle=YYYY-MM` and
  `GET https://business.aliyuncs.com/?Action=DescribeCoupon` (version 2023-09-30) on launch, every
  5 minutes, and when the panel opens or the Mac wakes with stale data. The AccessKey ID and secret
  are used only to sign those requests (the RPC `HMAC-SHA1` signature Alibaba Cloud documents); the
  secret itself is never sent over the wire. **Without an AccessKey, no request is ever made.**
- **Updates** — Sparkle reads the appcast from this repository's latest GitHub release (daily by
  default, switchable off in the panel).
- **Holiday calendar** — at most once per day, the app anonymously checks Apple’s public China
  holiday calendar. It sends no API key, device-calendar data or other user information, and uses
  bundled/cached data while offline.

There is **no analytics and no telemetry**. The API key lives in your **macOS Keychain** — the entry
is encrypted by the system and readable after first unlock — never in a plain-text preferences file,
and **Remove** in the panel deletes it. It is deliberately *not* wrapped in a second layer of
home-made encryption: the key to that would have to sit in the same Keychain anyway, which buys
nothing. The Alibaba Cloud AccessKey lives there too, in two entries
(`com.parussoft.DeepSeekStatus.aliyun`); only the ID and the secret are stored, and the secret is
used to sign requests — it is never transmitted. The app also stores the normalized holiday cache, the
local DeepSeek monthly-spend ledger (the balance readings behind the estimate and the top-ups you
record) and the optional login item registration.

---

## FAQ

**Does it call the DeepSeek API or need an API key?**
Only if you want the balance. Pricing works with no key: it reads the local clock and the public
holiday schedule. If you paste a key into the panel, the app stores it in the Keychain and
calls `GET /user/balance` to show what is left. That is the only DeepSeek endpoint it ever calls, and
the balance is **account-wide**: every key of an account returns the same numbers.

**How is the monthly spend calculated?**
It depends on the provider. **DeepSeek** only reports what is left, so the app works backwards:
*opening balance + top-ups you record − balance now*, for the calendar month in Beijing time (the same
month the platform's usage page reports). **LithosAI** reports the billed spend directly: the card
shows the console's total for the current UTC month, grouped by the UTC day each request was served,
so a call appears once it is billed. **Alibaba Cloud** reports the bill: the card shows the current
billing cycle's spend, including the part covered by coupons (`PretaxAmount` + `DeductedByCoupons`),
which can lag up to a day and is for reference until the final bill for the month is issued. Only the
DeepSeek figure needs manual input: a rise in the **topped-up** part
of the balance — spending only ever lowers it — puts an orange dot on the info button and prefills the
amount. The prefill rounds up to a whole yuan, because usage between two balance checks can make a
¥100 top-up read as ¥99.97; the field stays editable. Without recording the top-up, the balance
jump cancels real spending and the estimate collapses to ¥0.00. If the month was not tracked from
its first moment — the first launch came mid-month, or the app missed the month boundary — the info
popover asks once for the **official monthly spend** shown on platform.deepseek.com and continues
from that number. Once calibrated (or when the month was tracked from the start), the field is not
kept on screen: only the date and a Recalibrate link remain. Below the cards, those figures are
added up per currency: RMB only with RMB,
USD only with USD, no exchange rate is applied. A provider whose switch is on but whose figure is
missing — not signed in, or the balance / bill request failed — is named *Not counted* under the
total instead of being guessed. Two honest limits: an expiring granted balance looks like spend, and
if the app has not run for a long stretch it cannot split that gap at the month boundary, so the card
says *Tracking since …* instead of pretending the number covers the whole month.

**Where is the API key stored, and how do I delete it?**
In the macOS Keychain, as a generic password scoped to this app
(`com.parussoft.DeepSeekStatus.deepseek`). It is never written to `UserDefaults` or any plain file, and
it is not encrypted a second time by the app itself — see [Privacy](#privacy) for why. **Remove** in
the panel's key editor deletes it.

**My key expired. Can I still replace it?**
Yes, and that case is handled explicitly: a failed refresh always offers **Change API Key**, and an
expired key is reported as *"The API key is invalid or expired. Replace it?"*. A working key can be
replaced too, from the small key button next to the refresh time.

**What do the LithosAI prices mean?**
Every multiple in the app uses **DeepSeek's peak output price as `×1`** — $1.20 per million output
tokens — so providers and models can be compared directly. DeepSeek's own row follows the clock
(peak `×1`, off-peak `×0.5`); LithosAI has no peak hours, so its rows are the same all day:

| Model | Base | Fast | Ultra |
| --- | :---: | :---: | :---: |
| Kimi K3 | `×10` | `×16.67` | `×23.33` |
| DeepSeek V4.1 Flash | `×0.50` | `×0.83` | `×1.17` |
| GLM-5.3 | `×2.75` | — | — |
| GLM-5.3-Flash | `×0.42` | — | `×0.83` |

Those are its current **limited-time** prices, read from a constant in the app rather than from the
network, and they may change — the number to trust is always the one in your LithosAI console. Models
it has not priced yet (Qwen 3.8, Gemma 4, GPT OSS) are left out.

The card only lists the cheapest tier of each model; hover a line for the rest. Speeds are single-user
output rates as LithosAI advertises them — Kimi K3 80+ / 180+ / 250–1000 tok/s, DeepSeek V4.1 Flash
250+ / 350+ / 450+, GLM-5.3 200+, GLM-5.3-Flash 250+ / 450+.

**Does turning the LithosAI switch off sign me out?**
No. The switch only decides whether the app checks the balance; the WebKit session and its cookies
stay, so turning it back on resumes right where you left off. Only **Sign out** clears the website
data.

**What does the Aliyun Cloud card need, and which permission?**
An **AccessKey ID + secret** from the Alibaba Cloud RAM console
(*AccessKey 管理*), pasted into the card's editor. The account behind that key needs permission to
read the balance, the bill and the coupons — attach the managed policy **`AliyunBSSReadOnlyAccess`**
to the RAM user, or a custom policy with those three actions:

```json
{
  "Version": "1",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": ["bss:DescribeAcccount", "bss:DescribeBillList", "bss:DescribeCoupon"],
      "Resource": "*"
    }
  ]
}
```

Without the first action the balance query answers `NotAuthorized`, without the second the bill
query does, and without the third the coupon query does; in each case the card keeps showing
whatever did load, with the reason underneath. The app calls the documented `QueryAccountBalance`
(balance) and `QueryBillOverview` (monthly bill) APIs, both BssOpenApi 2017-12-14, plus
`DescribeCoupon` (available coupons, BssOpenApi 2023-09-30), and signs each request itself with the
RPC `HMAC-SHA1` mechanism Alibaba Cloud documents; the secret never leaves the Keychain. A RAM role
or an STS temporary AccessKey is **not** supported: those need a `SecurityToken` parameter in the
signed request, which the app does not send — use a long-lived AccessKey.

**Where is the Aliyun AccessKey stored, and how do I delete it?**
In the macOS Keychain, as two generic passwords scoped to this app
(`com.parussoft.DeepSeekStatus.aliyun`, accounts `access-key-id` and `access-key-secret`). **Remove**
in the panel's AccessKey editor deletes both — and with no key left, the app stops querying Alibaba
Cloud altogether.

**Which time zone is used?**
Beijing time (`Asia/Shanghai`, UTC+8, no DST) always, no matter where your Mac is. This is
deliberate: the pricing schedule is defined in Beijing time, and so is Alibaba Cloud's billing cycle.
DeepSeek's monthly spend estimate also rolls over at 00:00 Beijing time on the 1st. The one exception
is LithosAI's billed spend: its console groups spending by UTC day, so the card uses the UTC calendar
month to match those days. While the UTC month differs from the month in your Mac's time zone (for
UTC+8, from 00:00 to 08:00 on the 1st), the card puts a **UTC** badge next to the spend; click it to
see why the months differ and the local time when they line up again. Outside that window the card
looks as usual, with no badge.

**Are Chinese public holidays handled?**
Yes. DeepSeek Status downloads Apple’s public China holiday calendar directly, without reading or
modifying your Calendar app and without requesting calendar permission. Weekday holidays and
weekend make-up workdays are shown in the monthly pricing calendar.

**Why is the menu bar whale not animated?**
On purpose. `NSStatusItem` continuously re-snapshots any custom view placed in it, which costs
20–30% CPU even with no animation at all. A static bitmap drawn once into `button.image` keeps idle
CPU at ~0%. The aquarium in the panel *is* animated, but it only runs while the panel is open.
See [Docs/DEVELOPMENT.md](Docs/DEVELOPMENT.md) for the measurements.

**Why does the whale change color between dark and light menu bars?**
The menu bar is translucent, so its backdrop depends on the wallpaper. A single color cannot have
enough contrast on both, so the app picks the palette per appearance: light blue on a dark menu bar,
brand blue on a light one.

**Which languages does the UI support?**
English (the default) and Simplified Chinese. The interface follows the language chosen for the app in
**System Settings → General → Language & Region → Applications**; the pricing schedule itself is always
computed in Beijing time. All UI strings live in a single String Catalog
(`DeepSeekStatus/Localizable.xcstrings`), so adding another language is just another column there.

**How do updates work?**
The app ships [Sparkle 2](https://sparkle-project.org) and reads the appcast at
`releases/latest/download/appcast.xml`. Downloads are signed with an EdDSA key and verified before
anything is installed, and every update is opt-in. Background checks are on by default (one per day)
and can be turned off in the panel. Maintainers publish with `./Tools/release.sh --upload`.

**Does the countdown update while the Mac is asleep?**
The app recomputes on wake, on system clock changes, and at midnight, so it is correct as soon as
the machine is back.

---

## How it works

- The whale is DeepSeek's own logo, embedded as a **vector path** — there are no image assets.
  A small SVG path parser (`M/L/H/V/C/S/Q/T/A/Z`, including elliptical arcs converted to cubic
  Béziers) parses it at runtime, so it stays sharp at any size and can be recolored freely.
- The menu bar icon is rasterized **once** into a 46×22 `NSImage` and handed to
  `NSStatusItem.button.image`.
- The panel is a self-positioned `NSPanel` (not `NSPopover`), so it can never be pushed off-screen.
- The schedule is computed from a fixed `Asia/Shanghai` calendar with half-open intervals and the
  cached Chinese public-holiday schedule; the app refreshes on clock changes, day changes and wake.
- The DeepSeek balance is one `GET /user/balance` call carrying the key from the Keychain. Responses carry a
  token, so a reply that arrives after you have already saved a different key is discarded instead of
  overwriting the new key's state.
- The LithosAI balance never touches the keychain: sign-in runs in the app's own `WKWebView`, and the
  resulting session cookies stay in that WebKit store, so the card can be turned off — or signed out —
  without affecting anything else on the Mac.
- The Aliyun Cloud balance is one signed `QueryAccountBalance` call. The RPC signature Alibaba Cloud
  documents (sort the parameters, RFC3986-encode them twice, `HMAC-SHA1` with the secret) is
  implemented in the app, so no SDK is pulled in — and `./Tools/render-preview.sh aliyun` checks the
  signature against a value the official SDK produces for the same parameters. The same client
  queries `QueryBillOverview` and `DescribeCoupon` (BssOpenApi 2023-09-30); the coupons' remaining
  amounts are summed per currency and shown separately from the balance, never added to it.
- Everything a provider knows lives in that provider's card: DeepSeek's period, rate bar and countdown
  used to sit in the panel header with its balance half a screen below, and LithosAI's tiers had
  nowhere to go. One card per provider means neither provider's rules can leak into the other's.
- The prices themselves are a small table (`Models/ProviderRateSheet.swift`) keyed to DeepSeek's peak
  output price, grouped per model; DeepSeek's rows are `timeOfDay`, LithosAI's are `flat`, and a check
  in `./Tools/render-preview.sh rates` fails if the current period is ever multiplied into a fixed
  tier, or if a model on sale is missing from the table.

Architecture, tooling, measurements and the pitfalls found along the way are documented in
**[Docs/DEVELOPMENT.md](Docs/DEVELOPMENT.md)**.

---

## License

[MIT](LICENSE) © 2026 Zhao Xin

The whale is the official DeepSeek mark, taken from the [Simple Icons](https://simpleicons.org)
collection (CC0). "DeepSeek" and its logo belong to their owner. This project is an unofficial
utility and is not affiliated with or endorsed by DeepSeek.
