## Ticker Bar 1.5.1

A share watchlist that lives in the Mac menu bar: 30 boxes (5 across, 6 down), up to 3 starred
prices shown right in the menu bar, what you own, price alerts, market news and a percentage-change calculator.

### Features

- Type a ticker in an empty box and press Return. US codes as they are (`NVDA`), ASX codes end in
  `.AX` (`BHP.AX`). `ASX:BHP`, `NASDAQ:NVDA` and `NYSE:IBM` also work.
- Each box shows the price, the day's change, and a small chart of the day including pre-market
  and after hours.
- **Star** up to 3 boxes to show their prices in the menu bar.
- **Countdown** to the US and ASX opening and closing, in your own time. Weekends and the usual
  holidays are allowed for, but a one-off closure may be missed.
- **Bigger chart**: click a box for 1 day, 5 days, 1 month, 6 months, 1 year or 5 years.
  Move the mouse over it to read a price. A bar below shows where today's price sits in its 52-week range.
- **Compare** a share with another, or with the S&P 500, Nasdaq or ASX 200.
- **Holdings**: add each purchase to see your average price, today's change and your gain or loss, with a
  total for each currency and one for everything in your main currency, at today's exchange rate.
  Brokerage and dividends aren't included.
- **Price alerts**: get told once when a share rises or falls to your price, by notification, by sound
  and in the menu bar. You can also be told when anything you own moves 3%, 5% or 10% in a day.
  Ticker Bar has to be open, so you can have it open when your Mac starts.
- **Today's total** in the menu bar, if you want it. The eye button hides your amounts.
- **Notes** on each share, and **drag** the ☰ on a box to move it.
- **News**: headlines for the US market, the ASX, your own shares, or one company.
- **Six skins**: Plum, Black, Mizzle, Sunset, Neon and Ocean.
- Updates every 15 seconds while a market is trading, every 5 minutes when it's closed.
- **% change calculator**: type From and To, or From and Change %, and the other fills in.
  Click a price to use it as From.

### Menu bar

- **Click** the chart icon to show or hide the window. The red button hides it too.
- **Right-click** for Show prices, Refresh now, today's total, Hide my amounts and Quit.
- Ticker Bar also has a **Dock icon**: click it to bring up the prices.

### Prices

Prices come from Yahoo Finance's unofficial feed, with Nasdaq as a backup for US shares. They can
be delayed or stop working if those services change, so don't rely on them for trade entries or alerts.
Headlines come from Yahoo Finance's RSS feeds and open on the web in your browser.
Ticker Bar is not affiliated with Yahoo or Nasdaq, and nothing it shows is financial advice.

### Privacy

Your watchlist, holdings and alerts are kept only on your Mac. Ticker Bar sends Yahoo and Nasdaq the codes
it needs prices, charts, exchange rates or news for, and never how many you own, what you paid or your notes.

## Install

Download `Ticker Bar.zip`, unzip, and move `Ticker Bar.app` to your Applications folder.
It works on Apple Silicon and Intel Macs, and needs macOS 13 or later.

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

The script tests the rules first, then builds for Apple Silicon and Intel. The app icon is `AppIcon.icns`. Settings you may want to change (grid size, how many
starred prices, refresh times) are at the top of `TickerBar.swift`.

## Licence

Released under the GNU General Public License v3.0. See [LICENSE](LICENSE). This software comes with
no warranty.
