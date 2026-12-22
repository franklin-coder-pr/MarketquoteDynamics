//+------------------------------------------------------------------+
//|                                               QuoteDynamics.mqh  |
//|                        Market Quote Dynamics - Part 1 engine     |
//|                                                                  |
//| Measures incoming quote activity over fixed observation windows  |
//| and produces completed window records for export.                |
//|                                                                  |
//| Research and measurement only: no trading, no signals, no        |
//| predictive logic and no chart objects.                           |
//|                                                                  |
//| File model:                                                      |
//|  - one CSV per chart symbol, inside MQL5\Files\MarketQuote:      |
//|    MarketQuoteDynamics_<symbol>.csv                              |
//|  - the folder is created automatically when it is missing        |
//|  - one instance per symbol is supported. Instances on            |
//|    different symbols stay apart: each symbol owns its file.      |
//|  - two instances on the same symbol are NOT supported.           |
//|    There is no locking, no owner marker and no way to detect     |
//|    a second writer, so both would append to the same file and    |
//|    could interleave rows.                                        |
//|                                                                  |
//+------------------------------------------------------------------+
#ifndef __QUOTE_DYNAMICS_MQH__
#define __QUOTE_DYNAMICS_MQH__

//--- Safety valve for the window rotation loop. A single call never closes
//--- more windows than this, so a pathological clock jump cannot hang the
//--- terminal; the remaining windows are closed by the following call.
//--- Extreme stall limitation: while the grid is still overdue after the
//--- cap is reached, quote intake keeps counting into a window whose
//--- nominal time has already passed. That state needs a stall longer than
//--- QD_MAX_ROTATIONS_PER_CALL windows (about 7 days at 60 s, about 2.8
//--- hours at 1 s); the grid catches up on later calls and every affected
//--- record keeps its own time labels.
#define QD_MAX_ROTATIONS_PER_CALL 10000

//--- A partial window is only exported when its measured remainder rounds to
//--- at least this many seconds. A shorter remainder is startup or shutdown
//--- noise, not a measurement; the stored length is rounded to seconds.
#define QD_MIN_PARTIAL_SECONDS 1

//--- Column layout of the CSV export. The order of these names is the
//--- schema: CQuoteCsvWriter::HeaderLineMatches() compares an existing
//--- file header, so a changed column list is rejected, not appended.
#define QD_CSV_COLUMN_COUNT 19
//--- Number of leading bytes inspected when validating an existing file.
#define QD_CSV_HEADER_PROBE_BYTES 2048

//--- Every symbol writes to its own file inside this folder of MQL5\Files.
//--- FileOpen() resolves a relative name against MQL5\Files, so the folder
//--- name is also the sandbox relative folder that FolderCreate() creates.
#define QD_CSV_FOLDER      "MarketQuote"
#define QD_CSV_FILE_PREFIX "MarketQuoteDynamics_"

const string QD_CSV_COLUMNS[QD_CSV_COLUMN_COUNT] =
  {
   "run_id",
   "symbol",
   "digits",
   "point",
   "window_start",
   "window_end",
   "window_seconds",
   "quotes",
   "invalid_quotes",
   "has_quotes",
   "partial",
   "spread_avg_points",
   "spread_min_points",
   "spread_max_points",
   "first_mid",
   "last_mid",
   "net_displacement_points",
   "total_movement_points",
   "movement_efficiency"
  };

//+-------------------------------------------------------------------+
//| CSV error codes. These are writer state, not terminal errors; the |
//| underlying GetLastError() value is kept separately.               |
//+-------------------------------------------------------------------+
enum ENUM_QD_CSV_ERROR
  {
   QD_CSV_OK            = 0,   // no error
   QD_CSV_ERR_FILE      = 1,   // open, seek or delete failed
   QD_CSV_ERR_HEADER    = 2,   // existing header does not match the schema
   QD_CSV_ERR_TORN_LINE = 3,   // existing file ends inside a row
   QD_CSV_ERR_WRITE     = 4    // row could not be written
//--- there is no flush error code: FileFlush() reports no result
  };

//+------------------------------------------------------------------+
//| Comma separated schema line used for header comparison.          |
//+------------------------------------------------------------------+
string QdCsvHeaderLine()
  {
   string line = "";
   for(int i = 0; i < QD_CSV_COLUMN_COUNT; i++)
     {
      if(i > 0)
         line += ",";
      line += QD_CSV_COLUMNS[i];
     }
   return(line);
  }

//+------------------------------------------------------------------+
//| Folder inside MQL5\Files that holds the per symbol CSV files.    |
//|                                                                  |
//| FolderCreate() fails when the folder already exists, which is the|
//| normal case after the first start, so that result is not treated |
//| as an error. A path that really is unusable is reported by the   |
//| FileOpen() that follows, through the writer error state.         |
//+------------------------------------------------------------------+
void QdEnsureCsvFolder()
  {
   if(!FolderCreate(QD_CSV_FOLDER))
      ResetLastError();
  }

//+------------------------------------------------------------------+
//| CSV file name of one symbol:                                     |
//|   MarketQuote\MarketQuoteDynamics_<symbol>.csv                   |
//|                                                                  |
//| The symbol is the only input, so one symbol always maps to one   |
//| file and two symbols can never share a file.                     |
//+------------------------------------------------------------------+
string QdCsvFileNameForSymbol(const string symbol)
  {
   string name = symbol;
   StringTrimLeft(name);
   StringTrimRight(name);

//--- the symbol is chart driven text: strip characters that would
//--- escape the folder instead of trusting the name
   StringReplace(name, "\\", "_");
   StringReplace(name, "/", "_");
   StringReplace(name, ":", "_");
   StringReplace(name, "*", "_");
   StringReplace(name, "?", "_");
   StringReplace(name, "\"", "_");
   StringReplace(name, "<", "_");
   StringReplace(name, ">", "_");
   StringReplace(name, "|", "_");

   if(StringLen(name) == 0)
      name = "UNKNOWN";

   return(QD_CSV_FOLDER + "\\" + QD_CSV_FILE_PREFIX + name + ".csv");
  }

//+------------------------------------------------------------------+
//| Human readable text for a writer error code.                     |
//+------------------------------------------------------------------+
string QdCsvErrorText(const int code)
  {
   switch(code)
     {
      case QD_CSV_OK:
         return("no error");
      case QD_CSV_ERR_FILE:
         return("file open, seek or delete failed");
      case QD_CSV_ERR_HEADER:
         return("existing header does not match the current schema");
      case QD_CSV_ERR_TORN_LINE:
         return("existing file ends inside a row");
      case QD_CSV_ERR_WRITE:
         return("row could not be written");
         //--- flush outcomes are not reported: FileFlush() has no result
     }
   return("unknown error");
  }

//+------------------------------------------------------------------+
//| Run identifier: UTC start of the collection session in a compact |
//| sortable form. GMT is used so the identifier stays stable when   |
//| the broker changes server time or daylight saving offset.        |
//|                                                                  |
//| TimeGMT() has a one second resolution, so two sessions can start |
//| in the same second. A short instance tag follows the UTC stamp,  |
//| so the identifiers stay apart. The tag is a discriminator only:  |
//| the UTC start time remains what identifies the session.          |
//+------------------------------------------------------------------+
string QdFormatRunId(const datetime stamp, const long instanceTag = 0)
  {
   MqlDateTime parts;
   TimeToStruct(stamp, parts);
   return(StringFormat("%04d%02d%02d-%02d%02d%02dZ-%04X",
                       parts.year, parts.mon, parts.day,
                       parts.hour, parts.min, parts.sec,
                       (uint)(instanceTag & 0xFFFF)));
  }

//+-------------------------------------------------------------------+
//| Measurement record of one closed observation window.              |
//|                                                                   |
//| Point based values are produced from one single price unit,       |
//| SYMBOL_POINT, captured when the engine is initialised. Prices are |
//| kept in symbol price units. Midpoints are exported with one extra |
//| decimal place (SYMBOL_DIGITS + 1) so first_mid, last_mid and the  |
//| point based displacement can be reconciled without rounding drift.|
//|                                                                   |
//| windowEnd is the grid end for a completed window. For a partial   |
//| window it is windowStart plus the measured length rounded to      |
//| whole seconds, so windowEnd - windowStart is that length to       |
//| the nearest second, not the exact stop instant. windowSeconds     |
//| always keeps the configured window length.                        |
//+-------------------------------------------------------------------+
struct QuoteWindowRecord
  {
   string            runId;                   // collection session identifier
   string            symbol;                  // chart symbol the window belongs to
   int               digits;                  // SYMBOL_DIGITS at collection start
   double            point;                   // SYMBOL_POINT at collection start
   datetime          windowStart;             // server time of the window open
   datetime          windowEnd;               // grid end, or start plus rounded length when partial
   int               windowSeconds;           // configured window length
   int               quotes;                  // accepted quotes in the window
   int               invalidQuotes;           // rejected quote updates in the window
   bool              hasQuotes;               // true when at least one quote was accepted
   bool              partial;                 // true when the window was closed early
   double            spreadAvgPoints;         // mean spread in points
   double            spreadMinPoints;         // smallest spread in points
   double            spreadMaxPoints;         // largest spread in points
   double            firstMid;                // midpoint of the first accepted quote
   double            lastMid;                 // midpoint of the last accepted quote
   double            netDisplacementPoints;   // signed (lastMid - firstMid) in points
   double            totalMovementPoints;     // sum of absolute midpoint steps in points
   bool              efficiencyDefined;       // true when totalMovementPoints > 0
   double            movementEfficiency;      // |net displacement| / total movement
  };

//+------------------------------------------------------------------+
//| CQuoteDynamicsEngine                                             |
//|                                                                  |
//| Owns the quote measurement state machine:                        |
//|  - assigns every valid quote to exactly one window               |
//|  - rotates windows on elapsed monotonic time, not on tick arrival|
//|  - queues closed windows so that only the caller performs file   |
//|    operations (the caller decides when to export them)           |
//+------------------------------------------------------------------+
class CQuoteDynamicsEngine
  {
private:
   //--- symbol context, fixed at initialisation
   string            m_symbol;
   string            m_runId;
   int               m_digits;
   double            m_point;
   int               m_windowSeconds;
   ulong             m_windowMs;

   //--- state of the currently open window
   ulong             m_windowStartMs;         // monotonic start of the open window
   datetime          m_windowStartTime;       // server time of the open window
   bool              m_hasQuotes;
   int               m_quotes;
   int               m_invalidQuotes;
   double            m_firstMid;
   double            m_lastMid;
   double            m_spreadSumPoints;
   double            m_spreadMinPoints;
   double            m_spreadMaxPoints;
   double            m_movementSumPoints;

   //--- completed windows waiting for export by the caller
   QuoteWindowRecord m_pending[];

   //--- lifetime counters and last closed records
   bool              m_initialised;
   bool              m_partialCollected;
   int               m_completedWindows;
   long              m_totalQuotes;
   long              m_totalInvalidQuotes;
   bool              m_hasLastRecord;
   QuoteWindowRecord m_lastRecord;
   bool              m_hasLastEmpty;
   datetime          m_lastEmptyStart;
   int               m_lastEmptyInvalid;

   //--- internals
   void              ResetWindowState();
   void              RememberRecord(const QuoteWindowRecord &record);
   void              BuildRecord(QuoteWindowRecord &record,
                                 const bool partial = false,
                                 const int actualSeconds = 0) const;
   void              RotateDue();
   void              AppendPending(const QuoteWindowRecord &record);
   bool              IsQuoteValid(const MqlTick &tick) const;

public:
                     CQuoteDynamicsEngine();

   //--- lifecycle (engine only, no terminal handles involved).
   //--- instanceTag only discriminates two sessions started in the same
   //--- UTC second; it never changes the measurement.
   bool              Init(const string symbol, const int windowSeconds,
                          const long instanceTag = 0);

   //--- quote intake, called for every incoming tick
   void              OnQuote(const MqlTick &tick);
   void              OnInvalidQuote();

   //--- window processing, called by the timer driven code path.
   //--- Returns the number of closed windows copied into 'records'.
   int               CollectClosedWindows(QuoteWindowRecord &records[]);

   //--- Close the still open window for export. Returns false when there is
   //--- nothing worth exporting or when the partial record was already taken.
   bool              CollectPartialWindow(QuoteWindowRecord &record);

   //--- read only accessors used by the information panel
   bool              IsInitialised()            const { return(m_initialised);         }
   string            RunId()                    const { return(m_runId);               }
   string            Symbol()                   const { return(m_symbol);              }
   int               Digits()                   const { return(m_digits);              }
   double            Point()                    const { return(m_point);               }
   int               WindowSeconds()            const { return(m_windowSeconds);       }
   int               CompletedWindows()         const { return(m_completedWindows);    }
   long              TotalQuotes()              const { return(m_totalQuotes);         }
   long              TotalInvalidQuotes()       const { return(m_totalInvalidQuotes);  }
   int               OpenWindowQuotes()         const { return(m_quotes);              }
   int               OpenWindowInvalidQuotes()  const { return(m_invalidQuotes);       }
   double            OpenWindowElapsedSeconds() const;
   bool              LastRecord(QuoteWindowRecord &record) const;
   bool              LastEmptyWindow(datetime &windowStart, int &invalidQuotes) const;
  };

//+------------------------------------------------------------------+
//| Constructor                                                      |
//+------------------------------------------------------------------+
CQuoteDynamicsEngine::CQuoteDynamicsEngine()
  {
   m_symbol             = "";
   m_runId              = "";
   m_digits             = 0;
   m_point              = 0.0;
   m_windowSeconds      = 0;
   m_windowMs           = 0;
   m_windowStartMs      = 0;
   m_windowStartTime    = 0;
   m_quotes             = 0;
   m_invalidQuotes      = 0;
   m_firstMid           = 0.0;
   m_lastMid            = 0.0;
   m_spreadSumPoints    = 0.0;
   m_spreadMinPoints    = 0.0;
   m_spreadMaxPoints    = 0.0;
   m_movementSumPoints  = 0.0;
   m_initialised        = false;
   m_partialCollected   = false;
   m_completedWindows   = 0;
   m_totalQuotes        = 0;
   m_totalInvalidQuotes = 0;
   m_hasLastRecord      = false;
   m_hasLastEmpty       = false;
   m_lastEmptyStart     = 0;
   m_lastEmptyInvalid   = 0;
   ResetWindowState();
   ArrayResize(m_pending, 0);
  }

//+-------------------------------------------------------------------+
//| Validate the symbol context and start the first window.           |
//+-------------------------------------------------------------------+
bool CQuoteDynamicsEngine::Init(const string symbol, const int windowSeconds,
                                const long instanceTag)
  {
   m_initialised = false;
   m_symbol = symbol;
   if(m_symbol == "")
      return(false);

   m_digits = (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS);
   m_point  = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
//--- the point value is the single price unit of every point based
//--- calculation, so it must exist before any measurement starts
   if(!MathIsValidNumber(m_point) || m_point <= 0.0)
      return(false);

   if(windowSeconds < 1)
      return(false);
   m_windowSeconds = windowSeconds;
   m_windowMs      = (ulong)m_windowSeconds * 1000UL;

   m_runId              = QdFormatRunId(TimeGMT(), instanceTag);
   m_completedWindows   = 0;
   m_totalQuotes        = 0;
   m_totalInvalidQuotes = 0;
   m_hasLastRecord      = false;
   m_hasLastEmpty       = false;
   m_lastEmptyStart     = 0;
   m_lastEmptyInvalid   = 0;
   m_partialCollected   = false;
   ArrayResize(m_pending, 0);

//--- monotonic source for elapsed observation duration
   m_windowStartMs   = GetTickCount64();
   m_windowStartTime = TimeCurrent();
//--- the terminal may not have a server time yet on a fresh start
   if(m_windowStartTime <= 0)
      m_windowStartTime = TimeLocal();

   ResetWindowState();
   m_initialised = true;
   return(true);
  }

//+------------------------------------------------------------------+
//| Clear all per window accumulators.                               |
//+------------------------------------------------------------------+
void CQuoteDynamicsEngine::ResetWindowState()
  {
   m_hasQuotes         = false;
   m_quotes            = 0;
   m_invalidQuotes     = 0;
   m_firstMid          = 0.0;
   m_lastMid           = 0.0;
   m_spreadSumPoints   = 0.0;
   m_spreadMinPoints   = 0.0;
   m_spreadMaxPoints   = 0.0;
   m_movementSumPoints = 0.0;
  }

//+-------------------------------------------------------------------+
//| A quote update is only measurable when both prices are finite     |
//| positive values and the ask is not below the bid.                 |
//+-------------------------------------------------------------------+
bool CQuoteDynamicsEngine::IsQuoteValid(const MqlTick &tick) const
  {
   if(!MathIsValidNumber(tick.bid) || !MathIsValidNumber(tick.ask))
      return(false);
   if(tick.bid <= 0.0 || tick.ask <= 0.0)
      return(false);
   if(tick.ask < tick.bid)
      return(false);
   return(true);
  }

//+------------------------------------------------------------------+
//| Record one incoming quote.                                       |
//| Windows are rotated here first, without any disk access, so a    |
//| delayed timer callback cannot make a quote accumulate in a       |
//| window that has already elapsed. The rotation safety valve is the|
//| only exception: if the grid is still overdue after it, the quote |
//| is counted into that overdue window. Export stays caller driven. |
//+------------------------------------------------------------------+
void CQuoteDynamicsEngine::OnQuote(const MqlTick &tick)
  {
   if(!m_initialised)
      return;

   RotateDue();

   if(!IsQuoteValid(tick))
     {
      m_invalidQuotes++;
      m_totalInvalidQuotes++;
      return;
     }

   const double midpoint     = 0.5 * (tick.bid + tick.ask);
   const double spreadPoints = (tick.ask - tick.bid) / m_point;

   if(!m_hasQuotes)
     {
      //--- first valid quote: midpoint movement does not exist yet
      m_hasQuotes       = true;
      m_quotes          = 1;
      m_firstMid        = midpoint;
      m_lastMid         = midpoint;
      m_spreadSumPoints = spreadPoints;
      m_spreadMinPoints = spreadPoints;
      m_spreadMaxPoints = spreadPoints;
     }
   else
     {
      //--- accumulated absolute successive midpoint movement
      m_movementSumPoints += MathAbs(midpoint - m_lastMid) / m_point;
      m_spreadSumPoints   += spreadPoints;
      if(spreadPoints < m_spreadMinPoints)
         m_spreadMinPoints = spreadPoints;
      if(spreadPoints > m_spreadMaxPoints)
         m_spreadMaxPoints = spreadPoints;
      m_quotes++;
      m_lastMid = midpoint;
     }

   m_totalQuotes++;
  }

//+--------------------------------------------------------------------+
//| Count a tick that could not be read at all (SymbolInfoTick failed).|
//| The window is rotated first, exactly like a valid quote update, so |
//| a delayed timer callback cannot push the update into an elapsed    |
//| window. The rotation safety valve is the only exception: when it   |
//| leaves the grid overdue, the update joins that overdue window.     |
//+--------------------------------------------------------------------+
void CQuoteDynamicsEngine::OnInvalidQuote()
  {
   if(!m_initialised)
      return;

   RotateDue();

   m_invalidQuotes++;
   m_totalInvalidQuotes++;
  }

//+------------------------------------------------------------------+
//| Build the measurement record of the currently open window.       |
//|'partial' marks a window that is closed before the configured     |
//| duration elapsed; 'actualSeconds' is then the measured length in |
//| whole seconds, and it shifts the end time away from the nominal  |
//| grid boundary instead of stamping the exact stop instant.        |
//+------------------------------------------------------------------+
void CQuoteDynamicsEngine::BuildRecord(QuoteWindowRecord &record,
                                       const bool partial,
                                       const int actualSeconds) const
  {
   record.runId         = m_runId;
   record.symbol        = m_symbol;
   record.digits        = m_digits;
   record.point         = m_point;
   record.windowStart   = m_windowStartTime;
   record.windowEnd     = partial
                          ? (datetime)((long)m_windowStartTime + (long)actualSeconds)
                          : (datetime)((long)m_windowStartTime + (long)m_windowSeconds);
   record.windowSeconds = m_windowSeconds;
   record.quotes        = m_quotes;
   record.invalidQuotes = m_invalidQuotes;
   record.hasQuotes     = m_hasQuotes;
   record.partial       = partial;

//--- undefined measurements stay at 0.0 and are flagged as undefined
   record.spreadAvgPoints       = 0.0;
   record.spreadMinPoints       = 0.0;
   record.spreadMaxPoints       = 0.0;
   record.firstMid              = 0.0;
   record.lastMid               = 0.0;
   record.netDisplacementPoints = 0.0;
   record.totalMovementPoints   = 0.0;
   record.efficiencyDefined     = false;
   record.movementEfficiency    = 0.0;

   if(!m_hasQuotes)
      return;                            // zero quote window

   record.spreadAvgPoints       = m_spreadSumPoints / (double)m_quotes;
   record.spreadMinPoints       = m_spreadMinPoints;
   record.spreadMaxPoints       = m_spreadMaxPoints;
   record.firstMid              = m_firstMid;
   record.lastMid               = m_lastMid;
   record.netDisplacementPoints = (m_lastMid - m_firstMid) / m_point;
   record.totalMovementPoints   = m_movementSumPoints;

//--- efficiency is only defined when the midpoint actually moved, so a
//--- one quote window and a flat window stay undefined instead of 1.0 / 0.0
   if(m_movementSumPoints > 0.0)
     {
      record.efficiencyDefined  = true;
      record.movementEfficiency = MathAbs(record.netDisplacementPoints) / m_movementSumPoints;
     }
  }

//+------------------------------------------------------------------+
//| Keep the last closed record and the last empty one for reporting.|
//+------------------------------------------------------------------+
void CQuoteDynamicsEngine::RememberRecord(const QuoteWindowRecord &record)
  {
   m_lastRecord    = record;
   m_hasLastRecord = true;

   if(!record.hasQuotes)
     {
      m_hasLastEmpty     = true;
      m_lastEmptyStart   = record.windowStart;
      m_lastEmptyInvalid = record.invalidQuotes;
     }
  }

//+-------------------------------------------------------------------+
//| Queue a closed window for export. Keeps a copy for status output. |
//+-------------------------------------------------------------------+
void CQuoteDynamicsEngine::AppendPending(const QuoteWindowRecord &record)
  {
   const int size = ArraySize(m_pending);
   if(ArrayResize(m_pending, size + 1) != size + 1)
      return;                            // out of memory: window is dropped
   m_pending[size] = record;

   RememberRecord(record);
  }

//+-------------------------------------------------------------------+
//| Close every window whose configured duration has elapsed.         |
//|                                                                   |
//| Uses GetTickCount64(), a monotonic millisecond counter that is not|
//| affected by server time changes, so the observation duration is   |
//| independent of time zone, DST and broker time offsets.            |
//+-------------------------------------------------------------------+
void CQuoteDynamicsEngine::RotateDue()
  {
   if(!m_initialised || m_windowMs == 0)
      return;

   const ulong now = GetTickCount64();
   int rotations   = 0;

   while((now - m_windowStartMs) >= m_windowMs && rotations < QD_MAX_ROTATIONS_PER_CALL)
     {
      QuoteWindowRecord record;
      BuildRecord(record);
      AppendPending(record);
      m_completedWindows++;

      //--- step the grid forward by exactly one window, so windows without
      //--- quotes are closed and reported with their real time boundaries
      m_windowStartMs += m_windowMs;
      m_windowStartTime = (datetime)((long)m_windowStartTime + (long)m_windowSeconds);
      ResetWindowState();
      rotations++;
     }
  }

//+------------------------------------------------------------------+
//| Close due windows and hand the closed records to the caller.     |
//| The caller performs the actual export (CSV write).               |
//+------------------------------------------------------------------+
int CQuoteDynamicsEngine::CollectClosedWindows(QuoteWindowRecord &records[])
  {
   RotateDue();

   const int count = ArraySize(m_pending);
   if(count <= 0)
     {
      ArrayResize(records, 0);
      return(0);
     }

   if(ArrayResize(records, count) != count)
     {
      ArrayResize(records, 0);
      return(0);
     }

   for(int i = 0; i < count; i++)
      records[i] = m_pending[i];

   ArrayResize(m_pending, 0);
   return(count);
  }

//+------------------------------------------------------------------+
//| Close the still open window so the caller can export it.         |
//| A partial window is produced once, and only when the measured    |
//| remainder rounds to at least QD_MIN_PARTIAL_SECONDS, so a        |
//| start/stop cycle does not produce an empty zero length row. Its  |
//| end time is the start plus that rounded length: the stored       |
//| duration is accurate to one second, not to the stop instant.     |
//+------------------------------------------------------------------+
bool CQuoteDynamicsEngine::CollectPartialWindow(QuoteWindowRecord &record)
  {
   if(!m_initialised || m_partialCollected)
      return(false);

   const int seconds = (int)MathRound(OpenWindowElapsedSeconds());
   if(seconds < QD_MIN_PARTIAL_SECONDS)
      return(false);

   m_partialCollected = true;
   BuildRecord(record, true, seconds);
   RememberRecord(record);
   return(true);
  }

//+------------------------------------------------------------------+
//| Elapsed time of the window that is currently open.               |
//+------------------------------------------------------------------+
double CQuoteDynamicsEngine::OpenWindowElapsedSeconds() const
  {
   if(!m_initialised)
      return(0.0);
   return((double)(GetTickCount64() - m_windowStartMs) / 1000.0);
  }

//+------------------------------------------------------------------+
//| Copy the most recently closed window, if any.                    |
//+------------------------------------------------------------------+
bool CQuoteDynamicsEngine::LastRecord(QuoteWindowRecord &record) const
  {
   if(!m_hasLastRecord)
      return(false);
   record = m_lastRecord;
   return(true);
  }

//+------------------------------------------------------------------+
//| Start time and invalid quote count of the most recent window     |
//| that received no valid quote.                                    |
//+------------------------------------------------------------------+
bool CQuoteDynamicsEngine::LastEmptyWindow(datetime &windowStart, int &invalidQuotes) const
  {
   if(!m_hasLastEmpty)
      return(false);
   windowStart   = m_lastEmptyStart;
   invalidQuotes = m_lastEmptyInvalid;
   return(true);
  }

//+------------------------------------------------------------------+
//| CQuoteCsvWriter                                                  |
//|                                                                  |
//| Append aware CSV sink for QuoteWindowRecord rows. The handle is  |
//| opened once for the whole collection session, which keeps the    |
//| per tick cost at zero and the per window cost at one short write.|
//|                                                                  |
//| Append safety: before appending, the existing first line is      |
//| compared with the current schema and the last byte is checked for|
//| a complete row, so a schema change or a crashed write cannot be  |
//| continued unnoticed. An incomplete last row is terminated with a |
//| line break, so the writer stays usable for the rest of the       |
//| session instead of failing on every later window.                |
//|                                                                  |
//| One file per symbol, one instance per symbol: these checks detect|
//| a foreign header and a broken tail. They cannot detect a second  |
//| writer appending to the same file.                               |
//+------------------------------------------------------------------+
class CQuoteCsvWriter
  {
private:
   string            m_fileName;
   int               m_handle;
   bool              m_append;
   bool              m_flushEachWindow;
   long              m_rowsWritten;
   bool              m_tornTailRepaired;
   int               m_lastError;
   int               m_lastSystemError;

   string            NormaliseFileName(const string fileName) const;
   bool              HeaderLineMatches(const string line);
   bool              ValidateExistingFile(long &existingBytes);
   bool              TerminateTornTail();
   bool              WriteHeader();
   bool              Fail(const int code);

public:
                     CQuoteCsvWriter();
   bool              Open(const string fileName, const bool append, const bool flushEachWindow);
   bool              Write(const QuoteWindowRecord &record);
   void              Flush();
   void              Close();
   bool              IsOpen()           const { return(m_handle != INVALID_HANDLE); }
   string            FileName()         const { return(m_fileName);                  }
   long              RowsWritten()      const { return(m_rowsWritten);               }
   bool              TornTailRepaired() const { return(m_tornTailRepaired);         }
   int               LastError()        const { return(m_lastError);                 }
   int               LastSystemError()  const { return(m_lastSystemError);           }
   string            LastErrorText()    const { return(QdCsvErrorText(m_lastError)); }
  };

//+------------------------------------------------------------------+
//| Constructor                                                      |
//+------------------------------------------------------------------+
CQuoteCsvWriter::CQuoteCsvWriter()
  {
   m_fileName         = "";
   m_handle           = INVALID_HANDLE;
   m_append           = true;
   m_flushEachWindow  = true;
   m_rowsWritten      = 0;
   m_tornTailRepaired = false;
   m_lastError        = QD_CSV_OK;
   m_lastSystemError  = 0;
  }

//+------------------------------------------------------------------+
//| Remember an error code and the underlying terminal error.        |
//+------------------------------------------------------------------+
bool CQuoteCsvWriter::Fail(const int code)
  {
   m_lastError       = code;
   m_lastSystemError = GetLastError();
   return(false);
  }

//+------------------------------------------------------------------+
//| Trim the file name and guarantee the .csv extension.             |
//+------------------------------------------------------------------+
string CQuoteCsvWriter::NormaliseFileName(const string fileName) const
  {
   string name = fileName;
   StringTrimLeft(name);
   StringTrimRight(name);
   if(StringLen(name) == 0)
      name = QD_CSV_FOLDER + "\\" + QD_CSV_FILE_PREFIX + "UNKNOWN";

   const int length = StringLen(name);
   if(length < 4 || StringCompare(StringSubstr(name, length - 4), ".csv", false) != 0)
      name += ".csv";

   return(name);
  }

//+-------------------------------------------------------------------+
//| Compare the first line of an existing file with the schema.       |
//+-------------------------------------------------------------------+
bool CQuoteCsvWriter::HeaderLineMatches(const string line)
  {
   string fields[];
   const int count = StringSplit(line, (ushort)',', fields);
   if(count != QD_CSV_COLUMN_COUNT)
     {
      m_lastError       = QD_CSV_ERR_HEADER;
      m_lastSystemError = 0;
      return(false);
     }

   for(int i = 0; i < count; i++)
     {
      StringTrimLeft(fields[i]);
      StringTrimRight(fields[i]);
      if(fields[i] != QD_CSV_COLUMNS[i])
        {
         m_lastError       = QD_CSV_ERR_HEADER;
         m_lastSystemError = 0;
         return(false);
        }
     }
   return(true);
  }

//+-------------------------------------------------------------------+
//| Validate an existing file before it is opened for appending.      |
//| Two independent checks are performed:                             |
//|  1. the last byte must terminate a row. A file that ends inside a |
//|     row is reported as QD_CSV_ERR_TORN_LINE; Open() repairs that  |
//|     state by terminating the incomplete row                       |
//|  2. the header must match the current column schema               |
//+-------------------------------------------------------------------+
bool CQuoteCsvWriter::ValidateExistingFile(long &existingBytes)
  {
   existingBytes = 0;

   const int handle = FileOpen(m_fileName, FILE_READ|FILE_BIN|FILE_SHARE_READ|FILE_SHARE_WRITE);
   if(handle == INVALID_HANDLE)
      return(Fail(QD_CSV_ERR_FILE));

   existingBytes = (long)FileSize(handle);
   if(existingBytes <= 0)
     {
      FileClose(handle);
      return(true);                       // empty file, header will be written
     }

//--- a file that does not end on a line break ends inside a row
   uchar tail[1];
   if(!FileSeek(handle, -1, SEEK_END) || FileReadArray(handle, tail, 0, 1) != 1)
     {
      FileClose(handle);
      return(Fail(QD_CSV_ERR_FILE));
     }
   if(tail[0] != '\n')
     {
      FileClose(handle);
      m_lastError       = QD_CSV_ERR_TORN_LINE;
      m_lastSystemError = 0;
      return(false);
     }

//--- compare the first line with the schema
   const int probe = (int)MathMin(existingBytes, (long)QD_CSV_HEADER_PROBE_BYTES);
   uchar buffer[];
   ArrayResize(buffer, probe);
   if(!FileSeek(handle, 0, SEEK_SET) || FileReadArray(handle, buffer, 0, probe) <= 0)
     {
      FileClose(handle);
      return(Fail(QD_CSV_ERR_FILE));
     }
   FileClose(handle);

   string text = CharArrayToString(buffer, 0, probe, CP_UTF8);
   const int eol = StringFind(text, "\n");
   string line = (eol >= 0) ? StringSubstr(text, 0, eol) : text;
   StringTrimRight(line);
   StringTrimLeft(line);
   return(HeaderLineMatches(line));
  }

//+-------------------------------------------------------------------+
//| Terminate an incomplete last row with a line break.               |
//| The incomplete row stays in the file as one broken record, which  |
//| a reader can see and discard, and every following row starts on   |
//| its own line. The alternative, refusing to append, would leave    |
//| the writer unusable for the whole remaining session.              |
//+-------------------------------------------------------------------+
bool CQuoteCsvWriter::TerminateTornTail()
  {
   const int handle = FileOpen(m_fileName, FILE_READ|FILE_WRITE|FILE_BIN|FILE_SHARE_READ|FILE_SHARE_WRITE);
   if(handle == INVALID_HANDLE)
      return(Fail(QD_CSV_ERR_FILE));

   if(!FileSeek(handle, 0, SEEK_END))
     {
      FileClose(handle);
      return(Fail(QD_CSV_ERR_FILE));
     }

   uchar eol[1];
   eol[0] = '\n';
   const uint written = FileWriteArray(handle, eol, 0, 1);
   FileFlush(handle);
   FileClose(handle);

   if(written != 1)
      return(Fail(QD_CSV_ERR_WRITE));
   return(true);
  }

//+------------------------------------------------------------------+
//| Open the file in append or overwrite mode.                       |
//| Append mode keeps existing rows and writes the header only when  |
//| the target file is missing or empty, so a restart continues the  |
//| same series instead of breaking the column layout.               |
//+------------------------------------------------------------------+
bool CQuoteCsvWriter::Open(const string fileName, const bool append, const bool flushEachWindow)
  {
   Close();

   m_fileName         = NormaliseFileName(fileName);
   m_append           = append;
   m_flushEachWindow  = flushEachWindow;
   m_tornTailRepaired = false;
   m_lastError        = QD_CSV_OK;
   m_lastSystemError  = 0;

   if(!append)
     {
      //--- overwrite mode starts a new file, there is no FILE_TRUNCATE flag
      if(FileIsExist(m_fileName) && !FileDelete(m_fileName))
         return(Fail(QD_CSV_ERR_FILE));

      m_handle = FileOpen(m_fileName, FILE_WRITE|FILE_CSV|FILE_ANSI|FILE_SHARE_READ|FILE_SHARE_WRITE, ',', CP_UTF8);
      if(m_handle == INVALID_HANDLE)
         return(Fail(QD_CSV_ERR_FILE));
      if(!WriteHeader())
        {
         Close();
         return(false);
        }
      return(true);
     }

//--- append mode: validate the existing series before touching it
   long existingBytes = 0;
   if(FileIsExist(m_fileName))
     {
      if(!ValidateExistingFile(existingBytes))
        {
         //--- only an incomplete last row is repairable; a foreign header or
         //--- an unreadable file stays a hard failure with its own state
         if(m_lastError != QD_CSV_ERR_TORN_LINE)
            return(false);
         if(!TerminateTornTail())
            return(false);
         m_tornTailRepaired = true;
         //--- the validation runs again on the repaired file: the torn tail
         //--- used to short-circuit the schema check, which let a foreign
         //--- header be appended to
         if(!ValidateExistingFile(existingBytes))
            return(false);
         m_lastError        = QD_CSV_ERR_TORN_LINE;   // reported, not fatal
         m_lastSystemError  = 0;
        }
     }

//--- FILE_SHARE_*: the file stays readable by other programs (Excel, editor)
//--- while the collection session keeps it open for appending. This does not
//--- protect the file against a second instance appending to it as well.
   m_handle = FileOpen(m_fileName, FILE_READ|FILE_WRITE|FILE_CSV|FILE_ANSI|FILE_SHARE_READ|FILE_SHARE_WRITE, ',', CP_UTF8);
   if(m_handle == INVALID_HANDLE)
      return(Fail(QD_CSV_ERR_FILE));

   if(!FileSeek(m_handle, 0, SEEK_END))
     {
      Fail(QD_CSV_ERR_FILE);
      Close();
      return(false);
     }

//--- a new or empty file still needs the header row
   if(existingBytes <= 0 && !WriteHeader())
     {
      Close();
      return(false);
     }

   return(true);
  }

//+------------------------------------------------------------------+
//| Column header. Field order must match CQuoteCsvWriter::Write().  |
//+------------------------------------------------------------------+
bool CQuoteCsvWriter::WriteHeader()
  {
   if(m_handle == INVALID_HANDLE)
      return(false);

   const uint written = FileWrite(m_handle,
                                  QD_CSV_COLUMNS[0],
                                  QD_CSV_COLUMNS[1],
                                  QD_CSV_COLUMNS[2],
                                  QD_CSV_COLUMNS[3],
                                  QD_CSV_COLUMNS[4],
                                  QD_CSV_COLUMNS[5],
                                  QD_CSV_COLUMNS[6],
                                  QD_CSV_COLUMNS[7],
                                  QD_CSV_COLUMNS[8],
                                  QD_CSV_COLUMNS[9],
                                  QD_CSV_COLUMNS[10],
                                  QD_CSV_COLUMNS[11],
                                  QD_CSV_COLUMNS[12],
                                  QD_CSV_COLUMNS[13],
                                  QD_CSV_COLUMNS[14],
                                  QD_CSV_COLUMNS[15],
                                  QD_CSV_COLUMNS[16],
                                  QD_CSV_COLUMNS[17],
                                  QD_CSV_COLUMNS[18]);
   if(written == 0)
      return(Fail(QD_CSV_ERR_WRITE));

   if(m_flushEachWindow)
      Flush();
   return(true);
  }

//+------------------------------------------------------------------+
//| Write one completed window as a single CSV row.                  |
//| Undefined measurements are written as empty fields rather than   |
//| zeros, so downstream analysis cannot mistake "not measurable" for|
//| a real value of zero.                                            |
//| Returns true when the row reached the file. A successful         |
//| FileWrite() is final: the caller must not retry it, otherwise the|
//| record would be exported twice.                                  |
//+------------------------------------------------------------------+
bool CQuoteCsvWriter::Write(const QuoteWindowRecord &record)
  {
   m_lastError       = QD_CSV_OK;
   m_lastSystemError = 0;

   if(m_handle == INVALID_HANDLE)
     {
      m_lastError = QD_CSV_ERR_WRITE;
      return(false);
     }

//--- the point is printed with the instrument's own precision: a fixed
//--- width either pads useless zeros (0.00001000) or truncates a finer
//--- point, while SYMBOL_DIGITS represents the usual point exactly
   const int pointDecimals = (record.point <= 0.0 || record.point >= 1.0)
                             ? 0
                             : (int)MathCeil(-MathLog10(record.point) - 1.0e-9);
   const int pointDigits   = (record.digits > pointDecimals) ? record.digits : pointDecimals;

   string spreadAverage   = "";
   string spreadMinimum   = "";
   string spreadMaximum   = "";
   string firstMidpoint   = "";
   string lastMidpoint    = "";
   string netDisplacement = "";
   string totalMovement   = "";
   string efficiency      = "";

   if(record.hasQuotes)
     {
      spreadAverage   = DoubleToString(record.spreadAvgPoints, 1);
      spreadMinimum   = DoubleToString(record.spreadMinPoints, 1);
      spreadMaximum   = DoubleToString(record.spreadMaxPoints, 1);
      //--- one decimal more than the symbol: a midpoint rounded to the symbol
      //--- precision can differ from the point based displacement by half a
      //--- point, which would make the exported row unreconcilable
      firstMidpoint   = DoubleToString(record.firstMid, record.digits + 1);
      lastMidpoint    = DoubleToString(record.lastMid, record.digits + 1);
      netDisplacement = DoubleToString(record.netDisplacementPoints, 1);
      totalMovement   = DoubleToString(record.totalMovementPoints, 1);

      //--- efficiency stays empty when total movement is zero
      if(record.efficiencyDefined)
         efficiency = DoubleToString(record.movementEfficiency, 6);
     }

   const uint written = FileWrite(m_handle,
                                  record.runId,
                                  record.symbol,
                                  IntegerToString(record.digits),
                                  DoubleToString(record.point, pointDigits),
                                  TimeToString(record.windowStart, TIME_DATE|TIME_SECONDS),
                                  TimeToString(record.windowEnd, TIME_DATE|TIME_SECONDS),
                                  IntegerToString(record.windowSeconds),
                                  IntegerToString(record.quotes),
                                  IntegerToString(record.invalidQuotes),
                                  record.hasQuotes ? "1" : "0",
                                  record.partial ? "1" : "0",
                                  spreadAverage,
                                  spreadMinimum,
                                  spreadMaximum,
                                  firstMidpoint,
                                  lastMidpoint,
                                  netDisplacement,
                                  totalMovement,
                                  efficiency);
   if(written == 0)
      return(Fail(QD_CSV_ERR_WRITE));

   m_rowsWritten++;

   if(m_flushEachWindow)
      Flush();
   return(true);
  }

//+------------------------------------------------------------------+
//| Ask the terminal to push buffered rows to disk.                  |
//|                                                                  |
//| FileFlush() has no return value and its outcome cannot be        |
//| observed, so this is a request, not a verified durable write. It |
//| can only be issued on an open handle.                            |
//+------------------------------------------------------------------+
void CQuoteCsvWriter::Flush()
  {
   if(m_handle != INVALID_HANDLE)
      FileFlush(m_handle);
  }

//+------------------------------------------------------------------+
//| Flush and release the file handle. Safe to call repeatedly.      |
//+------------------------------------------------------------------+
void CQuoteCsvWriter::Close()
  {
   if(m_handle != INVALID_HANDLE)
     {
      FileFlush(m_handle);
      FileClose(m_handle);
      m_handle = INVALID_HANDLE;
     }
  }

#endif // __QUOTE_DYNAMICS_MQH__
//+------------------------------------------------------------------+
