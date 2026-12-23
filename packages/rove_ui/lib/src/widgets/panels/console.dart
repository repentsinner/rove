// ignore_for_file: newline-before-return
import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_scroll_kit/repl_view.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '../../theming/layout_constants.dart';

/// Console panel with sticky command headers and inline prompt.
///
/// Layout: a single scrollback with sticky command headers. The input
/// line, separators, and status bar are trailing items in the same
/// scroll view — they scroll with the content (REPL-style), not
/// pinned as a fixed footer.
///
/// User-submitted commands are level 0 sections (sticky). Machine
/// responses are level 1 leaves. The sticky header shows which command
/// produced the visible output, matching VS Code terminal behavior.
class Console extends StatefulWidget {
  /// When provided, the console re-requests input focus whenever this
  /// listenable fires and its value is true (i.e. the Console tab is
  /// active). Typed as the read-only [ValueListenable] view so the
  /// console can subscribe to a `PanelLifecycle.isFocused` directly,
  /// without copying the value into a local notifier.
  final ValueListenable<bool>? isActiveTab;

  const Console({super.key, this.isActiveTab});

  @override
  State<Console> createState() => _ConsoleState();
}

class _ConsoleState extends State<Console> with AutomaticKeepAliveClientMixin {
  final TextEditingController _inputController = TextEditingController();
  late final FocusNode _inputFocusNode;
  // ignore: avoid-late-keyword
  late ConsoleMessageService _consoleService;

  StreamSubscription<ConsoleHistoryChange>? _changesSubscription;

  /// Each message's entry, made when the scroll view first reads it.
  final Expando<ConsoleEntry> _entryOf = Expando();

  /// The service's history as entries, read from the service after each
  /// change, since the service owns it. The scroll view keys its section
  /// model on the list's identity, so each change publishes a new view.
  final ValueNotifier<List<ConsoleEntry>> _entriesView = ValueNotifier(
    const [],
  );

  /// Each entry's row, built once per entry and theme. The scroll view
  /// rebuilds its visible rows with every message, and an identical row
  /// widget is one Flutter skips (§spec:widget-rebuild-scope).
  final Expando<(WorkbenchTheme, Widget)> _rows = Expando();

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _inputFocusNode = FocusNode(
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.enter &&
            !HardwareKeyboard.instance.isShiftPressed) {
          _sendCommand();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
    );
    _consoleService = context.read<ConsoleMessageService>();

    _publishEntries();
    _changesSubscription = _consoleService.changes.listen(
      (_) => _publishEntries(),
    );

    widget.isActiveTab?.addListener(_onTabActivated);
    // First build: the tab activation notification fired before
    // initState registered the listener. Check and focus now.
    if (widget.isActiveTab?.value == true) {
      _onTabActivated();
    }
  }

  @override
  void dispose() {
    widget.isActiveTab?.removeListener(_onTabActivated);
    _changesSubscription?.cancel();
    _entriesView.dispose();
    _inputController.dispose();
    _inputFocusNode.dispose();
    super.dispose();
  }

  void _publishEntries() =>
      _entriesView.value = _ConsoleEntries(_consoleService.messages, _entryOf);

  void _onTabActivated() {
    if (widget.isActiveTab?.value == true && _consoleService.canAcceptInput) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_inputFocusNode.hasFocus) {
          _inputFocusNode.requestFocus();
        }
      });
    }
  }

  void _sendCommand() {
    final command = _inputController.text.trim();
    if (command.isEmpty || !_consoleService.canAcceptInput) return;

    _inputController.clear();
    _consoleService.sendCommand(command);
    _inputFocusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context); // Required by AutomaticKeepAliveClientMixin.

    final ct = context.workbenchTheme;
    // Tap anywhere in the console focuses the input.
    return GestureDetector(
      onTap: () => _inputFocusNode.requestFocus(),
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.all(WorkbenchLayoutConstants.spacingSize80),
        child: BlocBuilder<SystemLifecycleCubit, SystemLifecycleState>(
          builder: (context, lifecycleState) {
            final statusText = _resolveStatusText(lifecycleState);
            final canSendInput = ConsoleMessageService.acceptsInput(
              lifecycleState,
            );

            // Trailing items: hr, input, hr, status. Built here, once per
            // lifecycle change, so a message reuses them unchanged.
            final trailing = [
              for (final item in [
                _buildHorizontalRule(ct),
                _buildInlineInput(
                  ct,
                  linkOpen: lifecycleState.lifecycle.isLinkOpen,
                  canSendInput: canSendInput,
                ),
                _buildHorizontalRule(ct),
                Text(
                  statusText ?? '',
                  style: ct.panelLogStyle.copyWith(
                    color: ct.descriptionForeground,
                  ),
                ),
              ])
                SizedBox(
                  height: RoveLayoutConstants.panelItemExtent,
                  child: item,
                ),
            ];

            return ValueListenableBuilder<List<ConsoleEntry>>(
              valueListenable: _entriesView,
              builder: (context, entries, _) => ReplView<ConsoleEntry>(
                entries: entries,
                itemExtent: RoveLayoutConstants.panelItemExtent,
                stickyDecoration: BoxDecoration(color: ct.sideBarBackground),
                trailingItemCount: trailing.length,
                trailingItemBuilder: (context, index) => trailing[index],
                entryBuilder: (context, entry) => _rowFor(ct, entry),
              ),
            );
          },
        ),
      ),
    );
  }

  /// [entry]'s row, reused while the entry and theme are unchanged.
  Widget _rowFor(WorkbenchTheme ct, ConsoleEntry entry) {
    if (_rows[entry] case (final theme, final row) when theme == ct) {
      return row;
    }
    final row = _buildEntryRow(ct, entry);
    _rows[entry] = (ct, row);
    return row;
  }

  /// Horizontal rule rendered as em-dash characters.
  Widget _buildHorizontalRule(WorkbenchTheme ct) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // Approximate character count from available width.
        final charCount = (constraints.maxWidth / 7).floor();
        return Text(
          '\u2014' * charCount,
          style: ct.panelLogStyle.copyWith(color: ct.panelBorderOrTransparent),
          maxLines: 1,
          overflow: TextOverflow.clip,
        );
      },
    );
  }

  /// Input prompt rendered as the last line in the scrollback.
  ///
  /// [canSendInput] gates the field on the operator-input capability
  /// (§spec:mdi-console), not just connection: a connected machine that
  /// cannot accept MDI (busy, alarmed) shows the input disabled.
  Widget _buildInlineInput(
    WorkbenchTheme ct, {
    required bool linkOpen,
    required bool canSendInput,
  }) {
    final textStyle = ct.panelLogStyle.copyWith(color: ct.foreground);

    // Disconnected is the connection-specific case; connected-but-no-canMdi
    // means the machine is busy or otherwise can't accept a line.
    final hintText = !linkOpen
        ? 'not connected'
        : (canSendInput ? '' : 'machine busy');

    return Row(
      children: [
        Text(
          '> ',
          style: textStyle.copyWith(
            color: linkOpen ? ct.successForeground : ct.descriptionForeground,
            fontWeight: FontWeight.bold,
          ),
        ),
        Expanded(
          child: TextField(
            controller: _inputController,
            focusNode: _inputFocusNode,
            enabled: canSendInput,
            style: textStyle,
            cursorWidth: 8,
            cursorColor: ct.foreground,
            decoration: InputDecoration(
              isDense: true,
              contentPadding: EdgeInsets.zero,
              border: InputBorder.none,
              hintText: hintText,
              hintStyle: textStyle.copyWith(color: ct.descriptionForeground),
            ),
          ),
        ),
      ],
    );
  }

  /// Returns status text only when there's something actionable to say.
  String? _resolveStatusText(SystemLifecycleState lifecycleState) {
    final lifecycle = lifecycleState.lifecycle;
    if (!lifecycle.isOperational) return null;

    final operational = lifecycle as SystemLifecycleOperational;

    return switch (operational.activityState) {
      ActivityToolChanging() => 'Commands queued while in tool change state',
      ActivityHolding() => 'Feed hold active',
      _ => null,
    };
  }

  Widget _buildEntryRow(WorkbenchTheme ct, ConsoleEntry entry) {
    final textStyle = ct.panelLogStyle.copyWith(
      color: entry.isInput ? ct.focusBorder : ct.foreground,
    );

    return Row(
      children: [
        // Count badge (only show if > 1) — excluded from text selection
        if (entry.count > 1)
          SelectionContainer.disabled(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              margin: const EdgeInsets.only(right: 6),
              decoration: BoxDecoration(
                color: ct.descriptionBadgeBackground,
                borderRadius: const BorderRadius.all(Radius.circular(7)),
              ),
              child: Text(
                '${entry.count}',
                style: textStyle.copyWith(
                  color: ct.descriptionForeground,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),

        // Entry content (truncated with ellipsis). Trailing newline
        // matches the prior renderer's selection-rectangle layout.
        Expanded(
          child: Text(
            '${entry.value}\n',
            style: textStyle,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

/// Adapter that exposes a [ConsoleMessage] to [ReplView] via the
/// [ConsoleEntry] interface. Keeps [ConsoleMessage] (in the pure-Dart
/// `cnc_machine_domain` package) free of a Flutter-package dependency.
class _ConsoleMessageEntry implements ConsoleEntry {
  final ConsoleMessage message;

  const _ConsoleMessageEntry(this.message);

  @override
  String get value => message.value;

  @override
  bool get isInput => message.isOutgoing;

  @override
  String get coalescingKey => message.coalescingKey;

  @override
  int get count => message.count;

  @override
  Object get identity => message.id;
}

/// The service's history as the scroll view's entries. An entry is made on
/// its first read and kept for its message, so a change costs the entries
/// the scroll view reads, not one per retained message (§spec:frame-budget).
class _ConsoleEntries extends ListBase<ConsoleEntry> {
  _ConsoleEntries(this._messages, this._entryOf);

  final List<ConsoleMessage> _messages;
  final Expando<ConsoleEntry> _entryOf;

  @override
  int get length => _messages.length;

  @override
  set length(int newLength) =>
      throw UnsupportedError('The service owns the console history.');

  @override
  ConsoleEntry operator [](int index) {
    final message = _messages[index];
    return _entryOf[message] ??= _ConsoleMessageEntry(message);
  }

  @override
  void operator []=(int index, ConsoleEntry value) =>
      throw UnsupportedError('The service owns the console history.');
}
