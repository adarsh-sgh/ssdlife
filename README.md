# SSDLife — daily SSD writes and swap activity on macOS

SSDLife is an open-source Mac menu bar app that measures **how many GB your Mac writes to its internal SSD each day**. It shows seven days of history, tracks swap-outs and can alert you to a high daily total or a high seven-day average.

Use it to spot a change in disk activity and check whether a fix worked. To identify a process, pair it with [Activity Monitor](#which-process-is-writing-to-disk-while-my-mac-is-idle). SSDLife cannot measure physical NAND wear, read SMART health or predict drive failure.

![SSDLife menu bar and settings with sample data showing 62 GB written today, seven daily totals and two adjustable limits](docs/ssdlife.png)

*Illustrative readings. Your history starts with the first successful sample.*

## Install

```sh
brew install adarsh-sgh/tap/ssdlife
ssdlife measure 60        # writes over the next minute, no app needed
open "$(brew --prefix ssdlife)/SSDLife.app"   # menu bar app for daily history and alerts
```

Homebrew builds from source on your Mac, so there is no Gatekeeper prompt. Requires macOS 13+ and Xcode or the Command Line Tools (Swift 5.9+). Tested on Apple silicon. No third-party dependencies.

To build manually:

```sh
git clone https://github.com/adarsh-sgh/ssdlife.git
cd ssdlife
Scripts/test.sh
Scripts/package.sh --app-only
open dist/SSDLife.app
```

Click the drive icon in the menu bar. Choose **Allow notifications** for alerts. The gear opens limits and launch-at-login settings. To keep a manual build, move it to Applications before enabling launch at login. [Packaging and signing guide](docs/packaging.md).

## Command line and AI agents

Every command is read-only and needs no administrator privileges. Add `--json` for machine-readable output.

| Command | What it answers |
| --- | --- |
| `ssdlife measure [SECONDS]` | How much is being written right now? Counts SSD bytes and swap-outs over the interval (default 60 s) and projects GB/day. Works without the app. |
| `ssdlife status` | How much was written today and each of the last 7 days, the 7-day average, and whether limits are exceeded. History requires the menu bar app to be running. |
| `ssdlife --check` | Raw counters since boot. |

```console
$ ssdlife status --json
{
  "complete_days" : 6,
  "daily_limit_exceeded" : true,
  "history" : [ { "complete" : true, "date" : "2026-12-20", "swap_out_pages" : 18120, "written_gb" : 48.3 }, … ],
  "history_available" : true,
  "limits" : { "daily_enabled" : true, "daily_gb" : 100, "weekly_average_gb" : 50, "weekly_enabled" : true },
  "today" : { "complete" : false, "date" : "2026-12-21", "swap_out_pages" : 184320, "written_gb" : 124.6 },
  "weekly_average_gb" : 62.4,
  "weekly_limit_exceeded" : true,
  …
}
```

A typical agent workflow for "my Mac writes too much": run `ssdlife measure 300 --json`, find candidates in **Activity Monitor → Disk** ([steps](#which-process-is-writing-to-disk-while-my-mac-is-idle)), pause one suspected workload, and measure again. Exit status: 0 ok, 1 counter error, 3 counters reset during `measure`, 64 usage error.

## Why is my Mac writing 100 GB a day to the SSD?

A single game install, large download, VM image or clean build can dominate one day. Repeated writes during quiet periods are a better reason to investigate. Compare today's total with the previous week and check whether writes continue after the workload finishes.

| Alert | Default trigger | When it fires |
| --- | --- | --- |
| Daily total | More than 100 GB since local midnight or the first reading | Once per day, including partial days |
| Seven-day average | More than 50 GB/day across at least five complete days in the previous seven finished dates | Once when the average crosses the limit. It rearms after an eligible average falls to the limit or below. |

Both limits and switches are independent. One GB is one billion bytes. The limits are adjustable write budgets. Crossing a budget does **not** establish that an SSD is damaged. One 300 GB day plus six 10 GB days averages 51.4 GB/day, so a single transfer can affect both alerts.

## Which process is writing to disk while my Mac is idle?

1. Run `ssdlife measure 300`, or refresh the menu bar app and record the total. Open **Activity Monitor → Disk**, select **View → All Processes** and sort by **Bytes Written**. Note the largest counters.
2. Wait five minutes. Refresh again and compare increases. A process with a large historical total may have stopped writing hours ago.
3. If a developer tool is active, check Docker containers, VM disks, build caches and local databases. If a logging process stands out, look for repeating messages in Console. Also check sync clients and active downloads.
4. Pause one suspected workload you control, then repeat for the same interval. A drop is evidence worth investigating. Avoid deleting logs or disabling macOS services based on one reading.

SSDLife counts writes across the internal device. Activity Monitor reports process activity, which can include other disks. The two views may differ. See [Apple's disk activity guide](https://support.apple.com/guide/activity-monitor/actmntr1005/mac).

## Does high swap usage mean my SSD is wearing out?

**Swap Used** shows space occupied now. **Swap-outs** count pages moved out of memory over time. A Mac can show several GB of swap in use with little new swap activity.

Compare the change in swap-outs with the change in disk writes. If both rise, inspect [Memory Pressure in Activity Monitor](https://support.apple.com/guide/activity-monitor/actmntr1004/mac) and repeat after closing a memory-heavy workload. SSDLife never adds swap pages to SSD bytes or claims a specific share of the writes came from swap.

## Check disk writes from Terminal

```console
$ ssdlife measure 300
1.25 GB written in 300s → 15.00 GB/hour, ~360 GB/day if sustained
Swap-outs: 120 pages
```

`measure` rejects an interval that spans a reboot or driver reset. Raw `--check` readings include everything since boot; compare two readings from the same boot only.

## How SSDLife handles sleep, reboots and missing data

- **Sampling.** Every five minutes while awake, with additional readings on launch, manual refresh, sleep and wake. The app never schedules a wake. It uses the internal [IOKit write counter](https://developer.apple.com/documentation/iokit/kioblockstoragedriverstatisticsbyteswrittenkey) and Mach swap-out statistics. External drives are excluded.
- **Overnight sleep.** A valid increase across one midnight goes to the later date. A gap spanning multiple midnights leaves the increase unassigned. Missing days never count as zero.
- **Restarts.** A relaunch can recover the difference if the boot and driver are unchanged. A reboot or counter reset starts a fresh baseline and preserves recorded totals. Frequent shutdowns can leave too few complete days for a weekly alert.
- **Privacy.** The app stores recent counters, totals and alert state in `~/Library/Application Support/SSDLife/state.json` and preferences in UserDefaults. It collects no filenames or process histories and sends no telemetry. No administrator privileges are required on the tested Mac.

## Development

Run `Scripts/test.sh` to replay counter resets, clock changes, sleep gaps, notification thresholds and persistence failures. The [counter reader](Sources/SSDLife/Counters.swift), [daily accounting and alert rules](Sources/SSDLife/Monitor.swift) and [tests](Tests/SSDLifeTests/MonitorTests.swift) show how measurements are derived.

For bug reports, include the macOS version, Mac model, whether the Mac restarted and the output of `ssdlife status --json`. Omit serial numbers, private paths and raw logs.

[MIT license](LICENSE)
