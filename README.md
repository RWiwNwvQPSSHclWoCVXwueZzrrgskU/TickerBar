## Ticker Bar 1.3

A share watchlist that lives in the Mac menu bar: 30 boxes (5 across, 6 down), up to 3 starred
prices shown right in the menu bar, and a percentage-change calculator.

### Features

- Type a ticker in an empty box and press Return. US codes as they are (`NVDA`), ASX codes end in
  `.AX` (`BHP.AX`). `ASX:BHP`, `NASDAQ:NVDA` and `NYSE:IBM` also work.
- Each box shows the price, the day's change, and a small chart of the day including pre-market
  and after hours.
- **Star** up to 3 boxes to show their prices in the menu bar.
- US and ASX market status at the top (open, pre-market, after hours, closed).
- Updates every 15 seconds while a market is trading, every 5 minutes when it's closed.
- **% change calculator**: type From and To, or From and Change %, and the other fills in.
  Click a price to use it as From.

### Menu bar

- **Click** the chart icon to show or hide the window. The red button hides it too.
- **Right-click** for Show prices, Refresh now and Quit.
- Ticker Bar also has a **Dock icon**: click it to bring up the prices.

### Prices

Prices come from Yahoo Finance's unofficial feed, with Nasdaq as a backup for US shares. They can
be delayed or stop working if those services change, so don't rely on them for trade entries.
Ticker Bar is not affiliated with Yahoo or Nasdaq, and nothing it shows is financial advice.

## Install

Download `Ticker Bar.zip`, unzip, and move `Ticker Bar.app` to your Applications folder.
The release is built for Apple Silicon Macs and needs macOS 13 or later.

### Opening it the first time

The app is ad-hoc signed but not notarized by Apple (that needs a paid developer account), so macOS
warns you the first time you open it. Right-click the app and choose **Open**. If macOS still won't
open it, go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.

## Building

Requires macOS 13 or later and the Xcode Command Line Tools (`xcode-select --install`).

```bash
bash build.sh
open "Ticker Bar.app"
```

The script builds for the Mac it runs on. Put an `AppIcon.png` (square, ideally 1024 × 1024) or
`AppIcon.icns` next to it for the app icon. Settings you may want to change (grid size, how many
starred prices, refresh times) are at the top of `TickerBar.swift`.

## Licence

Released under the GNU General Public License v3.0. See [LICENSE](LICENSE). This software comes with
no warranty.
