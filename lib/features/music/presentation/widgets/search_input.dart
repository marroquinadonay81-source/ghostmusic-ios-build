import 'package:flutter/material.dart';


class SearchInput extends StatefulWidget {
  const SearchInput({
    required this.onSubmitted,
    required this.hintText,
    required this.tooltip,
    required this.clearTooltip,
    this.onChanged,
    this.onFocusChanged,
    this.onKeyEvent,
    this.onCleared,
    this.initialText = '',
    this.compact = false,
    this.requestFocusOnClear = true,
    this.autofocus = false,
    super.key,
  });

  final ValueChanged<String> onSubmitted;
  final String hintText;
  final String tooltip;
  final String clearTooltip;
  final ValueChanged<String>? onChanged;
  final void Function(bool hasFocus, String text)? onFocusChanged;
  final KeyEventResult Function(FocusNode node, KeyEvent event)? onKeyEvent;
  final VoidCallback? onCleared;
  final String initialText;
  final bool compact;
  final bool requestFocusOnClear;
  final bool autofocus;

  @override
  State<SearchInput> createState() => _SearchInputState();
}

class _SearchInputState extends State<SearchInput> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;
  bool _hadText = false;
  bool _synchronizingInitialText = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
    _focusNode = FocusNode(onKeyEvent: _handleKeyEvent);
    _hadText = _controller.text.isNotEmpty;
    _controller.addListener(_handleTextChanged);
    _focusNode.addListener(_handleFocusChanged);
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) =>
      widget.onKeyEvent?.call(node, event) ?? KeyEventResult.ignored;

  @override
  void didUpdateWidget(covariant SearchInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialText == oldWidget.initialText ||
        widget.initialText == _controller.text) {
      return;
    }

    // A browse-category card can submit a query without typing into this
    // field. Keep the visible value aligned with that external state change,
    // without treating an externally supplied empty value as a user clear.
    _synchronizingInitialText = true;
    _controller.value = TextEditingValue(
      text: widget.initialText,
      selection: TextSelection.collapsed(offset: widget.initialText.length),
    );
    _hadText = widget.initialText.isNotEmpty;
    _synchronizingInitialText = false;
  }

  void _handleTextChanged() {
    final hasText = _controller.text.isNotEmpty;
    if (!_synchronizingInitialText && _hadText && !hasText) {
      widget.onCleared?.call();
    }
    _hadText = hasText;
    if (!_synchronizingInitialText) {
      setState(() {});
    }
  }

  void _handleFocusChanged() {
    widget.onFocusChanged?.call(_focusNode.hasFocus, _controller.text);
  }

  @override
  void dispose() {
    _controller.removeListener(_handleTextChanged);
    _focusNode.removeListener(_handleFocusChanged);
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    void submit() => widget.onSubmitted(_controller.text);

    void clear() {
      _controller.clear();
      if (widget.requestFocusOnClear) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _focusNode.requestFocus();
        });
      }
    }

    final hasText = _controller.text.isNotEmpty;
    final dark = Theme.of(context).brightness == Brightness.dark;
    // GhostMusic: buscador estilo Apple Music, una barrita gris redondeada
    // con la lupa a la izquierda. Se busca con el teclado (botón Buscar).
    final fill = dark ? const Color(0x24FFFFFF) : const Color(0xFFE9E9EE);
    final muted = dark ? const Color(0xB3FFFFFF) : const Color(0xFF6E6E73);
    final height = widget.compact ? 38.0 : 44.0;

    return Container(
      key: const ValueKey('search-input-surface'),
      constraints: BoxConstraints(minHeight: height),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          const SizedBox(width: 10),
          Icon(Icons.search_rounded, size: 21, color: muted),
          const SizedBox(width: 6),
          Expanded(
            child: TextField(
              controller: _controller,
              focusNode: _focusNode,
              autofocus: widget.autofocus,
              textInputAction: TextInputAction.search,
              onChanged: widget.onChanged,
              onSubmitted: (_) => submit(),
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                fontSize: 17,
              ),
              decoration: InputDecoration(
                hintText: widget.hintText,
                hintStyle: TextStyle(color: muted, fontSize: 17),
                isDense: true,
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
              ),
            ),
          ),
          if (hasText)
            IconButton(
              key: const ValueKey('search-clear-button'),
              tooltip: widget.clearTooltip,
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.cancel_rounded, size: 19, color: muted),
              onPressed: clear,
            )
          else
            const SizedBox(width: 10),
        ],
      ),
    );
  }
}
