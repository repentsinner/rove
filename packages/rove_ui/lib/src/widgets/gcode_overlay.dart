import 'dart:math' as math;

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '../theming/gcode_syntax_spans.dart';

/// Diameter of the POI gutter dot (rendered in the gutter icon column).
const double _poiDotSize = 6.0;

/// Lines shown on each side of the active line: as many that already ran
/// above it as run next below it.
@visibleForTesting
const int gcodeOverlayContextLines = 5;

/// Rows in the window: the history, the active line, and the lookahead.
const int _windowLineCount = gcodeOverlayContextLines * 2 + 1;

/// Height of each line in logical pixels.
const double _lineHeight = 20.0;

/// Width of the caret column (the `>` indicator).
const double _caretWidth = 16.0;

/// Width of the gutter icon column (error/warning markers).
const double _gutterIconWidth = 18.0;

/// Horizontal padding inside the overlay container.
const double _horizontalPadding = 12.0;

/// Vertical padding inside the overlay container.
const double _verticalPadding = 8.0;

/// Whitespace separator between line content and annotation.
const String _annotationSeparator = '  ';

/// Width of the overlay in logical pixels.
const double _overlayWidth = 600.0;

/// Width of one line-number digit in the editor monospace font.
const double _gutterDigitWidth = 9.0;

/// Space between the line numbers and the caret column.
const double _gutterTrailingSpace = 8.0;

/// Opacity of the active line, the strongest in the window. Keeps the
/// overlay subtle over the 3D visualizer.
const double _maxOpacity = 0.35;

/// The opacity of the farthest history line, as a fraction of
/// [_maxOpacity]. Every relative opacity below is such a fraction. History
/// ends dimmer than lookahead, so the lines that already ran fade out.
const double _historyFarFraction = 0.2;

/// The opacity of the farthest lookahead line, as a fraction of
/// [_maxOpacity].
const double _lookaheadFarFraction = 0.6;

/// G-code file overlay on the visualizer (lower-left).
///
/// Displays a fixed window of the loaded G-code file with line-snapped
/// scrolling, a line number gutter, and a `>` caret on the active line:
/// [gcodeOverlayContextLines] above the active line and as many below it
/// (§spec:gcode-file-view). The window's height does not depend on the
/// space the overlay is given; it sits at the bottom of that space and
/// clips its top rows when the space is shorter. Each line's opacity
/// follows its distance from the active line: both sides stay readable
/// near it, and history fades out at its far end.
///
/// Each visible line receives an inlay hint annotation from the active
/// formatter (pseudocode or natural language), filtered by the user's
/// visibility threshold. Annotations render with `comment` scope styling
/// and are display-only.
///
/// Visible when a job is selected and either ready or executing.
///
/// **Rebuild scope (§spec:widget-rebuild-scope)**: [GCodeOverlayViewCubit]
/// emits only when the program, the lines, the active line, the snapshots,
/// or the hint settings change, and the validation builder rebuilds only
/// for a new report or a new validated program. A row whose inputs are
/// unchanged reuses its widget, so an active-line move rebuilds only the
/// rows it restyles.
class GCodeOverlay extends StatefulWidget {
  const GCodeOverlay({super.key});

  @override
  State<GCodeOverlay> createState() => _GCodeOverlayState();
}

class _GCodeOverlayState extends State<GCodeOverlay> {
  /// Memoizing cache for syntax span tokenization + scope resolution.
  /// It drops its entries itself when the [TokenTheme] changes.
  final GCodeSyntaxSpanCache _spanCache = GCodeSyntaxSpanCache();

  final LineErrorIndex _lineErrors = LineErrorIndex();

  final _OverlayRowCache _rows = _OverlayRowCache();

  static ValidationReport? _reportOf(PreRunValidationState state) =>
      state is PreRunValidationCompleted ? state.report : null;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<GCodeOverlayViewCubit, GCodeOverlayViewState>(
      builder: (context, view) {
        if (!view.isVisible) return const SizedBox.shrink();
        return BlocBuilder<PreRunValidationCubit, PreRunValidationState>(
          buildWhen: (previous, next) =>
              !identical(_reportOf(previous), _reportOf(next)) ||
              !identical(previous.program, next.program),
          builder: (context, validationState) {
            final ct = context.workbenchTheme;
            return _GCodeOverlayContent(
              view: view,
              colors: ct,
              spanCache: _spanCache,
              lineErrors: _lineErrors.lookup(
                report: _reportOf(validationState),
                validated: validationState.program,
                shown: view.program,
              ),
              rows: _rows,
            );
          },
        );
      },
    );
  }
}

/// Returns [report]'s errors by line, keeping the highest-severity error
/// per line, when [report] is for the [shown] program.
///
/// [validated] is the program the report names. A report on another
/// program indexes nothing, so its errors never mark the shown lines.
@visibleForTesting
Map<int, ValidationError> indexLineErrors({
  required ValidationReport? report,
  required GCodeFile? validated,
  required GCodeFile? shown,
}) {
  if (report == null || !identical(validated, shown)) return const {};
  final map = <int, ValidationError>{};
  for (final error in report.errors) {
    final existing = map[error.lineIndex];
    if (existing == null || error.severity.index < existing.severity.index) {
      map[error.lineIndex] = error;
    }
  }
  return map;
}

/// The overlay's memo of [indexLineErrors] (§spec:memoized-derivations).
///
/// The key holds the report, the program it names, and the program shown,
/// each by identity. A lookup with every component unchanged returns the
/// held index; any other lookup recomputes it.
@visibleForTesting
class LineErrorIndex {
  ({ValidationReport? report, GCodeFile? validated, GCodeFile? shown})? _key;
  Map<int, ValidationError> _index = const {};

  /// Returns the line errors for [shown] from [report], which names
  /// [validated].
  Map<int, ValidationError> lookup({
    required ValidationReport? report,
    required GCodeFile? validated,
    required GCodeFile? shown,
  }) {
    final key = _key;
    if (key != null &&
        identical(key.report, report) &&
        identical(key.validated, validated) &&
        identical(key.shown, shown)) {
      return _index;
    }
    _key = (report: report, validated: validated, shown: shown);
    return _index = indexLineErrors(
      report: report,
      validated: validated,
      shown: shown,
    );
  }
}

/// The inputs that restyle a row as the window moves.
///
/// A row's distance opacity is applied around the cached row, so it is
/// left out of the key: a move of the active line restyles only the rows
/// that gain or lose the caret.
typedef _RowKey = ({int lineIndex, bool isActive, bool hasCaret});

/// Built rows and parsed commands for the visible window.
///
/// A row depends on its line, whether it is active, and inputs shared by
/// every row: the lines, snapshots, hint settings, theme, span cache, and
/// error index. While the shared inputs hold, a row whose key repeats
/// reuses its widget, and Flutter skips rebuilding it. Entries outside the
/// window are dropped, so the cache stays the size of the window however
/// long the program is.
class _OverlayRowCache {
  List<Object?> _shared = const [];
  Map<_RowKey, Widget> _rows = {};
  Map<int, GCodeCommand> _commands = {};
  Map<_RowKey, Widget> _nextRows = {};
  Map<int, GCodeCommand> _nextCommands = {};

  /// Start a build, discarding every entry if a shared input changed.
  void begin(List<Object?> shared) {
    var unchanged = shared.length == _shared.length;
    for (var i = 0; unchanged && i < shared.length; i++) {
      unchanged = identical(shared[i], _shared[i]);
    }
    if (!unchanged) {
      _shared = shared;
      _rows = {};
      _commands = {};
    }
    _nextRows = {};
    _nextCommands = {};
  }

  /// The parsed command for the line at [lineIndex].
  GCodeCommand command(int lineIndex, String line) => _nextCommands[lineIndex] =
      _commands[lineIndex] ?? GCodeCommand.parse(line, lineIndex + 1);

  /// The row for [key], built by [build] only when no cached row matches.
  Widget row(_RowKey key, Widget Function() build) =>
      _nextRows[key] = _rows[key] ?? build();

  /// Finish a build, keeping only the entries it used.
  void end() {
    _rows = _nextRows;
    _commands = _nextCommands;
  }
}

/// The rendered overlay content.
class _GCodeOverlayContent extends StatelessWidget {
  final GCodeOverlayViewState view;
  final WorkbenchTheme colors;
  final GCodeSyntaxSpanCache spanCache;

  /// Per-line validation errors, keyed by zero-based line index.
  final Map<int, ValidationError> lineErrors;

  final _OverlayRowCache rows;

  const _GCodeOverlayContent({
    required this.view,
    required this.colors,
    required this.spanCache,
    required this.lineErrors,
    required this.rows,
  });

  @override
  Widget build(BuildContext context) {
    // The window keeps its own height: in a taller space it sits at the
    // bottom, and in a shorter one its top rows clip. An unbounded space
    // takes the window's size. Render-object wrappers keep the move of the
    // active line from rebuilding layout widgets.
    return ClipRect(
      child: LimitedBox(
        maxWidth: _overlayWidth,
        maxHeight: _windowHeight,
        child: OverflowBox(
          alignment: Alignment.bottomLeft,
          minWidth: _overlayWidth,
          maxWidth: _overlayWidth,
          minHeight: 0,
          maxHeight: double.infinity,
          child: _buildContent(),
        ),
      ),
    );
  }

  /// The height of the full window with its padding.
  static const double _windowHeight =
      _windowLineCount * _lineHeight + _verticalPadding * 2;

  Widget _buildContent() {
    final lines = view.lines;
    // The executing line, or with no run the line the operator asked to
    // see (Show line). Only the executing line takes the caret.
    final caretIndex = view.activeLineIndex;
    final activeIndex = caretIndex ?? view.revealedLineIndex;
    final window = _computeWindow(
      totalLines: lines.length,
      activeLineIndex: activeIndex,
    );

    // Gutter width based on max line number digits.
    final gutterWidth =
        '${lines.length}'.length * _gutterDigitWidth + _gutterTrailingSpace;

    // The formatter is built only if a row misses the cache.
    InlayHintFormatter? formatter;

    rows.begin([
      lines,
      view.modalSnapshots,
      view.hintSettings,
      colors,
      spanCache,
      lineErrors,
    ]);
    // Blank rows stand in for lines before the file's start and after its
    // end, so the active line keeps its row.
    final children = <Widget>[
      if (window.leadingBlankRows > 0)
        SizedBox(height: window.leadingBlankRows * _lineHeight),
    ];
    for (int i = window.start; i < window.end; i++) {
      final key = (
        lineIndex: i,
        isActive: i == activeIndex,
        hasCaret: i == caretIndex,
      );
      // Rows reorder as the window slides; the key moves each row's
      // element with it instead of rebuilding every slot. Each row is
      // drawn at the active line's opacity and scaled to its own here.
      children.add(
        Opacity(
          key: ValueKey(i),
          opacity: _relativeOpacity(i, activeIndex),
          child: rows.row(key, () {
            final command = rows.command(i, lines[i]);
            return _buildLine(
              colors,
              line: lines[i],
              lineIndex: i,
              command: command,
              isActive: key.isActive,
              hasCaret: key.hasCaret,
              gutterWidth: gutterWidth,
              annotation: _annotationFor(
                i,
                command,
                formatter ??= view.hintSettings.createFormatter(),
              ),
              validationError: lineErrors[i],
            );
          }),
        ),
      );
    }
    rows.end();
    if (window.trailingBlankRows > 0) {
      children.add(SizedBox(height: window.trailingBlankRows * _lineHeight));
    }

    return SizedBox(
      width: _overlayWidth,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: _horizontalPadding,
          vertical: _verticalPadding,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: children,
        ),
      ),
    );
  }

  /// Produce an annotation string for [command] on the line at
  /// [lineIndex], or an empty string when the line should not be annotated.
  String _annotationFor(
    int lineIndex,
    GCodeCommand command,
    InlayHintFormatter formatter,
  ) {
    if (!view.hintSettings.shouldAnnotate(command.commandType)) return '';

    final modalSnapshots = view.modalSnapshots;
    final modalState = lineIndex < modalSnapshots.length
        ? modalSnapshots[lineIndex]
        : null;

    return formatter.format(command, modalState: modalState);
  }

  Widget _buildLine(
    WorkbenchTheme ct, {
    required int lineIndex,
    required String line,
    required GCodeCommand command,
    required bool isActive,
    required bool hasCaret,
    required double gutterWidth,
    required String annotation,
    ValidationError? validationError,
  }) {
    final hasError = validationError != null;
    final errorColor = hasError
        ? (validationError.severity == ValidationSeverity.blocking
              ? ct.errorForeground
              : validationError.severity == ValidationSeverity.warning
              ? ct.warningForeground
              : ct.infoForeground)
        : null;

    final baseColor = isActive ? ct.foreground : ct.descriptionForeground;
    final color = baseColor.withValues(alpha: _maxOpacity);

    // G-code renders in the editor monospace (loglineMessage), not the
    // chrome sans — the gutter-width math below assumes fixed-width digits.
    final lineStyle = ct.loglineMessage.copyWith(
      color: color,
      fontWeight: isActive ? FontWeight.w600 : FontWeight.normal,
    );

    // Build text spans from memoized cache — tokenization and scope
    // resolution run once per unique line text, not per frame.
    final syntaxSpans = spanCache.spans(line, ct.tokenTheme, lineStyle);
    // Apply the active line's opacity to each syntax span.
    final fadedSyntaxSpans = syntaxSpans.map((span) {
      final spanColor = span.style?.color ?? color;
      return TextSpan(
        text: span.text,
        style: span.style?.copyWith(
          color: spanColor.withValues(alpha: _maxOpacity),
        ),
      );
    });
    // Apply squiggly underline to code spans before appending annotation.
    final codeSpans = hasError
        ? fadedSyntaxSpans
              .map(
                (span) => TextSpan(
                  text: span.text,
                  style: span.style?.copyWith(
                    decoration: TextDecoration.underline,
                    decorationStyle: TextDecorationStyle.wavy,
                    decorationColor: errorColor!.withValues(alpha: _maxOpacity),
                    decorationThickness: 2.0,
                  ),
                ),
              )
              .toList()
        : fadedSyntaxSpans.toList();

    final displaySpans = <InlineSpan>[...codeSpans];

    if (annotation.isNotEmpty) {
      final commentStyle = ct.tokenTheme.resolve('comment');
      final annotationColor =
          (commentStyle.foreground ?? ct.descriptionForeground).withValues(
            alpha: _maxOpacity,
          );

      displaySpans.add(
        TextSpan(
          text: '$_annotationSeparator; $annotation',
          style: commentStyle
              .apply(lineStyle)
              .copyWith(color: annotationColor, fontWeight: FontWeight.normal),
        ),
      );
    }

    // Derive POI type from parsed command type — not raw text regex.
    final poiType = command.commandType.poiType;

    // Build the gutter icon: validation errors take priority over POI dots.
    Widget? gutterIcon;
    if (hasError) {
      gutterIcon = Icon(
        validationError.severity == ValidationSeverity.blocking
            ? Symbols.error_rounded
            : Symbols.warning_rounded,
        size: 14,
        color: errorColor!.withValues(alpha: _maxOpacity),
      );
    } else if (poiType != null) {
      gutterIcon = Center(
        key: Key('poi-marker-$lineIndex'),
        child: Container(
          width: _poiDotSize,
          height: _poiDotSize,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: _poiColor(ct, poiType).withValues(alpha: _maxOpacity),
          ),
        ),
      );
    }

    // Every column has a fixed width and the gutter and caret draw with
    // RichText, as the code does: a row is built for each line that enters
    // the window, so it holds only render-object widgets. RichText ignores
    // the system text scale, and the overlay keeps it unscaled on purpose:
    // the code column was never scaled, the fixed [_lineHeight] rows and
    // the gutter-width math assume unscaled monospace digits, and a scaled
    // gutter would misalign with its code.
    final codeWidth =
        _overlayWidth -
        _horizontalPadding * 2 -
        _gutterIconWidth -
        gutterWidth -
        _caretWidth;
    return SizedBox(
      height: _lineHeight,
      child: Row(
        children: [
          // Gutter icon column (validation errors or POI markers)
          SizedBox(width: _gutterIconWidth, child: gutterIcon),
          // Line number gutter (always visible)
          SizedBox(
            width: gutterWidth,
            child: RichText(
              text: TextSpan(
                text: '${lineIndex + 1}',
                style: ct.loglineMessage.copyWith(color: color),
              ),
              textAlign: TextAlign.right,
            ),
          ),
          // Caret column
          SizedBox(
            width: _caretWidth,
            child: hasCaret
                ? RichText(
                    text: TextSpan(
                      text: '>',
                      style: ct.loglineMessage.copyWith(
                        color: ct.foreground,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    textAlign: TextAlign.center,
                  )
                : null,
          ),
          // G-code content with annotation
          SizedBox(
            width: codeWidth,
            child: RichText(
              text: TextSpan(children: displaySpans),
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
            ),
          ),
        ],
      ),
    );
  }

  /// Map POI type to a theme color.
  ///
  /// - toolChange (M6): warning (orange) — most critical operator action
  /// - pause/optionalPause (M0/M1): info (blue) — operator attention
  /// - homeReturn (G28/G30): accent — machine repositioning
  Color _poiColor(WorkbenchTheme ct, PointOfInterestType type) =>
      switch (type) {
        PointOfInterestType.toolChange => ct.warningForeground,
        PointOfInterestType.pause ||
        PointOfInterestType.optionalPause => ct.infoForeground,
        PointOfInterestType.homeReturn => ct.accentForeground,
      };

  /// The opacity of the line at [lineIndex] as a fraction of the active
  /// line's, from its distance to the active line at [activeIndex].
  ///
  /// Both sides ease along the same curve, staying near full opacity close
  /// to the active line and dimming toward the window's far ends. History
  /// eases to [_historyFarFraction], starting just below full so a line
  /// that ran reads as done. Lookahead eases from full opacity to
  /// [_lookaheadFarFraction], so the next few lines read as strongly as the
  /// active one. Without an active line every line is at full opacity.
  static double _relativeOpacity(int lineIndex, int? activeIndex) {
    if (activeIndex == null) return 1.0;
    final distance = lineIndex - activeIndex;
    if (distance == 0) return 1.0;
    if (distance < 0) {
      return _eased(-distance / gcodeOverlayContextLines, _historyFarFraction);
    }
    // One lookahead line is the far end itself.
    final reach = gcodeOverlayContextLines > 1
        ? (distance - 1) / (gcodeOverlayContextLines - 1)
        : 1.0;
    return _eased(reach, _lookaheadFarFraction);
  }

  /// Full opacity at [reach] 0, easing quadratically to [far] at 1.
  static double _eased(double reach, double far) =>
      1 - (1 - far) * reach * reach;

  /// The lines to display, with the blank rows that keep the window at
  /// [_windowLineCount] rows.
  ///
  /// The window holds [gcodeOverlayContextLines] lines above the active
  /// line and as many below it. Without an active line it shows the file's
  /// first lines.
  static _LineWindow _computeWindow({
    required int totalLines,
    required int? activeLineIndex,
  }) {
    if (activeLineIndex == null) {
      final end = math.min(_windowLineCount, totalLines);
      return _LineWindow(
        start: 0,
        end: end,
        leadingBlankRows: 0,
        trailingBlankRows: _windowLineCount - end,
      );
    }
    // A cursor past the file's end anchors on its last line.
    final active = math.min(activeLineIndex, totalLines - 1);
    final start = math.max(0, active - gcodeOverlayContextLines);
    final end = math.min(totalLines, active + gcodeOverlayContextLines + 1);
    return _LineWindow(
      start: start,
      end: end,
      leadingBlankRows: gcodeOverlayContextLines - (active - start),
      trailingBlankRows: gcodeOverlayContextLines - (end - active - 1),
    );
  }
}

/// A range of line indices [start, end), with the blank rows above and
/// below it that fill the window.
class _LineWindow {
  final int start;
  final int end;
  final int leadingBlankRows;
  final int trailingBlankRows;

  const _LineWindow({
    required this.start,
    required this.end,
    required this.leadingBlankRows,
    required this.trailingBlankRows,
  });
}
