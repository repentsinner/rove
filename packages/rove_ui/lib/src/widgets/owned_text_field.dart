import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Builds the text field an [OwnedTextField] edits through. The field
/// takes [controller] and [focusNode], and calls [submit] when the operator
/// submits the text.
typedef OwnedTextFieldBuilder =
    Widget Function(
      BuildContext context,
      TextEditingController controller,
      FocusNode focusNode,
      VoidCallback submit,
    );

/// Edits a text value that another component owns (§spec:derived-state).
///
/// The field shows [value] whenever it does not have focus, so the text on
/// screen is the owner's. While it has focus it keeps the operator's edit,
/// whatever the owner emits. Submitting passes the edit to [onCommit], and
/// Escape drops it. Losing focus passes it on too, unless [commitOnBlur] is
/// false, in which case it drops the edit.
///
/// A field edits one value for its lifetime. Give it a key that names the
/// value's owner, so a field for another owner starts from that owner's
/// value.
class OwnedTextField extends StatefulWidget {
  const OwnedTextField({
    super.key,
    required this.value,
    required this.onCommit,
    required this.builder,
    this.commitOnBlur = true,
  });

  /// The owner's value, as text.
  final String value;

  /// Asks the owner to take the edited text. Returns whether a change was
  /// requested; the field shows [value] again when none was.
  final bool Function(String text) onCommit;

  final OwnedTextFieldBuilder builder;

  /// Whether losing focus commits the edit. False for a value that moves
  /// the machine: text left behind half-typed is a valid value of its own,
  /// so only the operator's submit commits it.
  final bool commitOnBlur;

  @override
  State<OwnedTextField> createState() => _OwnedTextFieldState();
}

class _OwnedTextFieldState extends State<OwnedTextField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.value,
  );
  final FocusNode _focusNode = FocusNode();

  /// The text last passed to the owner and not yet answered by a change of
  /// [OwnedTextField.value]. Submitting drops focus, which would otherwise
  /// commit the same text a second time.
  String? _requested;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(OwnedTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value) _requested = null;
    if (!_focusNode.hasFocus) {
      // The owner has answered, or refused, whatever was requested.
      _requested = null;
      _showValue();
    }
  }

  @override
  void dispose() {
    _focusNode
      ..removeListener(_onFocusChanged)
      ..dispose();
    _controller.dispose();
    super.dispose();
  }

  void _showValue() {
    if (_controller.text != widget.value) _controller.text = widget.value;
  }

  void _onFocusChanged() {
    if (_focusNode.hasFocus) return;
    if (widget.commitOnBlur) {
      _commit();
    } else if (_controller.text != _requested) {
      // Text the operator submitted stays until the owner answers it.
      _showValue();
    }
  }

  void _commit() {
    final text = _controller.text;
    if (text == widget.value || text == _requested) return;
    if (widget.onCommit(text)) {
      _requested = text;
    } else {
      _showValue();
    }
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      _showValue();
      _focusNode.unfocus();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    // Key events bubble from the text field to this node, which takes no
    // focus of its own and so leaves Tab traversal to the fields.
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKeyEvent,
      child: widget.builder(context, _controller, _focusNode, _commit),
    );
  }
}
