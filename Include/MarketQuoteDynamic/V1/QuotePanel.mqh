//+------------------------------------------------------------------+
//|                                                  QuotePanel.mqh  |
//|                        Market Quote Dynamics - Part 1 panel      |
//|                                                                  |
//| Compact information panel drawn with chart objects in the upper  |
//| left corner of the chart.                                        |
//|                                                                  |
//| The panel is a pure view: it owns only its QD_PANEL_* objects and|
//| renders a state snapshot supplied by the caller. It has no access|
//| to the measurement engine, so the same container can be extended |
//| by later parts without touching the engine.                      |
//+------------------------------------------------------------------+
#ifndef __QUOTE_PANEL_MQH__
#define __QUOTE_PANEL_MQH__

//--- object slots. The panel always owns a fixed set of objects and
//--- simply leaves the unused ones empty, so a refresh never creates
//--- or deletes chart objects.
#define QP_MAX_LINES       24
#define QP_MAX_SEPARATORS  2

//--- pixel geometry. The panel is anchored to the upper left corner, so
//--- these offsets stay valid when the chart is scrolled or resized.
#define QP_MARGIN_X        10
#define QP_MARGIN_Y        12
#define QP_PADDING         10
#define QP_LINE_GAP        3
#define QP_SECTION_GAP     9
#define QP_MIN_WIDTH       190

//--- A monospace glyph advance is about 0.6 em. The slightly larger
//--- factor keeps the panel wide enough on high DPI screens instead of
//--- clipping the longest line.
#define QP_CHAR_WIDTH      0.62

//+------------------------------------------------------------------+
//| Line kinds, they only drive font size, colour and spacing.       |
//+------------------------------------------------------------------+
enum ENUM_QP_LINE
  {
   QP_TITLE,
   QP_SUBTITLE,
   QP_BODY,
   QP_SEPARATOR
  };

//+------------------------------------------------------------------+
//| Everything the panel displays. The caller fills this from the    |
//| engine and the writer; the panel never reads them directly.      |
//+------------------------------------------------------------------+
struct QuotePanelState
  {
   string            symbol;
   int               digits;
   double            point;
   int               windowSeconds;
   int               completedWindows;
   int               openQuotes;
   int               openInvalidQuotes;
   double            openElapsedSeconds;
   bool              hasLastEmpty;
   datetime          lastEmptyStart;
   int               lastEmptyInvalid;
   bool              csvEnabled;
   bool              csvActive;
   bool              csvAppend;
   string            csvFileName;
   long              rowsWritten;
  };

//+------------------------------------------------------------------+
//| Blend two colours. t = 0 returns 'from', t = 1 returns 'to'.     |
//| colour is stored as 0x00BBGGRR, so red is the low byte.          |
//+------------------------------------------------------------------+
color QPBlendColor(const color from, const color to, const double t)
  {
   const int fr = (int)(from & 0xFF);
   const int fg = (int)((from >> 8) & 0xFF);
   const int fb = (int)((from >> 16) & 0xFF);
   const int tr = (int)(to & 0xFF);
   const int tg = (int)((to >> 8) & 0xFF);
   const int tb = (int)((to >> 16) & 0xFF);

   const int r = (int)MathRound((double)fr + ((double)(tr - fr) * t));
   const int g = (int)MathRound((double)fg + ((double)(tg - fg) * t));
   const int b = (int)MathRound((double)fb + ((double)(tb - fb) * t));

   return((color)((r & 0xFF) | ((g & 0xFF) << 8) | ((b & 0xFF) << 16)));
  }

//+------------------------------------------------------------------+
//| CQuotePanel                                                      |
//+------------------------------------------------------------------+
class CQuotePanel
  {
private:
   bool              m_ready;
   string            m_font;
   int               m_fontSize;
   int               m_fontPx;
   int               m_dpi;
   color             m_background;
   color             m_text;
   color             m_accent;
   color             m_muted;
   color             m_border;
   color             m_rule;

   //--- current content
   int               m_lineCount;
   string            m_lines[QP_MAX_LINES];
   int               m_kinds[QP_MAX_LINES];

   //--- layout helpers
   int               FontPx(const int size) const;
   int               CharWidth(const int size) const;
   int               LineHeight(const int index) const;
   int               LineWidth(const int index) const;
   int               Gap(const int index) const;
   color             LineColor(const int index) const;
   string            Pad(const string text, const int width) const;
   string            KeyValue(const string key, const string value) const;
   string            PointText(const double value) const;
   string            EmptyText(const QuotePanelState &state) const;

   //--- content
   void              ClearLines();
   void              AddLine(const int kind, const string text);
   void              BuildLines(const QuotePanelState &state);

   //--- objects
   string            BackgroundName() const { return(m_prefix + "BG"); }
   string            LineName(const int index) const { return(m_prefix + "L" + IntegerToString(index)); }
   string            SeparatorName(const int index) const { return(m_prefix + "S" + IntegerToString(index)); }
   bool              CreateObjects();
   void              UpdateObjects();
   void              DeleteObjects();

   string            m_prefix;

public:
                     CQuotePanel();
   bool              Init(const string prefix, const bool visible, const string font,
                          const int fontSize, const color background,
                          const color text, const color accent);
   void              Destroy();
   bool              IsVisible() const { return(m_ready); }
   bool              Refresh(const QuotePanelState &state);
  };

//+------------------------------------------------------------------+
//| Constructor                                                      |
//+------------------------------------------------------------------+
CQuotePanel::CQuotePanel()
  {
   m_ready      = false;
   m_prefix     = "";
   m_font       = "Consolas";
   m_fontSize   = 9;
   m_fontPx     = 12;
   m_dpi        = 96;
   m_background = C'28,31,36';
   m_text       = C'214,219,226';
   m_accent     = C'86,166,224';
   m_muted      = C'140,147,157';
   m_border     = C'58,63,70';
   m_rule       = C'70,110,140';
   m_lineCount  = 0;
   ArrayInitialize(m_kinds, QP_BODY);
  }

//+-------------------------------------------------------------------+
//| Create the panel. Returns false when the objects cannot be drawn  |
//| the caller keeps running without a panel in that case.            |
//+-------------------------------------------------------------------+
bool CQuotePanel::Init(const string prefix, const bool visible, const string font,
                       const int fontSize, const color background,
                       const color text, const color accent)
  {
   m_prefix     = (prefix == "") ? "QD_PANEL_" : prefix;
   m_font       = (font == "") ? "Consolas" : font;
   m_fontSize   = (int)MathMax(6, MathMin(24, fontSize));
   m_background = background;
   m_text       = text;
   m_accent     = accent;

//--- derived shades keep the input list short while still giving the
//--- panel a muted second text level and a visible but quiet border
   m_muted  = QPBlendColor(background, text, 0.58);
   m_border = QPBlendColor(background, text, 0.18);
   m_rule   = QPBlendColor(background, accent, 0.55);

   m_dpi    = (int)TerminalInfoInteger(TERMINAL_SCREEN_DPI);
   if(m_dpi <= 0)
      m_dpi = 96;
   m_fontPx = FontPx(m_fontSize);
   m_lineCount = 0;
   m_ready  = false;

//--- a disabled display still clears a panel left behind by a previous run
   if(!visible)
     {
      DeleteObjects();
      return(true);                       // hidden by configuration
     }

//--- drop objects left behind by an interrupted previous session
   DeleteObjects();
   if(!CreateObjects())
      return(false);

   m_ready = true;
   return(true);
  }

//+------------------------------------------------------------------+
//| Remove every object owned by this panel.                         |
//+------------------------------------------------------------------+
void CQuotePanel::Destroy()
  {
   m_ready     = false;
   m_lineCount = 0;
   DeleteObjects();
  }

//+------------------------------------------------------------------+
//| Render one state snapshot.                                       |
//+------------------------------------------------------------------+
bool CQuotePanel::Refresh(const QuotePanelState &state)
  {
   if(!m_ready)
      return(false);

   BuildLines(state);
   UpdateObjects();
   ChartRedraw(0);
   return(true);
  }

//+------------------------------------------------------------------+
//| Pixel height of a font size in points.                           |
//+------------------------------------------------------------------+
int CQuotePanel::FontPx(const int size) const
  {
   return((int)MathRound((double)size * (double)m_dpi / 72.0));
  }

//+------------------------------------------------------------------+
//| Approximate advance of one monospace character.                  |
//+------------------------------------------------------------------+
int CQuotePanel::CharWidth(const int size) const
  {
   return((int)MathCeil((double)FontPx(size) * QP_CHAR_WIDTH));
  }

//+------------------------------------------------------------------+
//| Text height of one line.                                         |
//+------------------------------------------------------------------+
int CQuotePanel::LineHeight(const int index) const
  {
   if(m_kinds[index] == QP_SEPARATOR)
      return(1);

   const int size = (m_kinds[index] == QP_TITLE) ? m_fontSize + 2 : m_fontSize;
   return(FontPx(size) + 4);
  }

//+------------------------------------------------------------------+
//| Text width of one line.                                          |
//+------------------------------------------------------------------+
int CQuotePanel::LineWidth(const int index) const
  {
   if(m_kinds[index] == QP_SEPARATOR)
      return(0);

   const int size = (m_kinds[index] == QP_TITLE) ? m_fontSize + 2 : m_fontSize;
   return(StringLen(m_lines[index]) * CharWidth(size));
  }

//+------------------------------------------------------------------+
//| Space that follows one line.                                     |
//+------------------------------------------------------------------+
int CQuotePanel::Gap(const int index) const
  {
   if(m_kinds[index] == QP_SEPARATOR)
      return(QP_SECTION_GAP);
   if(m_kinds[index] == QP_TITLE)
      return(2);
   return(QP_LINE_GAP);
  }

//+------------------------------------------------------------------+
//| Colour of one line.                                              |
//+------------------------------------------------------------------+
color CQuotePanel::LineColor(const int index) const
  {
   if(m_kinds[index] == QP_TITLE)
      return(m_accent);
   if(m_kinds[index] == QP_SUBTITLE)
      return(m_muted);
   return(m_text);
  }

//+------------------------------------------------------------------+
//| Left align a value column.                                       |
//+------------------------------------------------------------------+
string CQuotePanel::Pad(const string text, const int width) const
  {
   string out = text;
   for(int i = StringLen(text); i < width; i++)
      out += " ";
   return(out);
  }

//+------------------------------------------------------------------+
//| "Key            value" line, aligned in the monospace grid.      |
//+------------------------------------------------------------------+
string CQuotePanel::KeyValue(const string key, const string value) const
  {
   return(Pad(key, 16) + value);
  }

//+------------------------------------------------------------------+
//| Trim a point size to its significant decimals.                   |
//+------------------------------------------------------------------+
string CQuotePanel::PointText(const double value) const
  {
   string text = DoubleToString(value, 8);
   const int dot = StringFind(text, ".");
   if(dot < 0)
      return(text);

   while(StringLen(text) > 0 && StringSubstr(text, StringLen(text) - 1) == "0")
      text = StringSubstr(text, 0, StringLen(text) - 1);
   if(StringLen(text) > 0 && StringSubstr(text, StringLen(text) - 1) == ".")
      text += "0";
   return(text);
  }

//+------------------------------------------------------------------+
//| Time and invalid count of the last window without quotes.        |
//+------------------------------------------------------------------+
string CQuotePanel::EmptyText(const QuotePanelState &state) const
  {
   if(!state.hasLastEmpty)
      return("none yet");
   return(StringFormat("%s (invalid %d)",
                       TimeToString(state.lastEmptyStart, TIME_MINUTES|TIME_SECONDS),
                       state.lastEmptyInvalid));
  }

//+------------------------------------------------------------------+
//| Content assembly.                                                |
//+------------------------------------------------------------------+
void CQuotePanel::ClearLines()
  {
   m_lineCount = 0;
  }

//+------------------------------------------------------------------+
//|                                                                  |
//+------------------------------------------------------------------+
void CQuotePanel::AddLine(const int kind, const string text)
  {
   if(m_lineCount >= QP_MAX_LINES)
      return;
   m_kinds[m_lineCount] = kind;
   m_lines[m_lineCount] = text;
   m_lineCount++;
  }

//+------------------------------------------------------------------+
//|                                                                  |
//+------------------------------------------------------------------+
void CQuotePanel::BuildLines(const QuotePanelState &state)
  {
   ClearLines();

//--- header
   AddLine(QP_TITLE,    "Market Quote Dynamics");
   AddLine(QP_SUBTITLE, "Research tool");
   AddLine(QP_SEPARATOR, "");

//--- instrument and collection status
   AddLine(QP_BODY, KeyValue("Symbol", state.symbol));
   AddLine(QP_BODY, KeyValue("Digits / point",
                             StringFormat("%d / %s", state.digits, PointText(state.point))));
   AddLine(QP_BODY, KeyValue("Window", StringFormat("%d s", state.windowSeconds)));
   AddLine(QP_BODY, KeyValue("Completed", IntegerToString(state.completedWindows)));
   AddLine(QP_BODY, KeyValue("Open quotes", IntegerToString(state.openQuotes)));
   AddLine(QP_BODY, KeyValue("Open invalid", IntegerToString(state.openInvalidQuotes)));
   AddLine(QP_BODY, KeyValue("Open elapsed", StringFormat("%.1f s", state.openElapsedSeconds)));
   AddLine(QP_BODY, KeyValue("Last empty", EmptyText(state)));
   AddLine(QP_SEPARATOR, "");

//--- CSV output
   string csvMode = "disabled";
   if(state.csvEnabled)
      csvMode = state.csvActive ? (state.csvAppend ? "Append" : "Overwrite") : "unavailable";
   AddLine(QP_BODY, KeyValue("Mode", csvMode));
   AddLine(QP_BODY, KeyValue("Rows written", IntegerToString(state.rowsWritten)));
  }

//+------------------------------------------------------------------+
//| Create the fixed object set.                                     |
//+------------------------------------------------------------------+
bool CQuotePanel::CreateObjects()
  {
   if(m_prefix == "")
      return(false);

   bool ok = true;

//--- background card
   const string background = BackgroundName();
   if(!ObjectCreate(0, background, OBJ_RECTANGLE_LABEL, 0, 0, 0))
      ok = false;
   ObjectSetInteger(0, background, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, background, OBJPROP_ANCHOR, ANCHOR_LEFT_UPPER);
   ObjectSetInteger(0, background, OBJPROP_BGCOLOR, m_background);
   ObjectSetInteger(0, background, OBJPROP_COLOR, m_border);
   ObjectSetInteger(0, background, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, background, OBJPROP_WIDTH, 1);
   ObjectSetInteger(0, background, OBJPROP_BACK, false);
   ObjectSetInteger(0, background, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, background, OBJPROP_SELECTED, false);
   ObjectSetInteger(0, background, OBJPROP_ZORDER, 0);

//--- text slots
   for(int i = 0; i < QP_MAX_LINES; i++)
     {
      const string name = LineName(i);
      if(!ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0))
         ok = false;
      ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, name, OBJPROP_ANCHOR, ANCHOR_LEFT_UPPER);
      ObjectSetInteger(0, name, OBJPROP_BACK, false);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, name, OBJPROP_SELECTED, false);
      ObjectSetInteger(0, name, OBJPROP_ZORDER, 100 + i);
      ObjectSetString(0, name, OBJPROP_FONT, m_font);
      ObjectSetInteger(0, name, OBJPROP_FONTSIZE, m_fontSize);
      ObjectSetString(0, name, OBJPROP_TEXT, "");
     }

//--- section rules
   for(int i = 0; i < QP_MAX_SEPARATORS; i++)
     {
      const string name = SeparatorName(i);
      if(!ObjectCreate(0, name, OBJ_RECTANGLE_LABEL, 0, 0, 0))
         ok = false;
      ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, name, OBJPROP_ANCHOR, ANCHOR_LEFT_UPPER);
      ObjectSetInteger(0, name, OBJPROP_BGCOLOR, m_rule);
      ObjectSetInteger(0, name, OBJPROP_COLOR, m_rule);
      ObjectSetInteger(0, name, OBJPROP_BORDER_TYPE, BORDER_FLAT);
      ObjectSetInteger(0, name, OBJPROP_WIDTH, 1);
      ObjectSetInteger(0, name, OBJPROP_BACK, false);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, name, OBJPROP_SELECTED, false);
      ObjectSetInteger(0, name, OBJPROP_ZORDER, 50);
      ObjectSetInteger(0, name, OBJPROP_XSIZE, 0);
      ObjectSetInteger(0, name, OBJPROP_YSIZE, 1);
     }

   return(ok);
  }

//+------------------------------------------------------------------+
//| Re-layout and re-render the current content.                     |
//+------------------------------------------------------------------+
void CQuotePanel::UpdateObjects()
  {
   if(m_prefix == "")
      return;

//--- release slots that are no longer used
   for(int i = m_lineCount; i < QP_MAX_LINES; i++)
      ObjectSetString(0, LineName(i), OBJPROP_TEXT, "");
   for(int i = 0; i < QP_MAX_SEPARATORS; i++)
      ObjectSetInteger(0, SeparatorName(i), OBJPROP_XSIZE, 0);

   if(m_lineCount <= 0)
      return;

//--- measure once, the widest line defines the card width
   int contentWidth = 0;
   for(int i = 0; i < m_lineCount; i++)
      contentWidth = (int)MathMax(contentWidth, LineWidth(i));
   contentWidth = (int)MathMax(contentWidth, QP_MIN_WIDTH);

   const int panelWidth = contentWidth + 2 * QP_PADDING;

   int y          = QP_MARGIN_Y + QP_PADDING;
   int separator  = 0;

   for(int i = 0; i < m_lineCount; i++)
     {
      const int height = LineHeight(i);

      if(m_kinds[i] == QP_SEPARATOR)
        {
         if(separator < QP_MAX_SEPARATORS)
           {
            const string name = SeparatorName(separator);
            ObjectSetInteger(0, name, OBJPROP_XDISTANCE, QP_MARGIN_X + QP_PADDING);
            ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
            ObjectSetInteger(0, name, OBJPROP_XSIZE, contentWidth);
            ObjectSetInteger(0, name, OBJPROP_YSIZE, 1);
            separator++;
           }
        }
      else
        {
         const string name = LineName(i);
         const int size = (m_kinds[i] == QP_TITLE) ? m_fontSize + 2 : m_fontSize;
         ObjectSetString(0, name, OBJPROP_TEXT, m_lines[i]);
         ObjectSetString(0, name, OBJPROP_FONT, m_font);
         ObjectSetInteger(0, name, OBJPROP_FONTSIZE, size);
         ObjectSetInteger(0, name, OBJPROP_COLOR, LineColor(i));
         ObjectSetInteger(0, name, OBJPROP_XDISTANCE, QP_MARGIN_X + QP_PADDING);
         ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
        }

      y += height;
      if(i + 1 < m_lineCount)
         y += Gap(i);
     }

   const int panelHeight = y - QP_MARGIN_Y + QP_PADDING;

   const string background = BackgroundName();
   ObjectSetInteger(0, background, OBJPROP_XDISTANCE, QP_MARGIN_X);
   ObjectSetInteger(0, background, OBJPROP_YDISTANCE, QP_MARGIN_Y);
   ObjectSetInteger(0, background, OBJPROP_XSIZE, panelWidth);
   ObjectSetInteger(0, background, OBJPROP_YSIZE, panelHeight);
  }

//+------------------------------------------------------------------+
//| Delete only the objects owned by this panel.                     |
//+------------------------------------------------------------------+
void CQuotePanel::DeleteObjects()
  {
   if(m_prefix == "")
      return;
   ObjectsDeleteAll(0, m_prefix, 0, -1);
  }

#endif // __QUOTE_PANEL_MQH__
//+------------------------------------------------------------------+
