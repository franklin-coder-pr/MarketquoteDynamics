# Market Quote Dynamics — Part 1

**A quote-activity measurement framework for MetaTrader 5.**

Market Quote Dynamics observes the incoming quote stream of a single symbol, aggregates updates into fixed-length observation windows, and exports one row of microstructure statistics per completed window to CSV.

It does not trade, generate signals, or contain predictive logic. It is a research instrument for collecting a documented dataset about how quotes arrive and how prices behave between successive updates.

The objective is simple: turn the incoming quote stream into structured data that can be examined independently.

---

## Overview

Most retail market research starts with price bars. However, bars discard information about the activity that occurred between their open and close.

They do not directly tell us:

- How many quote updates arrived during a given interval.
- How the spread behaved throughout that interval.
- How far the midpoint travelled.
- Whether that movement was predominantly directional or consisted mostly of back-and-forth movement.

Market Quote Dynamics records these measurements over fixed observation windows.

Each completed window produces one CSV row containing:

| Measurement | Description |
|---|---|
| Quote intensity | Number of valid quote updates received |
| Spread behaviour | Mean, minimum, and maximum spread |
| Net displacement | Signed midpoint change across the window |
| Total movement | Accumulated absolute midpoint movement |
| Movement efficiency | Absolute net displacement relative to total movement |

Two instruments with similar volatility can exhibit very different quote activity. Likewise, two instruments with similar quote counts can have very different spread behaviour.

Those differences are what this dataset is intended to make measurable.

## How It Works

The incoming quote stream is divided into fixed-length observation windows.

```text
Incoming quotes
 •  •••  •   ••  • •••   ••  •    •  •••
       │
       ▼
┌─────────────────────────────────────┐
│       Fixed Observation Window      │
│                                     │
│  Quote count                        │
│  Spread statistics                  │
│  Midpoint displacement              │
│  Accumulated movement               │
│  Movement efficiency                │
└─────────────────────────────────────┘
       │
       ▼
    CSV Row
```

The measurement engine processes accepted quote updates and maintains the required statistics for the currently open window.

When a window closes, its measurements are assembled into a record and passed to the CSV export layer.

The process repeats for the duration of the collection session.

---

## What It Measures

### 1. Quote Validation

A quote update is accepted when `SymbolInfoTick()` succeeds and the returned bid and ask satisfy the following conditions:

- Both values are finite.
- Both values are greater than zero.
- Ask is greater than or equal to bid.

An update that fails these checks is classified as invalid.

### 2. Per-Quote Measurements

For every accepted quote update \(i\), the following values are calculated.

| Quantity | Definition |
|---|---|
| Midpoint | \(m_i = (\text{bid}_i + \text{ask}_i)/2\) |
| Spread | \(s_i = (\text{ask}_i-\text{bid}_i)/\text{SYMBOL\_POINT}\) |

Spread is expressed in points using the symbol's `SYMBOL_POINT` value.

### 3. Per-Window Measurements

For a closed observation window containing \(q\) accepted quotes:

| Metric | Definition | Undefined when |
|---|---|---|
| `quotes` | Number of accepted quotes | Never; zero is valid |
| `invalid_quotes` | Number of rejected updates | Never |
| `spread_avg_points` | \(\frac{1}{q}\sum s_i\) | \(q=0\) |
| `spread_min_points` | \(\min(s_i)\) | \(q=0\) |
| `spread_max_points` | \(\max(s_i)\) | \(q=0\) |
| `first_mid` | First accepted midpoint, \(m_1\) | \(q=0\) |
| `last_mid` | Last accepted midpoint, \(m_q\) | \(q=0\) |
| `net_displacement_points` | \((m_q-m_1)/\text{point}\) | \(q=0\) |
| `total_movement_points` | \(\sum_{i=2}^{q}|m_i-m_{i-1}|/\text{point}\) | \(q=0\) |
| `movement_efficiency` | \(|\text{net displacement}|/\text{total movement}\) | \(q=0\) or total movement is zero |

### Understanding Movement Efficiency

Movement efficiency measures how much of the accumulated midpoint movement contributed to the final displacement.

\[
E = \frac{|\text{Net Displacement}|}{\text{Total Movement}}
\]

Its value lies between 0 and 1 when defined.

- Values closer to 1 indicate that accumulated movement was predominantly directional.
- Values closer to 0 indicate that much of the accumulated movement was offset by movement in the opposite direction.

This is a descriptive measurement, not a prediction of future price direction.

**Important:** Movement efficiency depends on the quote sampling rate as well as the instrument's behaviour. Comparisons between symbols should therefore account for differences in quote delivery rates.

---

## Measurement Conventions

Several implementation details are important when interpreting the exported dataset.

**Point scale**

`SYMBOL_POINT` is captured once during initialisation. It provides the common price-unit reference for every point-valued column in the collection.

**Single-quote windows**

A window containing one accepted quote has zero total movement. Movement efficiency is undefined and is exported as an empty field, not as `0.0` or `1.0`.

**Empty windows**

When `InpRecordEmptyWindows = true`, windows containing no accepted quotes are still exported.

Their price-related measurements remain empty, and `has_quotes` is set to `0`.

**Undefined measurements**

Undefined values are represented by empty CSV fields rather than numerical zeroes. This prevents downstream analysis from confusing an unavailable measurement with an actual measured zero.

**Midpoint precision**

Midpoints are recorded to one decimal place beyond the symbol's configured digits. This allows first and last midpoint values to be reconciled with net displacement without half-point rounding drift.

---

## CSV Output

Market Quote Dynamics exports one CSV file per symbol.

**Location**

```text
<Terminal Data Folder>\MQL5\Files\MarketQuote\
    MarketQuoteDynamics_<symbol>.csv
```

The output folder is created automatically.

**File characteristics**

- Format: CSV
- Encoding: UTF-8
- Delimiter: Comma
- Header: Written once
- Export: Appended per observation window
- Schema: Validated before appending

### CSV Schema — Version 1

The exported file contains 19 columns.

| # | Column | Type / Precision | Description |
|---:|---|---|---|
| 1 | `run_id` | Text | Collection session identifier |
| 2 | `symbol` | Text | Chart symbol |
| 3 | `digits` | Integer | `SYMBOL_DIGITS` at collection start |
| 4 | `point` | Decimal | `SYMBOL_POINT` at collection start |
| 5 | `window_start` | Datetime | Server time of window opening |
| 6 | `window_end` | Datetime | Server time of window closing |
| 7 | `window_seconds` | Integer | Configured window length |
| 8 | `quotes` | Integer | Accepted quote updates |
| 9 | `invalid_quotes` | Integer | Rejected quote updates |
| 10 | `has_quotes` | 0 / 1 | Whether the window contains accepted quotes |
| 11 | `partial` | 0 / 1 | Whether the window closed before its configured duration |
| 12 | `spread_avg_points` | 1 decimal | Mean spread |
| 13 | `spread_min_points` | 1 decimal | Minimum spread |
| 14 | `spread_max_points` | 1 decimal | Maximum spread |
| 15 | `first_mid` | Digits + 1 | First accepted midpoint |
| 16 | `last_mid` | Digits + 1 | Last accepted midpoint |
| 17 | `net_displacement_points` | 1 decimal | Signed midpoint displacement |
| 18 | `total_movement_points` | 1 decimal | Accumulated absolute midpoint movement |
| 19 | `movement_efficiency` | 6 decimals | Absolute net displacement divided by total movement |

The `run_id` combines the UTC collection start time with a four-character hexadecimal instance discriminator.

Example:

```text
20261201-083000Z-1A2B
```

### Example CSV Records

```csv
run_id,symbol,digits,point,window_start,window_end,window_seconds,quotes,invalid_quotes,has_quotes,partial,spread_avg_points,spread_min_points,spread_max_points,first_mid,last_mid,net_displacement_points,total_movement_points,movement_efficiency
20261201-083000Z-1A2B,EURUSD,5,0.00001,2026.12.01 11:30:00,2026.12.01 11:31:00,60,384,0,1,0,12.4,8.0,31.0,1.168445,1.168661,21.6,104.3,0.207100
20261201-083000Z-1A2B,EURUSD,5,0.00001,2026.12.01 11:31:00,2026.12.01 11:32:00,60,1,0,1,0,9.0,9.0,9.0,1.168661,1.168661,0.0,0.0,
20261201-083000Z-1A2B,EURUSD,5,0.00001,2026.12.01 11:32:00,2026.12.01 11:33:00,60,0,2,0,0,,,,,,,,
```

The examples illustrate three different situations:

1. A window containing multiple quotes and measurable midpoint movement.
2. A window containing one accepted quote, for which movement efficiency is undefined.
3. A window containing no accepted quotes and two rejected updates.

---

## Timing Model

Observation windows are not derived from candle boundaries or quote arrival timestamps.

Instead, window duration is measured using `GetTickCount64()`, a monotonic clock.

This separates measurement duration from changes in broker server time, daylight-saving adjustments, and broker time offsets.

The timing model follows these rules:

- Windows advance by exactly one configured interval per rotation.
- Rotation is checked in both the incoming tick path and a 200 ms timer.
- A quote cannot be credited to a window whose measured duration has already elapsed.
- If the terminal is stalled or timer execution is delayed, missed windows are emitted as zero-quote rows with their corresponding time boundaries.
- A safety limit of `QD_MAX_ROTATIONS_PER_CALL = 10000` prevents an excessive rotation backlog from hanging a single call.

Any remaining rotations are processed on the following call.

**Timestamp distinction**

`window_start` and `window_end` are server-time labels obtained through `TimeCurrent()`. Actual elapsed duration is measured using the monotonic clock.

If broker server time shifts during collection, the displayed timestamps can shift while the measured window durations remain correct.

---

## Reliability and Data Integrity

The export process is designed for continuous collection on a live chart.

### File Handling

A single file handle is maintained during the collection session:

- Opened during `OnInit()`.
- Used to append completed records.
- Closed during `OnDeinit()`.

No file access is performed on the incoming tick path.

### Append Validation

Before appending, the existing file is checked:

- Its first line must match the current 19-column schema.
- Its final byte must be a line break.

A foreign header causes a hard failure, with a documented remedy.

If the file ends inside an incomplete row, the incomplete row is terminated and the repair is reported once per session.

### Write Recovery

A failed write receives one recovery attempt using a fresh file handle.

A successful `FileWrite()` is never retried, preventing duplicate rows caused by retrying an already successful write.

### Window Reconciliation

At shutdown, the collector compares:

```text
completed + partial
```

against:

```text
written + skipped + dropped
```

A warning is logged if the totals disagree.

### Graceful Shutdown

During deinitialisation:

1. Queued completed windows are exported first.
2. The currently open window is exported as a partial window, provided its measured remainder rounds to at least one second.

This avoids creating zero-length records during rapid start-and-stop cycles.

### Flushing

`InpFlushEachWindow` requests a file flush after every exported window.

`FileFlush()` does not return a success result. Consequently, the implementation treats flushing as a request to the terminal, not as proof of durable storage.

### Panel Isolation

The information panel is a presentation component only.

It owns chart objects using the `QD_PANEL_*` prefix and refreshes once per second outside the tick path.

A panel failure does not interrupt quote collection.

---

## Inputs

The EA exposes the following configuration parameters.

| Group | Input | Default | Description |
|---|---|---|---|
| Observation | `InpObservationSeconds` | `60` | Observation window length in seconds |
| CSV Export | `InpCsvEnabled` | `true` | Enable CSV output |
| CSV Export | `InpCsvAppend` | `true` | Append to an existing collection file |
| CSV Export | `InpFlushEachWindow` | `true` | Request a flush after every window |
| CSV Export | `InpRecordEmptyWindows` | `true` | Export windows containing zero accepted quotes |
| Panel | `InpPanelVisible` | `true` | Show the information panel |
| Panel | `InpPanelFont` | `Consolas` | Panel font |
| Panel | `InpPanelFontSize` | `9` | Font size in points |
| Panel | `InpPanelBackground` | `C'28,31,36'` | Background colour |
| Panel | `InpPanelText` | `C'214,219,226'` | Text colour |
| Panel | `InpPanelAccent` | `C'86,166,224'` | Accent colour |

The on-chart panel displays:

- Symbol and point configuration.
- Observation window length.
- Completed window count.
- Accepted and invalid quotes in the current window.
- Elapsed time of the current window.
- Last empty window.
- CSV mode.
- Number of exported rows.

---

## Installation

### Requirements

- MetaTrader 5 terminal.
- MetaEditor.
- No DLLs.
- No third-party libraries.
- No external dependencies.

### 1. Open the Terminal Data Folder

In MetaTrader 5, navigate to:

```text
File → Open Data Folder
```

### 2. Copy the Source Files

Place the files in the following directories:

**Expert Advisor**

```text
<Terminal Data Folder>\MQL5\Experts\MarketQuoteDynamic\V1\
    MarketQuoteDynamics.mq5
```

**Include Files**

```text
<Terminal Data Folder>\MQL5\Include\MarketQuoteDynamic\V1\
    QuoteDynamics.mqh

    QuotePanel.mqh
```

### 3. Compile

Open `MarketQuoteDynamics.mq5` in MetaEditor and press **F7**.

Expected compilation result:

```text
0 errors, 0 warnings
```

### 4. Attach to a Chart

Attach the EA to one chart per symbol.

Configure `InpObservationSeconds` if a different observation interval is required. Other parameters can remain at their defaults.

No trading permission is required because the EA never sends trading orders.

### 5. Locate the CSV Output

After collection begins, open:

```text
<Terminal Data Folder>\MQL5\Files\MarketQuote\
```

The corresponding symbol file will be available there.

---

## Analysing the Output

The exported CSV can be analysed independently using Python, R, Excel, or another data-analysis environment.

The following example uses Python and pandas.

### Load the Dataset

```python
import pandas as pd

df = pd.read_csv(
    "MarketQuoteDynamics_EURUSD.csv",
    encoding="utf-8",
    parse_dates=["window_start", "window_end"],
    na_values=[""],
)
```

### Filter Complete Windows

For statistics that depend on consistent observation duration, exclude partial windows.

```python
w = df[
    (df.partial == 0) &
    (df.has_quotes == 1)
]
```

### Generate Descriptive Statistics

```python
print(
    w[
        [
            "quotes",
            "spread_avg_points",
            "net_displacement_points",
            "total_movement_points",
            "movement_efficiency",
        ]
    ].describe()
)
```

### Examine Quote Intensity and Spread

```python
print(
    w.groupby(
        pd.cut(w.quotes, 10)
    )["spread_avg_points"].mean()
)
```

### Examine Movement Efficiency by Quote Activity

```python
print(
    w[w.total_movement_points > 0]
    .groupby(pd.cut(w.quotes, 5))
    ["movement_efficiency"]
    .median()
)
```

### Practical Analysis Guidelines

- Filter `partial == 0` when comparing measurements that depend on window duration.
- Filter `has_quotes == 1` before analysing price-related measurements.
- Never replace empty measurements with zero.
- Exclude undefined values or condition the analysis on their availability.
- Group by `run_id` when strict within-session continuity is required.

Different collection sessions should be treated as separate samples, even when they involve the same symbol.

---

## Design Constraints and Interpretation

The dataset represents observations from the broker-delivered quote stream. It is important to understand what that means before drawing conclusions from it.

### Broker-Specific Quote Activity

Quote counts represent broker-side tick events, not consolidated market-wide quotes.

Different brokers, accounts, feeds, and symbol configurations may filter or aggregate incoming updates differently.

Absolute quote counts are therefore most meaningful when compared within the same feed.

### Single Collection Instance per Symbol

Only one EA instance should collect a particular symbol at a time.

Multiple instances attached to the same symbol can append to the same file without locking, ownership tracking, or second-writer detection. Their records could consequently become interleaved.

Different symbols maintain independent output files.

### Spread Sampling

Spread statistics are calculated from accepted quote snapshots.

They are not time-weighted measurements. A wide spread observed once does not receive additional weight simply because it remained wide for longer.

### Snapshot Semantics

Midpoint movement is calculated between consecutive quotes delivered to the terminal.

Updates that the terminal or broker feed does not deliver are not visible to the measurement engine.

### Timestamp Alignment

Window timestamps use broker server time, while elapsed durations use a monotonic clock.

Comparisons across brokers require independent timestamp-offset handling.

### No Market Depth

The collector measures bid, ask, and their associated quote updates.

It does not measure:

- Trade volume.
- Order-book depth.
- Individual market participants.
- Liquidity-provider activity.
- Undelivered venue updates.

These are outside the scope of Part 1.

---

## Project Structure

The repository is organised into three source components.

```text
MarketQuoteDynamics/
│
├── Experts/
│   └── MarketQuoteDynamic/
│       └── V1/
│           ├── MarketQuoteDynamics.mq5
│           
│
└── Include/
    └── MarketQuoteDynamic/
        └── V1/
            ├── QuoteDynamics.mqh
            └── QuotePanel.mqh
```

The compiled `.ex5` binary is generated by MetaEditor and is not tracked in the repository.

### Component Responsibilities

| Component | Responsibility |
|---|---|
| `MarketQuoteDynamics.mq5` | EA shell, inputs, lifecycle, timer, export driver, and panel wiring |
| `QuoteDynamics.mqh` | Measurement engine and CSV writer |
| `QuotePanel.mqh` | On-chart presentation and chart objects |

The separation of responsibilities is deliberate.

The measurement engine handles quote observations, the writer handles file integrity, the panel handles presentation, and the EA shell coordinates terminal event handlers.

---

## Status and Roadmap

**Part 1 — Quote Activity Collection and Measurement**

Current release.

This part establishes the collection framework, measurement definitions, and 19-column CSV schema.

The stable data interface is `QuoteWindowRecord`.

Schema validation prevents incompatible records from being silently appended to an existing dataset.

**Planned Direction**

Future parts may introduce additional measurement views and derived datasets built from the exported window records.

These developments are not implemented in Part 1, and no release dates are promised.

The underlying CSV dataset is intended to remain independently useful for external research.

Predictive analysis, if introduced in later research, belongs downstream of this measurement layer rather than inside the collector.

---

## Disclaimer

Market Quote Dynamics is a market-data measurement tool.

It does not trade, manage positions, generate trading signals, or provide investment recommendations. It makes no claim about profitability or future market behaviour.

Historical observations and statistical measurements do not guarantee future results.

The software is provided for research and educational purposes.
