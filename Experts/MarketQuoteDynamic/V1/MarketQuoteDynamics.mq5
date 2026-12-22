//+------------------------------------------------------------------+
//|                                          MarketQuoteDynamics.mq5 |
//|                                   Copyright 2026, Francis Nyoike |
//|                                             https://www.mql5.com |
//+------------------------------------------------------------------+
#property copyright "Copyright 2026, Francis Nyoike"
#property link      "https://www.mql5.com"
#property version   "1.0"
#property description "Market Quote Dynamics - Part 1: quote activity collection and measurement."
#property description "Measures quote counts, spreads, net displacement, movement and efficiency"
#property description "per observation window; exports completed windows to CSV."
#property description "One CSV per symbol: MQL5\\Files\\MarketQuote\\MarketQuoteDynamics_<symbol>.csv"
#property description "Run one instance per symbol; different symbols are supported."
#property description "Research and measurement only: no trading, no signals."

#include <MarketQuoteDynamic/V1/QuoteDynamics.mqh>
#include <MarketQuoteDynamic/V1/QuotePanel.mqh>

//--- Timer resolution used for window closure. Windows are closed by
//--- elapsed monotonic time, so this only bounds the reporting latency.
#define QD_TIMER_INTERVAL_MS  200
//--- Panel refresh interval, keeps chart updates off the tick path.
#define QD_PANEL_INTERVAL_MS  1000
//--- Journal prefix, makes collection messages easy to filter.
#define QD_PREFIX             "MarketQuoteDynamics"
//--- Chart object prefix. Only objects with this prefix are ever deleted.
#define QD_PANEL_PREFIX       "QD_PANEL_"

//+------------------------------------------------------------------+
//| Inputs                                                           |
//+------------------------------------------------------------------+
input group           "Observation"
input int    InpObservationSeconds = 60;                       // Observation duration (seconds)
input group           "CSV export"
input bool   InpCsvEnabled         = true;                     // CSV output enabled
input bool   InpCsvAppend          = true;                     // Append to existing file
input bool   InpFlushEachWindow    = true;                     // Request a flush after each window
input bool   InpRecordEmptyWindows = true;                     // Record empty windows
input group           "Information panel"
input bool   InpPanelVisible       = true;                     // Show information panel
input string InpPanelFont          = "Consolas";               // Panel font (monospace)
input int    InpPanelFontSize      = 9;                        // Panel font size (points)
input color  InpPanelBackground    = C'28,31,36';              // Panel background colour
input color  InpPanelText          = C'214,219,226';           // Panel text colour
input color  InpPanelAccent        = C'86,166,224';            // Panel accent colour

//+------------------------------------------------------------------+
//| Globals                                                          |
//|                                                                  |
//| The CSV file name is derived from the chart symbol, so each      |
//| symbol has its own file. One instance per symbol is supported;   |
//| the code has no locking and cannot detect a second instance      |
//| writing the same symbol file.                                    |
//+------------------------------------------------------------------+
CQuoteDynamicsEngine g_engine;                 // measurement engine
CQuoteCsvWriter      g_writer;                 // CSV sink
CQuotePanel          g_panel;                  // chart information panel

string               g_csvFileName     = "";   // derived per symbol CSV file name
bool                 g_csvActive       = false;
long                 g_rowsSkipped     = 0;    // closed windows intentionally not exported
long                 g_rowsDropped     = 0;    // closed windows that could not be exported
bool                 g_partialClosed   = false;  // a partial window was produced this run
ulong                g_lastPanelMs     = 0;
bool                 g_tickErrorLogged = false;
bool                 g_tornTailLogged  = false;
bool                 g_panelReady      = false;

//+------------------------------------------------------------------+
//| Build the panel snapshot from the existing engine and writer     |
//| state. No measurement is produced here, the panel only presents. |
//+------------------------------------------------------------------+
void RefreshPanel()
  {
   if(!g_panelReady || !g_panel.IsVisible())
      return;

   QuotePanelState state;
   state.symbol             = g_engine.Symbol();
   state.digits             = g_engine.Digits();
   state.point              = g_engine.Point();
   state.windowSeconds      = g_engine.WindowSeconds();
   state.completedWindows   = g_engine.CompletedWindows();
   state.openQuotes         = g_engine.OpenWindowQuotes();
   state.openInvalidQuotes  = g_engine.OpenWindowInvalidQuotes();
   state.openElapsedSeconds = g_engine.OpenWindowElapsedSeconds();
   state.hasLastEmpty       = g_engine.LastEmptyWindow(state.lastEmptyStart, state.lastEmptyInvalid);
   state.csvEnabled         = InpCsvEnabled;
   state.csvActive          = g_csvActive;
   state.csvAppend          = InpCsvAppend;
   state.csvFileName        = g_writer.FileName();
   state.rowsWritten        = g_writer.RowsWritten();

   g_panel.Refresh(state);
  }

//+------------------------------------------------------------------+
//| Throttled panel refresh, called from the timer path only.        |
//+------------------------------------------------------------------+
void MaybeRefreshPanel()
  {
   if(!g_panelReady)
      return;

   const ulong now = GetTickCount64();
   if(now - g_lastPanelMs < QD_PANEL_INTERVAL_MS)
      return;
   g_lastPanelMs = now;
   RefreshPanel();
  }

//+------------------------------------------------------------------+
//| Report a repaired torn tail once per session. The incomplete row |
//| stays in the file, so the message states that it is not a usable |
//| record instead of implying that the file is complete.            |
//+------------------------------------------------------------------+
void ReportTornTail()
  {
   if(g_tornTailLogged || !g_writer.TornTailRepaired())
      return;
   g_tornTailLogged = true;
   PrintFormat("%s: '%s' ended inside a row. The incomplete row was terminated "
               "with a line break and collection continues; that row is not a "
               "complete measurement and must be ignored when the file is read.",
               QD_PREFIX, g_writer.FileName());
  }

//+-------------------------------------------------------------------+
//| Export one closed window record.                                  |
//| Returns true only when the record reached the file. A failed write|
//| is retried once on a fresh handle; if that fails too the record is|
//| counted as dropped so the final report reconciles.                |
//+-------------------------------------------------------------------+
bool ExportRecord(const QuoteWindowRecord &record)
  {
//--- empty windows are always counted internally; this input only
//--- controls whether they reach the CSV file
   if(!record.hasQuotes && !InpRecordEmptyWindows)
     {
      g_rowsSkipped++;
      return(false);
     }

   if(!g_csvActive)
     {
      g_rowsSkipped++;
      return(false);
     }

   if(g_writer.Write(record))
      return(true);

   const int writeError  = g_writer.LastError();
   const int systemError = g_writer.LastSystemError();
   g_writer.Close();

//--- one recovery attempt with a fresh handle before reporting
   if(g_writer.Open(g_csvFileName, true, InpFlushEachWindow) && g_writer.Write(record))
     {
      ReportTornTail();
      PrintFormat("%s: CSV reopened after %s (system %d), window %s written.",
                  QD_PREFIX, QdCsvErrorText(writeError), systemError,
                  TimeToString(record.windowStart, TIME_DATE|TIME_SECONDS));
      return(true);
     }

   g_rowsDropped++;
   PrintFormat("%s: CSV write failed for window %s (%s, system %d), record dropped.",
               QD_PREFIX,
               TimeToString(record.windowStart, TIME_DATE|TIME_SECONDS),
               QdCsvErrorText(g_writer.LastError()), g_writer.LastSystemError());
   return(false);
  }

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
  {
//--- validate inputs before any resource is acquired
   if(InpObservationSeconds < 1)
     {
      PrintFormat("%s: InpObservationSeconds must be at least 1 (received %d).",
                  QD_PREFIX, InpObservationSeconds);
      return(INIT_PARAMETERS_INCORRECT);
     }

//--- the chart id only discriminates two sessions started in the same
//--- UTC second, it does not take part in the measurement
   if(!g_engine.Init(_Symbol, InpObservationSeconds, (long)ChartID()))
     {
      PrintFormat("%s: cannot initialise the measurement engine for %s (check SYMBOL_POINT).",
                  QD_PREFIX, _Symbol);
      return(INIT_FAILED);
     }

//--- the file belongs to the symbol, so the name is not user configurable
   g_csvFileName = QdCsvFileNameForSymbol(_Symbol);

   if(InpCsvEnabled)
     {
      QdEnsureCsvFolder();
      if(!g_writer.Open(g_csvFileName, InpCsvAppend, InpFlushEachWindow))
        {
         PrintFormat("%s: cannot open CSV '%s': %s (system %d).",
                     QD_PREFIX, g_csvFileName,
                     g_writer.LastErrorText(), g_writer.LastSystemError());
         //--- the remaining validation failure has a documented remedy
         if(g_writer.LastError() == QD_CSV_ERR_HEADER)
            PrintFormat("%s: the existing file uses a different column layout. "
                        "Move, rename or remove '%s' to start a new series.",
                        QD_PREFIX, g_csvFileName);
         return(INIT_FAILED);
        }
      g_csvActive = true;
      ReportTornTail();
     }

   if(!EventSetMillisecondTimer(QD_TIMER_INTERVAL_MS))
     {
      PrintFormat("%s: cannot start the %d ms window timer (error %d).",
                  QD_PREFIX, QD_TIMER_INTERVAL_MS, GetLastError());
      g_writer.Close();
      g_csvActive = false;
      return(INIT_FAILED);
     }

   g_rowsSkipped     = 0;
   g_rowsDropped     = 0;
   g_partialClosed   = false;
   g_lastPanelMs     = 0;
   g_tickErrorLogged = false;
   g_tornTailLogged  = false;

   PrintFormat("%s: run %s started on %s | window %d s | digits %d | point %s | CSV %s (%s)",
               QD_PREFIX, g_engine.RunId(), _Symbol, InpObservationSeconds,
               g_engine.Digits(), DoubleToString(g_engine.Point(), 8),
               InpCsvEnabled ? "on" : "off",
               InpCsvAppend ? "append" : "overwrite");
   if(g_csvActive)
      PrintFormat("%s: CSV '%s' opened (%s, flush per window %s). One instance per symbol.",
                  QD_PREFIX, g_writer.FileName(),
                  InpCsvAppend ? "append" : "overwrite",
                  InpFlushEachWindow ? "yes" : "no");

//--- the panel is presentation only: a failure here never stops collection
   g_panelReady = g_panel.Init(QD_PANEL_PREFIX, InpPanelVisible, InpPanelFont,
                               InpPanelFontSize, InpPanelBackground,
                               InpPanelText, InpPanelAccent);
   if(InpPanelVisible && !g_panelReady)
      PrintFormat("%s: cannot create the information panel, collection continues without it.",
                  QD_PREFIX);

   RefreshPanel();
   return(INIT_SUCCEEDED);
  }

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
//--- release the timer first, no further window processing afterwards
   EventKillTimer();

//--- windows the engine has already closed are exported first. They are
//--- complete measurements and must not be lost behind the partial window
   QuoteWindowRecord records[];
   const int queued = g_engine.CollectClosedWindows(records);
   for(int i = 0; i < queued; i++)
      ExportRecord(records[i]);

//--- then export the window that is still open, marked as partial
   QuoteWindowRecord partial;
   g_partialClosed = g_engine.CollectPartialWindow(partial);
   if(g_partialClosed)
     {
      //--- a skipped or dropped partial is still counted by ExportRecord
      ExportRecord(partial);
     }

   if(g_csvActive)
     {
      if(InpFlushEachWindow)
         g_writer.Flush();
      g_writer.Close();
      g_csvActive = false;
     }

   g_panel.Destroy();
   g_panelReady = false;

   const long completed = (long)g_engine.CompletedWindows();
   const long partials  = g_partialClosed ? 1 : 0;
   const long written   = g_writer.RowsWritten();

   PrintFormat("%s: run %s stopped (reason %d) | windows completed %s | partial %s | "
               "rows written %s | skipped %s | dropped %s",
               QD_PREFIX, g_engine.RunId(), reason,
               IntegerToString(completed), IntegerToString(partials),
               IntegerToString(written), IntegerToString(g_rowsSkipped),
               IntegerToString(g_rowsDropped));

//--- every closed window must be either written, skipped or dropped
   const long accounted = written + g_rowsSkipped + g_rowsDropped;
   if(accounted != completed + partials)
      PrintFormat("%s: reconciliation warning: %s window(s) closed but %s accounted for.",
                  QD_PREFIX, IntegerToString(completed + partials), IntegerToString(accounted));
  }

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//|                                                                  |
//| Only quote intake happens here. No file access, no window export |
//| and no chart object work, so the per tick cost stays minimal.    |
//+------------------------------------------------------------------+
void OnTick()
  {
   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick))
     {
      //--- a failed read is counted as an unusable quote update
      g_engine.OnInvalidQuote();
      if(!g_tickErrorLogged)
        {
         g_tickErrorLogged = true;
         PrintFormat("%s: SymbolInfoTick failed (error %d), counting unusable quote updates.",
                     QD_PREFIX, GetLastError());
        }
      return;
     }

   g_engine.OnQuote(tick);
  }

//+------------------------------------------------------------------+
//| Timer function                                                   |
//| Closes every window whose duration has elapsed, including windows|
//| that received no quotes, and exports the closed records.         |
//+------------------------------------------------------------------+
void OnTimer()
  {
   QuoteWindowRecord records[];
   const int closedCount = g_engine.CollectClosedWindows(records);

   for(int i = 0; i < closedCount; i++)
      ExportRecord(records[i]);

   MaybeRefreshPanel();
  }
//+------------------------------------------------------------------+
