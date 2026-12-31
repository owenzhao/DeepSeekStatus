# Development notes

Notes for working on DeepSeek Status: how the pieces fit together, how to render the UI without
launching it, and the pitfalls that were measured the hard way.

For what the app does and how to use it, see the [README](../README.md).

---

## 1. Project layout

```
DeepSeekStatus/
├── DeepSeekStatus.xcodeproj           # Xcode project (objectVersion 77, file-system-synchronized
│                                      #   group — new files under DeepSeekStatus/ are picked up
│                                      #   automatically; a shared scheme is committed so that
│                                      #   xcodebuild -scheme works)
├── DeepSeekStatus/
│   ├── DeepSeekStatusApp.swift        # Entry point: AppDelegate + NSStatusItem + panel placement
│   ├── Localizable.xcstrings          # String Catalog: English (source) + Simplified Chinese
│   ├── Models/
│   │   ├── PricePeriod.swift          # Schedule rules, next transition, formatting
│   │   ├── HolidaySchedule.swift      # Apple ICS parsing + bundled holiday fallback
│   │   ├── PricingStore.swift         # 1 Hz state source + user defaults
│   │   ├── DeepSeekBalance.swift      # DeepSeek balance model + client
│   │   ├── AliyunBalance.swift        # Aliyun balance/bill models + RPC signing client
│   │   ├── AliyunBalanceStore.swift   # Aliyun balance/bill state + AccessKey handling
│   │   ├── KeychainStore.swift        # Keychain read/write + the DeepSeek API key
│   │   ├── BalanceStore.swift         # DeepSeek balance state + refresh policy + usage state
│   │   ├── UsageLedger.swift          # Monthly spend back-calculated from the balance
│   │   └── LithosBalanceStore.swift   # LithosAI balance, billed spend + WebKit sign-in
│   ├── Support/
│   │   ├── SVGPath.swift              # SVG path parser (incl. arcs → cubic Béziers)
│   │   ├── WhaleTheme.swift           # Brand colors and the per-scene palettes
│   │   ├── LaunchAtLogin.swift        # SMAppService wrapper
│   │   └── Updater.swift              # Sparkle auto-update wrapper
│   ├── Views/
│   │   ├── WhaleShape.swift           # Official whale vector path + Shape + path cache
│   │   ├── WhaleScene.swift           # Motion constants + shared SwiftUI drawing
│   │   ├── MenuBarIcon.swift          # Menu bar icon: vector path → bitmap NSImage
│   │   ├── WhaleStatusItemView.swift  # Alternative: Core Animation version (currently unused)
│   │   ├── WhaleStage.swift           # SwiftUI whale canvas
│   │   ├── AquariumView.swift         # Aquarium at the top of the panel
│   │   ├── WeekScheduleGrid.swift     # Weekly heat map
│   │   ├── PricingCalendarView.swift  # Monthly calendar + week/calendar switch
│   │   ├── PopoverView.swift          # Panel content (SwiftUI)
│   │   └── StatusPanel.swift          # Panel window: rounded corners + scroll fallback
│   └── Assets.xcassets                # App icon + accent color
├── Config/
│   └── Info.plist                     # Partial Info.plist: only the Sparkle keys
├── Tools/
│   ├── build.sh                       # Command line build / run
│   ├── render-preview.sh              # Render the UI offscreen to PNG
│   ├── release.sh                     # Release + signed appcast for Sparkle
│   ├── update-strings.sh              # Re-extract + sync Localizable.xcstrings
│   └── Snapshot/main.swift            # The offscreen renderer / self-check harness
├── Docs/DEVELOPMENT.md                # This file
└── Preview/                           # Generated renders (regenerable)
```

Build settings worth knowing: `MACOSX_DEPLOYMENT_TARGET = 14.0`, `SWIFT_VERSION = 5.0`,
`GENERATE_INFOPLIST_FILE = YES`, `INFOPLIST_KEY_LSUIElement = YES` (no Dock icon),
`ENABLE_APP_SANDBOX = NO`, `CODE_SIGN_IDENTITY = "-"` (ad-hoc).

---

## 2. Architecture

### 2.1 Menu bar icon

`MenuBarIcon.image(period:dark:)` draws into a 46×22 `NSBitmapImageRep` at 2× and wraps the result
in an `NSImage`. The bitmap is cached by `"<period>-<dark>-<color>"`, so a redraw only happens when
the period, the menu bar appearance or the palette actually changes.

`AppDelegate.renderMenuBar()` runs once per second (and whenever the store changes). It builds a key
from `period | countdown | dark` and returns early when the key is unchanged, which keeps the status
item from being touched 86 400 times a day for nothing.

The dark/light decision comes from `button.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])`
and is re-evaluated every second, so it follows the system appearance within a second. It is
**not** driven by KVO — see the pitfalls in section 4.

### 2.2 The panel

Clicking the icon opens a custom `NSPanel` (see `Views/StatusPanel.swift`), **not** an `NSPopover`.

`NSPopover` decides its own position, and when its idea of the available space is wrong (multiple
displays, scaled resolutions, the status bar window not being placed yet right after launch) it
flips direction and pushes the top half of the window off-screen — the user sees only the bottom
half of the content. Owning the window fixes that:

- `AppDelegate.panelOrigin(for:button:screen:)` centres the panel under the icon, then clamps it
  into `screen.visibleFrame`; if it does not fit below the icon it is placed above it.
- `anchorRect(for:screen:)` falls back to "right end of the menu bar" when the icon's screen rect is
  not usable (this happens in the first few dozen milliseconds after launch, when the status bar
  window has not been positioned yet and `convertToScreen` returns an off-screen rect).
- `NSHostingView` resizes the window to its own fitting size once it is installed as the content
  view, keeping the top edge fixed, so the origin is corrected once more on the next run loop.
- If the content is taller than the screen, `StatusPanelContent` wraps it in a `ScrollView` instead
  of letting it be clipped.
- Window settings: `styleMask: [.borderless, .nonactivatingPanel]`, `level = .statusBar`,
  `isOpaque = false`, `backgroundColor = .clear`, `hasShadow = true`,
  `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]`.
- Dismissal: a global monitor for mouse-down outside the panel, a local monitor for
  <kbd>Esc</kbd>, and the status item button itself. This reproduces `NSPopover`'s `.transient`
  behaviour without handing over control of the geometry.

Panel width is `PopoverView.width` (320 pt). Since the account area became one card per provider,
the monthly calendar selection measures 1134 pt and the weekly grid 979 pt; the existing
`StatusPanelContent` scroll fallback keeps the panel usable on shorter screens.

### 2.3 Pricing model

`Models/PricePeriod.swift`:

- `PricePeriod` — `.peak` / `.offPeak`, with `priceMultiplier` (1.0 / 0.5) and the (localized) display strings.
- `DeepSeekPricing` — a fixed `Asia/Shanghai` calendar, `peakHourRanges = [9..<12, 14..<18]`,
  `period(at:)`, `nextTransition(after:)`, `currentIntervalStart(before:)`.
- Ranges are half-open: 09:00 is peak, 12:00 is off-peak, 14:00 is peak, 18:00 is off-peak.
- Weekends and `WORK-HOLIDAY` dates are off-peak all day. `ALTERNATE-WORKDAY` is retained for the
  explanation shown in the UI, but a weekend remains off-peak even when it is a make-up workday.
- Actual transitions are searched across holiday ranges, so a long holiday counts as one continuous
  off-peak interval instead of producing nominal 09:00 transitions inside the holiday.
- Everything is computed from the Beijing calendar, so the result does not depend on the Mac's own
  time zone (there is a self-check for this, see section 5).

`Models/PricingStore.swift` is a `@MainActor` `ObservableObject` that ticks once per second on a
`Timer` added to the `.common` run loop mode, and additionally refreshes on
`NSSystemClockDidChange`, `NSCalendarDayChanged`, `NSApplication.didBecomeActiveNotification` and
`NSWorkspace.didWakeNotification` — so the display is correct immediately after a wake or a manual
clock change instead of up to a second later. It also owns the user preferences
(`previewPeriod`, `showsCountdownInMenuBar`, `launchAtLogin`).

`Models/HolidaySchedule.swift` parses Apple’s public China holiday ICS. Only
`X-APPLE-SPECIAL-DAY:WORK-HOLIDAY` and `ALTERNATE-WORKDAY` events are retained; ordinary festivals,
solar terms and recurring names are ignored. `DTEND` is exclusive. `PricingStore` loads a normalized
cache from `Application Support/com.parussoft.DeepSeekStatus/holiday-schedule.json`, falls back to
the bundled 2026 schedule, and checks the fixed Apple URL at most once every 24 hours with `ETag`.
Failed downloads or parses never replace the last valid schedule.

### 2.4 The whale

There are **no image assets** for the whale. The official DeepSeek mark is embedded as an SVG path
string (24×24 viewBox, from the Simple Icons CC0 collection) and parsed at runtime:

- `Support/SVGPath.swift` — parser for `M/m L/l H/h V/v C/c S/s Q/q T/t A/a Z/z`; elliptical arcs are
  converted to cubic Béziers using the algorithm from SVG 1.1 appendix F.6.
- `Views/WhaleShape.swift` — the path data, `unitPath`, bounding box, and `path(fitting:)` which
  scales the path to a target rect. Scaled paths are cached (32 entries) with the target rect
  quantized to 0.01 pt, so the per-frame cost is one transform lookup.
- `Views/WhaleScene.swift` — the shared motion constants and the SwiftUI drawing used by the panel
  aquarium:
  - peak: cosine-eased horizontal patrol (4.2 s per round trip), bobbing, ±8° body tilt, bubbles
    behind the tail;
  - off-peak: breathing scale plus a slow float, −7° lean, three `z`s rising and fading;
  - `menuBarWhaleWidth(forStageHeight:)` scales the whale so it fits the 22 pt menu bar with a
    small margin.
- `Views/WhaleStage.swift` / `AquariumView.swift` — the panel's aquarium canvas (30 fps, only while
  the panel is open).
- `Views/WhaleStatusItemView.swift` — an alternative Core Animation implementation
  (`CAKeyframeAnimation` on a `CAShapeLayer`), currently unused because a custom view inside
  `NSStatusItem` is exactly what section 4.1 warns about. It is kept as the starting point if the
  menu bar whale ever needs to animate again.

### 2.5 Colors

`Support/WhaleTheme.swift` holds the brand colors and the palettes:

| Scene | Peak | Off-peak |
| --- | --- | --- |
| Dark menu bar | bright sky blue `#A8D4FF` (flat) | near-white pale blue-lavender (flat) |
| Light menu bar | brand blue `#4D6BFE` (flat) | dark slate blue (flat) |
| Panel aquarium | `#4D6BFE` family on a navy tank | soft gray-blue on a night tank |

The menu bar palettes are flat (`isFlat: true`): at 22 pt tall a gradient is invisible, and
per-frame gradient shading is measurably more expensive. `Preview/menubar-color-candidates.png`
is the comparison sheet that was used to pick `#A8D4FF` — on a translucent gray-blue menu bar,
mid-saturation blues blend into the backdrop, so contrast has to come from lightness.

### 2.6 Launch at login

`Support/LaunchAtLogin.swift` wraps `SMAppService.mainApp` (`register()` / `unregister()` /
`status`). The toggle surfaces an error message in the panel when registration fails
(e.g. when the app is run from a build directory rather than `/Applications`).

### 2.7 Localization

The base (development) language is **English**; **Simplified Chinese** ships as a translation. The
project's `knownRegions` already lists `en`, `zh-Hans` and `Base`, and `CFBundleDevelopmentRegion`
is `en`.

- All UI strings live in `DeepSeekStatus/Localizable.xcstrings` (a String Catalog, compiled into
  `en.lproj` and `zh-Hans.lproj`). Being under the file-system-synchronized group, it needs no
  `project.pbxproj` edit.
- Call sites use explicit semantic keys, e.g.
  `String(localized: "period.peak.title", defaultValue: "Peak hours")`.
- The catalog is **maintained by Xcode's tooling, not by hand**: `./Tools/update-strings.sh` builds
  (emitting a `.stringsdata` per source file) and runs `xcstringstool sync` to merge the keys found in
  source. `extractionState` is only ever written by the Xcode IDE, so the committed file carries none.
- Anything numeric or symbolic drawn with `Text(...)` must use `Text(verbatim:)`, otherwise it is
  extracted as a localizable key — that is how `"24"`, `"%lld"` and `"×%@"` sneaked into a first draft.
- Dynamic strings keep explicit placeholders and are composed with `String(format:)`, e.g.
  `popover.countdown.detail` = `"Switches to %2$@ %1$@"` / `"%1$@ 起转为%2$@"`.
- English plurals use separate `.one` / `.other` keys chosen in `PricingFormatter` (`1 day` vs `%lld days`).
- Dates and weekdays follow the UI language via `PricingFormatter.displayLocale`, so `Mon` / 「周一」
  match the interface; times stay 24-hour `HH:mm` on purpose.
- Known limitation: the `[诊断]` logging behind `DEEPSEEK_STATUS_DIAGNOSTICS=1` is developer-facing and
  still uses hard-coded Chinese labels.

---

### 2.8 Alibaba Cloud balance

`Models/AliyunBalance.swift` + `Models/AliyunBalanceStore.swift` implement the **Aliyun Cloud** card:

- **API**: `GET https://business.aliyuncs.com/?Action=QueryAccountBalance&Version=2017-12-14`
  (BssOpenApi). It has no business parameters — the credentials are the only input, and the query is
  free. The response carries `Data.AvailableAmount`, `Data.CreditAmount`,
  `Data.MybankCreditAmount` and `Data.Currency`.
- **Permission**: the RAM user behind the AccessKey needs `bss:DescribeAcccount` for the balance,
  `bss:DescribeBillList` for the bill and `bss:DescribeCoupon` for the coupons (the managed policy
  `AliyunBSSReadOnlyAccess` contains all three). Without them the API answers `NotAuthorized`, which
  the app maps to its own "no permission" message — the key itself was accepted, so the signature is
  fine.
- **Monthly bill**: `QueryBillOverview` (same version, `BillingCycle=YYYY-MM` in Beijing time) returns
  one `Data.Items.Item` per product, each with `PretaxAmount` (应付金额, already after coupon
  deduction) and `DeductedByCoupons` (优惠券抵扣). `fetchMonthSpend` sums `PretaxAmount +
  DeductedByCoupons` per row into integer cents, so spend a coupon paid for still counts as spend,
  and the card shows the total as *Spent in …*. The bill query runs in parallel
  with `QueryAccountBalance`: if it fails the card keeps the balance and writes the reason underneath;
  only a balance failure fails the card. Billing data lags up to 24 hours and the current cycle is for
  reference until the final bill, so this is the bill overview's number, not an invoice.
- **Coupons**: `DescribeCoupon` is BssOpenApi **2023-09-30** (the balance and bill are 2017-12-14),
  with `CurrentPage`, `PageSize=50` and `Status=AVAILABLE`; `fetchCoupons` follows `TotalCount` and
  reads every page. `summarizeCoupons` totals only `RemainAmount` (the amount left, not the face
  value `Amount`), skips items whose status is not available or whose `EndTime` has passed, and
  groups the totals by currency; it also keeps the earliest expiry. `RemainAmount` is converted to
  integer cents via `UsageLedger.cents`. The card draws the result as a **third column between
  Balance and this month’s spend** (`BalanceMoneyBlock.beside`), never added to the balance — coupons
  have product / order-type limits and a limited life, so the two numbers are not the same kind of
  money. Its caption shows e.g. “1 coupon · expires Dec 31”. The column exists only while at least
  one coupon for the balance’s currency is still available, not expired and has money left — once
  it is used up or expires, the card goes back to its two columns instead of showing a “—”. A
  coupon failure is only a `couponNote` under the card, like the bill failure: the balance and
  other data stay intact. The monthly spend column adds the coupon deduction back:
  `QueryBillOverview`’s `PretaxAmount` is the 应付金额 after coupons, so `PretaxAmount +
  DeductedByCoupons` is the spend before coupons; using a coupon lowers its remaining balance but
  does not lower the month’s spend. The coupon column is the remaining balance, not the amount used.
- **No STS**: an STS credential (RAM role / temporary AccessKey) needs a `SecurityToken` parameter in
  the signed request. The app does not send one, so only long-lived AccessKeys work.
- **Signature**: Alibaba Cloud's RPC signature is implemented in `AliyunRPCSignature` rather than
  pulled in as an SDK dependency:
  1. all parameters (except `Signature`) are sorted by name;
  2. each name and value is RFC3986-encoded (`A-Za-z0-9-_.~` stay, everything else becomes `%XY`
     with **uppercase** hex, a space becomes `%20` and never `+`);
  3. the canonical query string is **encoded a second time** to form the string to sign:
     `GET&%2F&<encoded query>`;
  4. `Signature = Base64(HMAC-SHA1(AccessKeySecret + "&", string to sign))`, and that value is
     RFC3986-encoded again when it goes into the query.
  Step 3 is the one that is easy to get wrong: skipping the second encoding does not raise an error,
  it just earns a permanent `SignatureDoesNotMatch`. `./Tools/render-preview.sh aliyun` pins the
  result against a value the official `aliyun-python-sdk-core` produces for the same parameters.
- **Credentials**: the AccessKey ID and the secret are two Keychain entries under
  `com.parussoft.DeepSeekStatus.aliyun` (`access-key-id`, `access-key-secret`). The secret is only
  used to sign requests — it is never sent over the wire.
- **State**: like the other two providers, `AliyunBalanceStore` is a `@MainActor`
  `ObservableObject` with a 5-minute timer, a refresh on wake / app activation, and a
  `refreshToken` so a reply that arrives after the credentials changed is discarded.
- **Always visible**: every provider's card is part of the panel from the start — none of them may
  disappear, because a card that hides itself takes its own switch with it (the switch lived inside
  the card it hid, so once you turned it off there was no way back). A card's control now only
  decides whether the app *queries* that provider, and the cards share one shape: the switch sits on
  the title row, the amount on the left of the next row, the action on the right. The LithosAI
  switch stops the balance checks (the card stays, with a one-line note); the Aliyun card asks for
  an AccessKey and, without one, makes **no request at all**. **Remove** in the editor deletes the
  key and stops the queries.
- **The Aliyun switch defaults to on**: the key `aliyunBalanceEnabled` used to mean "show the card"
  and defaulted to off. It now means "query Alibaba Cloud", and a missing key means on — a user who
  saved an AccessKey and then finds no balance is worse off than one extra request that finds
  nothing to send.

### 2.9 Auto-updates (Sparkle 2)
`Support/Updater.swift` wraps Sparkle 2, added as a Swift Package
(`https://github.com/sparkle-project/Sparkle`, `upToNextMajorVersion` from 2.6.0). Because the app is
an `LSUIElement` agent with no `MainMenu.xib`, the controller is created programmatically:

```swift
SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
```

- `Config/Info.plist` holds the three keys Sparkle needs — `SUFeedURL`, `SUPublicEDKey` and
  `SUEnableAutomaticChecks` — and is merged into the generated Info.plist (`GENERATE_INFOPLIST_FILE`
  stays `YES`). It must live **outside** `DeepSeekStatus/`, otherwise the file-system-synchronized
  group also copies it into `Contents/Resources`.
- `INFOPLIST_KEY_*` does **not** work for `SU*` keys: Xcode only honours its own allow-list, so those
  build settings are silently dropped (verified by building and inspecting the product).
- The EdDSA key pair lives in the login Keychain (account `ed25519`), created by Sparkle's
  `generate_keys`. The public key in `Config/Info.plist` must match the private key that signs
  releases; back the private key up with `generate_keys -x <file>`.
- `CURRENT_PROJECT_VERSION` (= `CFBundleVersion`) must grow with every release — Sparkle compares it,
  not `CFBundleShortVersionString`.
- The views never import Sparkle: `PopoverView` / `StatusPanelContent` take a `Binding<Bool>` plus a
  closure. That keeps `Tools/render-preview.sh` working, since it compiles the views with plain
  `swiftc` and only skips `Updater.swift` and the app entry point.
- Publishing: `./Tools/release.sh` builds Release, zips the app and writes a signed `appcast.xml`
  whose `--download-url-prefix` points at the GitHub release asset; `--upload` also creates/updates
  the release. Every release must upload `appcast.xml` as an asset, because `SUFeedURL` points at
  `releases/latest/download/appcast.xml`.

### 2.10 Monthly spend (back-calculated from the balance)

`Models/UsageLedger.swift` estimates **DeepSeek's** calendar month spend, because its balance API only
ever reports what is left:

```
spent = opening balance + recorded top-ups − current balance              (normal)
spent = official figure + top-ups since calibration + (balance then − balance now)   (calibrated)
```

Both paths clamp at zero. The figure sits in the right-hand column of `BalanceMoneyBlock`, and it is
deliberately the second largest type in the DeepSeek card (15 pt bold rounded, under the 17 pt
balance). Everything the user has to fill in by hand lives behind the small info button, not in the
card, because top-ups are rare and the explanation would otherwise make the panel taller than the
screen.

- **Cycle**: the Beijing-time calendar month (`DeepSeekPricing.calendar`), the same month the
  platform's usage page reports. The ledger rolls over on the first successful refresh on or after
  the 1st; no timer runs at midnight.
- **Opening balance**: the last reading from the previous month when it is no more than
  `boundaryGrace` (24 h) older than the month start, so a Mac that was asleep across midnight does
  not lose the first hours. Otherwise the first reading of the month becomes the opening balance and
  the card adds "Tracking since …", because the number cannot cover the whole month.
- **Calibration**: the balance API gives no month-to-date figure, but the platform's usage page
  does. The popover takes that number (`parseSpentAmount`, zero allowed) and stores a `Calibration`
  holding the figure, the balance and the recorded-credit total at that moment. It supersedes the
  opening-balance path: the official figure already includes everything up to that instant, so only
  later top-ups and later balance movement are added. It also removes the mid-month "Tracking
  since …" note, is cleared at a month rollover, and clears any detected top-up (that money is
  already inside the official figure). Calibration needs a successful reading; the overlay only
  exists while the store is `.loaded`. The input is only offered while the month's coverage is
  incomplete (`startedLate`: the first launch came mid-month, or the app missed the month boundary). Once
  calibrated, the popover shows just the calibration date and a Recalibrate link; a month tracked
  from its start says no calibration is needed, with a link to override. Neither case keeps an
  empty "required" field on screen.
- **Top-ups**: spending only ever lowers `toppedUpBalance`, so an increase is a top-up the app was
  not told about. That increase accumulates in `detected` — persisted, so a top-up made while the
  app was closed is still noticed on the next launch — and the info button gets an orange dot while
  the popover prefills the amount. The prefill rounds the increase up to a whole yuan
  (`suggestedTopUpAmount(forDetected:)`): the balance is sampled, so usage between the last check
  and the top-up check shrinks the rise — a ¥100 top-up can show as ¥99.97. The field stays
  editable. It is only drawn while a top-up is pending; otherwise the popover offers a manual-entry
  link instead. Recording it is not optional: without the amount the balance jump cancels real
  spending and `spent` clamps to 0. Prompts are dropped at a month rollover, because that top-up is
  already part of the new month's opening balance; an increase seen on the rollover sample is
  detected again by the same `record` call. Recording a top-up before the next refresh bumps the
  `toppedUpBalance` baseline so the same top-up is not prompted twice.
- **Popover**: `AccountSection` draws a scrim + card as an overlay on the card column. A real
  SwiftUI/AppKit popover would be a separate window below the panel's `.statusBar` level, and it
  would also count as "outside" to the panel's dismiss monitors. The overlay keeps the panel's
  height and pointer handling intact; the pointer-down scrim and the × close it, and `hidePanel()`
  closes it so it never survives a panel dismissal.
- **Storage**: one JSON blob in `UserDefaults` (`deepSeekUsageLedger`). Amounts are integer cents
  ("分"), never `Double`: the API hands out decimal strings, and integer cents keep the arithmetic
  exact and the JSON round-trip stable. Changing the API key clears the ledger, because the next
  key may belong to another account.
- **Limits**: the ledger only sees balance movement. An expiring granted balance is
  indistinguishable from spend, and a long stretch in which the app did not run cannot be split at
  the month boundary (hence "Tracking since …"). Both are stated in the README FAQ instead of being
  papered over.

`./Tools/render-preview.sh usage` pins the arithmetic: the first reading, month rollover with and
without a usable previous reading, top-up detection, recording a top-up (and recording it before the
next refresh, which must not prompt again), discarding a stale prompt, calibration and its rollover,
the JSON round trip, both amount parsers, and the whole-yuan prefill (99.97 → 100.00, which also puts
the 0.03 spent between the two readings back into the month).

### 2.11 Monthly spend from the providers' billing APIs

The other two cards do not need an estimate, because both providers expose the number:

- **LithosAI** — the console itself fetches `GET /api/billing/spend?start=YYYY-MM-DD&end=YYYY-MM-DD`
  on its billing page. It answers `{ "days": [{ "day", "modelId", "apiKeyId", "nanos", … }], "start",
  "end" }`; `LithosBalanceStore` sums `nanos` over the current **UTC** calendar month (the console
  groups spending by the UTC day a request was served) and rounds to cents (1 cent = 10,000,000
  nanos). It reuses the WebKit session cookies and the `X-Console-Csrf` header of `/api/me` and
  `/api/billing`. When that summary says the organization is not billed yet (`billed == false`), the
  spend request is skipped and the row is `$0.00`. The endpoint is not documented — it was read from
  the console bundle — so it may change; a failure leaves the balance intact and writes the reason
  under it, while a 401 still signs the card out.
- **Alibaba Cloud** — `QueryBillOverview` (BssOpenApi 2017-12-14) with `BillingCycle=YYYY-MM` (Beijing
  time) returns one `Data.Items.Item` per product, each carrying `PretaxAmount` (应付金额) and
  `DeductedByCoupons` (优惠券抵扣). The client sums `PretaxAmount + DeductedByCoupons` into integer
  cents, so the portion covered by coupons is included. It runs concurrently with the balance query,
  keeps the balance if the bill query fails, and stores that failure as `monthSpendNote`. Billing data
  lags up to a day and the current cycle is for reference, so the row is a close estimate rather than
  the final invoice.

Both figures are drawn by `BalanceMoneyBlock` — the same 余额 / 本月消费 columns as DeepSeek's
estimate — and share the `usage.spent` key. Their tooltips
(`lithos.balance.spendHelp` / `aliyun.balance.spendHelp`) say where the number comes from and that it
is billed rather than live, which is why neither card needs the DeepSeek info button. Nothing is
persisted: the number is refetched with the balance every five minutes.

**LithosAI's billing month can differ from the user's month.** Its UTC calendar month only lines up
with the user's local month for part of the month: positive offsets differ around the local start of
the month (UTC+8: 1st, 00:00–08:00), negative offsets around the end (UTC−5: last day,
19:00–24:00), and half-hour offsets and DST follow the same calendar arithmetic — nothing is fixed
to Beijing time. `LithosBalance.monthDivergence(at:timeZone:)` returns a `LithosMonthDivergence`
only while the user's current month and UTC's current month differ **and** the card's stored
`monthStart` is still that UTC month. The second condition keeps a card that is a few minutes behind
its five-minute refresh from being labelled as a time-zone difference when it is still showing the
old (locally matching) data. While a divergence exists, `AccountSection` draws a small clickable
**UTC** badge next to the LithosAI spend (`lithos.balance.monthBadge`); clicking it opens the
overlay driven by `LithosBalanceStore.isShowingMonthInfo`. The overlay explains the UTC-day grouping
and names the local date and time at which both calendars enter the same month
(`lithos.balance.monthInfo.*`, month names formatted in the UTC and local zones respectively). The
`AccountSection.localTimeZone` parameter defaults to `TimeZone.autoupdatingCurrent` and exists so the
offscreen snapshots and the self-check can pin a zone. Closing the panel or turning the switch off
clears `isShowingMonthInfo`, just as it clears the DeepSeek usage overlay. Outside the window — and
whenever the spend row is not loaded — the card renders exactly as before.

`AccountSection.spendSummary` adds the three figures up **per currency** (CNY first, then USD, no
exchange rate) and `spendTotalRow` draws the last row when at least two providers have a number, or
when a provider that should have one is missing — with one provider and nothing missing the "total"
would just repeat that card. The currencies are stacked on the right edge (the same edge as the
cards’ 本月消费 column) and each line names its currency (`人民币` / `美元`; `CNY` / `USD`), so
two currencies never read as one number or as a column to add up. A provider whose switch is on but
whose number is missing (signed out, or the balance / bill request failed) is not estimated: its
name is listed under the total as *Not counted*. DeepSeek without a key and Aliyun without an AccessKey are
treated as not set up rather than missing, because their cards already ask for one and a fresh
install should not open with a warning; the LithosAI switch, by contrast, is off by default, so
turning it on is an explicit request and a signed-out card does get listed.

## 3. Build & run

```bash
./Tools/build.sh            # Debug
./Tools/build.sh release    # Release
./Tools/build.sh run        # Debug, then relaunch the app
```

`Tools/build.sh` exports `TMPDIR`, `CLANG_MODULE_CACHE_PATH` and `SWIFT_MODULE_CACHE_PATH` into the
project's own `Build/` directory, so the build also works in environments where the system temp
directory is not writable (that was a real failure mode in a sandboxed shell:
`Couldn't create workspace arena folder … Operation not permitted`).

The Xcode project uses a file-system-synchronized root group, so adding a `.swift` file under
`DeepSeekStatus/` requires no `project.pbxproj` edit.

---

## 4. Pitfalls (measured, not guessed)

### 4.1 Never put a custom view in `NSStatusItem`

`NSStatusItem` continuously re-snapshots any view placed in the button:

```
-[NSStatusItem _updateReplicantsUnlessMenuIsTracking:]
  → -[NSStatusItem _redrawReplicantSnapshot:sourceView:]
    → -[NSView cacheDisplay:in:to:]
      → -[CALayer renderInContext:]
```

This runs regardless of whether anything is animating. Measured idle CPU: **~28%** with a SwiftUI
`TimelineView` + `Canvas`, **~24–30%** with Core Animation, and still **~23% with the animation
switched off entirely**. Handing a pre-rendered `NSImage` to `button.image` instead brings idle CPU
to **~0%** (0.00 s of CPU time over a 10 s window, as reported by `ps`).

### 4.2 Never KVO `button.effectiveAppearance` to swap the image

Setting the image re-triggers the appearance notification, which sets the image again: an infinite
loop that pinned a core at **~90%**. The appearance is therefore re-read once per second inside the
regular refresh instead.

### 4.3 Measure the panel with `NSHostingView`, not `NSHostingController.view`

`NSHostingController`'s view reports `fittingSize == .zero` before its first layout pass, so a window
sized from it comes out **0 pt tall** — the panel simply does not appear. Build an
`NSHostingView(rootView:)` directly to measure. In addition, once an `NSHostingView` becomes a
window's content view it forces the window to its own fitting size (keeping the top edge fixed), so
the window origin has to be corrected on the next run loop.

### 4.4 Don't draw into `NSImage(size:flipped:drawingHandler:)` for the status item

The drawing handler is re-invoked on every menu bar redraw rather than being cached, which measured
**~90% CPU**. Rasterize into an `NSBitmapImageRep` once and cache the resulting `NSImage`.

---

## 5. Tooling

### 5.1 Offscreen rendering

Renders the real SwiftUI views with `ImageRenderer`; no window, no screen recording permission.

```bash
./Tools/render-preview.sh              # → Preview/*.png
./Tools/render-preview.sh icons        # → App icon source images
./Tools/render-preview.sh balance      # → Preview/balance-*.png (real AppKit buttons, light + dark)
./Tools/render-preview.sh measure      # print the natural size of each view
./Tools/render-preview.sh schedule     # pricing schedule self-check
./Tools/render-preview.sh rates        # provider price sheet self-check (fixed tiers stay fixed)
./Tools/render-preview.sh usage        # monthly spend ledger self-check
./Tools/render-preview.sh aliyun       # Alibaba Cloud RPC signature + coupon summary + month spend self-check
./Tools/render-preview.sh lithos       # LithosAI UTC billing-month vs local-month divergence self-check
./Tools/render-preview.sh candidates   # menu bar color candidate sheet
```

`render-preview.sh` compiles every source file except `DeepSeekStatusApp.swift` (the `@main` entry
point) together with `Tools/Snapshot/main.swift` via `swiftc`, into `Build/snapshot/`.

The `preview` mode writes, among others: menu bar strips on light / dark / translucent-gray
backdrops in both periods, the two full panels, the aquarium, the weekly grid, the whale vector,
and animation breakdown sheets (`swim-phases.png`, `sleep-phases.png`).

Those `popover-*.png` renders go through `ImageRenderer`, which cannot draw AppKit-hosted controls —
buttons, toggles and pickers come out as yellow "unsupported" blocks. The `balance` mode therefore
renders through `NSHostingView` (`renderHosted`), and the images the README actually shows are the
`live-*.png` captures from 5.2.

### 5.2 Runtime diagnostics

```bash
DEEPSEEK_STATUS_DIAGNOSTICS=1 \
DEEPSEEK_STATUS_CAPTURE="$PWD/Preview" \
  ./Build/DerivedData/Build/Products/Debug/DeepSeekStatus.app/Contents/MacOS/DeepSeekStatus
```

Prints the status item button's frame, its on-screen rect, the panel window's frame, level and
content size, whether the panel is fully inside `visibleFrame`, and how many frames the SwiftUI
canvas drew in the last two seconds. It also writes `live-menubar-1.png`,
`live-menubar-2.png` and `live-panel-<period>.png` into the capture directory using
`cacheDisplay` — which goes through the view's own drawing path and therefore needs no screen
recording permission. The app terminates itself after a few seconds.

Environment variables:

| Variable | Effect |
| --- | --- |
| `DEEPSEEK_STATUS_DIAGNOSTICS=1` | Run the self-check above and exit |
| `DEEPSEEK_STATUS_CAPTURE=<dir>` | Where the diagnostics write their PNGs |
| `DEEPSEEK_STATUS_CAPTURE_DELAY=<seconds>` | Delay the panel capture so the balance requests have settled |
| `DEEPSEEK_STATUS_PREVIEW=peak\|offPeak` | Force a period at launch (used for screenshots) |
| `DEEPSEEK_STATUS_SCHEDULE_MODE=week\|calendar` | Pick the schedule view the panel opens on (used for screenshots) |
| `DEEPSEEK_STATUS_CHECK_UPDATES=1` | Run one update check and report what Sparkle finds |

Refreshing the README images:

```bash
./Tools/build.sh                                                     # Debug app for the live captures
./Tools/render-preview.sh && ./Tools/render-preview.sh balance       # Preview/*.png + balance-*.png
for period in peak offPeak; do
  DEEPSEEK_STATUS_DIAGNOSTICS=1 DEEPSEEK_STATUS_CAPTURE="$PWD/Preview" \
  DEEPSEEK_STATUS_CAPTURE_DELAY=2.4 DEEPSEEK_STATUS_PREVIEW=$period \
    ./Build/DerivedData/Build/Products/Debug/DeepSeekStatus.app/Contents/MacOS/DeepSeekStatus
done
```

The panel is captured with whatever the app currently has — a saved API key shows its real balance.
For the weekly view, run once more with `DEEPSEEK_STATUS_SCHEDULE_MODE=week` and keep that PNG as
`live-panel-week.png`; `live-panel-calendar.png` is a copy of the default calendar capture.

### 5.3 Regenerating the app icon

```bash
./Tools/render-preview.sh icons Preview/AppIcon
cp Preview/AppIcon/*.png DeepSeekStatus/Assets.xcassets/AppIcon.appiconset/
```

---

### 5.4 Publishing a release

```bash
./Tools/release.sh            # Release build + signed Build/release/archives/appcast.xml
./Tools/release.sh --upload   # ...and create/upload the GitHub Release (needs gh)
```

The script shells out to Sparkle's tools, which SwiftPM unpacks into
`Build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/` on the first build.

There is **no CI and no GitHub Actions**: the release is built, signed, notarized and uploaded from
the maintainer's Mac by that script, so the published binary is exactly the local build. The
`appcast.xml` must be uploaded as a release asset every time — the in-app `SUFeedURL` points at
`releases/latest/download/appcast.xml`, so a release without it silently stops updates.

With `--upload` the script tags `HEAD` as `v<version>` and pushes the tag *before* calling
`gh release create`, so the local repository and GitHub always end up with the same tag object.
Letting `gh` create the tag instead leaves the local clone without it — which is exactly what
happened with `v1.4`. A dirty worktree does not block the upload, but the script says so, because
the tag then points at `HEAD` rather than at the tree that was just packed.

## 6. Verification

`./Tools/render-preview.sh schedule` covers 13 boundary cases — 09:00, 12:00, 14:00 and 18:00 from
both sides, the Friday-evening-to-Monday-morning span, and time-zone independence
(`America/Los_Angeles`, `Europe/London`, `Asia/Tokyo`, `UTC`). All of them pass, e.g.:

```
✅ 周一 08:59 → Off-peak hours，下次切换 today 09:00（转为Peak hours）
...
✅ 时区无关性：周一 10:30 北京时间 = Peak hours（与本地时区无关）
全部通过 ✅
```

`./Tools/render-preview.sh usage` covers the ledger arithmetic: the first reading (spend 0, and
tracking starts mid-month), a balance drop (spend), a top-up discovered from `toppedUpBalance` — and
the estimate collapsing to 0 until it is recorded — recording that top-up (the estimate recovers),
a month rollover (the last reading becomes the opening balance; last month's top-ups, prompts and
the calibration are dropped), a month-long gap (start over from the current balance), and the
official-figure calibration (adopt the figure, keep counting from it, keep new top-ups out of the
way):

```
✅ 第一次读数消费为 0
✅ 余额 100 → 87.66 = 消费 12.34 — 1234
✅ 充值余额 +100 → 发现充值 100 — 10000
✅ 充值没登记时消费被抵掉
✅ 登记充值后消费恢复为 12.34 — 1234
✅ 先登记再刷新不会重复提示这笔充值
✅ 账本 JSON 往返不变形
✅ 校准后直接采用官网数字 — 5000
✅ 校准后余额再降 1.00 = 51.00 — 5100
...
用量账本全部通过 ✅
用量账本全部通过 ✅
```

`balance` also renders `balance-both-hover.png`, which seeds `ProviderRateRows` with
`previewHoveredModel` so the hover bubble can be inspected without a running app (the real bubble only
appears while the pointer sits on a row, and the panel is a `.nonactivatingPanel`, so `.onHover` is not
used — see `HoverArea`).

Two pitfalls are baked into that bubble, both found by looking at a real screenshot rather than the
offscreen render:

- It is an overlay of the whole price block (row positions come from a `RowFrames` preference), not of
  the hovered row. As a row overlay it was a *sibling* of the rows below and of the limited-time
  footnote, which are drawn later, so both texts bled through each other.
- It always drops down, never flips up. Flipping made the same gesture land in two different places
  depending on the row, and the upward variant covered the row's own name. To make an always-down
  bubble fit, the price block keeps 8pt of room below its last line, so even the bottom row's bubble
  stays inside the card instead of poking into the schedule section below.
- It has no shadow. A shadow pushed the popover into an offscreen composition, and macOS's
  window-picker in screenshot mode kept highlighting the app behind the panel while the bubble was up.
  A stroke plus a slightly lighter fill is enough separation.
- Rows the bubble covers are hidden (opacity 0, layout untouched) while it is up, together with the two
  footnote lines. Otherwise the bubble's bottom edge slices whichever row it lands on and the half
  glyphs below it read as text bleeding through.

`./Tools/render-preview.sh lithos` pins the UTC billing-month marker to real calendar arithmetic:
UTC+8 only marks 1 January 00:00–08:00 (gone at exactly 08:00), UTC−5 marks 31 December
19:00–24:00 (gone at local midnight), UTC+5:30 / UTC+14 / UTC−3:30 end at 05:30 / 14:00 / midnight
local, London's July DST window ends at 01:00, UTC and winter London never mark, and a card whose
`monthStart` is not the current UTC month (a refresh still in flight) is not marked. The `balance`
mode renders `balance-lithos-month-marked.png`, `balance-lithos-month-normal.png` and
`balance-lithos-month-info.png` for visual review of the badge and the click explanation. Its
default `Date()` cases keep their spend `monthStart` away from the UTC month start so the generic
previews stay in the unmarked state.

`./Tools/render-preview.sh rates` guards the price sheet: every LithosAI tier of every model on sale
must read the same in both periods and fold back to its published output price ÷ $1.20, never get a
"now" mark, and DeepSeek must mark exactly one row matching the current multiplier. It also fails when
a tier exists in the app that the list of published prices doesn't know about. It was added after the
period multiplier was divided into the fixed tiers once, which doubled every LithosAI price off-peak:

```
✅ LithosAI DeepSeek V4.1 Flash Base（输出 $0.6）@ Off-peak hours = ×0.50（应为 ×0.50）
...
价目全部通过 ✅
```

```
✅ 规范化请求串按参数名排序
✅ RFC3986 编码（空格→%20、~ 不编码）= a%20b~c%2Ad%2Fe
✅ 签名与官方 SDK 一致 = opgKdzMEG8e1CWDdfIU+KnxvWOk=
阿里云签名全部通过 ✅
✅ 一页优惠券响应能解码
✅ 按币种汇总：CNY 和 USD 各一条
✅ CNY 只算可用、未过期且余额为正的券
✅ CNY 剩余金额 = 25.00 + 5.50 = 30.50（不是面值）
…
阿里云优惠券汇总全部通过 ✅
✅ 本月消费 = 应付金额 + 优惠券抵扣（含字符串金额和缺省抵扣字段）
✅ 空账单总览按 0 处理
✅ 缺少 PretaxAmount 的账单行不能解码
✅ 坏 JSON 返回 nil
阿里云本月消费全部通过 ✅
```

A panel placement check on a 2560×1410 display, with the status item at `(1359, 1414, 46, 22)`:

```
面板窗口=(1406.0, 228.0, 320.0, 1176.0)   ← centred under the icon and clamped into visibleFrame
屏幕可见区域=(0.0, 0.0, 2560.0, 1410.0)
面板是否完全在可见区域内=true
最近 2 秒 SwiftUI 画布重绘 30 帧 ≈ 15.0 fps（只剩下已打开的面板水族箱）
```

With the panel closed, idle CPU is 0.0% and the menu bar icon does not repaint (two captures taken
0.6 s apart are byte-identical).

---

## 7. Notes and limitations

- Screen recording is not available in the environment this app was developed in
  (`screencapture` fails with "could not create image from display"), which is why verification
  relies on offscreen `ImageRenderer` output plus `cacheDisplay` captures from inside the app.
- The holiday source is Apple’s public China calendar rather than EventKit: the app never reads or
  changes the user’s Calendar database and therefore requests no calendar permission.
- The app is signed with a Developer ID and notarized. `Tools/release.sh` additionally re-signs
  Sparkle's nested helpers (`Autoupdate`, `Updater.app`, and the two XPC services), which
  `xcodebuild` leaves ad-hoc — notarization rejects them otherwise.
- `WhaleStatusItemView` (Core Animation) is compiled but unused. Re-enabling it means solving the
  status item snapshot cost from section 4.1 first.
