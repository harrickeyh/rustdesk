// A floating, movable switch for a mode in which taps on the remote screen send
// other inputs than a left click, taking turns if there are two.
//   Tap the round button: turn the mode on or off. Hiding the button turns it off.
//   Tap the label below it: switch between click + Enter, click + Y and one input.
//   Hold the round button: choose the one input.
//   Drag: move it.

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_hbb/models/input_model.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

const double _kWidth = 84;
const double _kButtonSize = 60;
const double _kLabelHeight = 30;
const double _kLabelGap = 4;
const double _kHeight = _kButtonSize + _kLabelGap + _kLabelHeight;
const double _kMargin = 12;

const String _kOptionMode = 'auto-press-mode';
const String _kOptionInput = 'auto-press-input';

const String _kLeftClick = 'click';
const String _kRightClick = 'right-click';
// Games that read the keyboard once per frame miss a press that is released
// immediately.
const Duration _kHold = Duration(milliseconds: 50);

final Map<String, String> _kInputs = {
  _kRightClick: 'Right click',
  'VK_SPACE': 'Space',
  'VK_RETURN': 'Enter',
  'VK_ESCAPE': 'Esc',
  'VK_TAB': 'Tab',
  'VK_UP': 'Up',
  'VK_DOWN': 'Down',
  'VK_LEFT': 'Left',
  'VK_RIGHT': 'Right',
  for (final c in 'abcdefghijklmnopqrstuvwxyz0123456789'.split(''))
    c: c.toUpperCase(),
};

enum _Mode { clickEnter, clickY, single }

class AutoPressButton extends StatefulWidget {
  final FFI ffi;
  const AutoPressButton({super.key, required this.ffi});

  @override
  State<AutoPressButton> createState() => _AutoPressButtonState();
}

class _AutoPressButtonState extends State<AutoPressButton> {
  Offset? _position;
  Rect? _blockedRect;

  bool _on = false;
  _Mode _mode = _Mode.clickEnter;
  String _input = 'VK_SPACE';
  int _turn = 0;

  InputModel get _inputModel => widget.ffi.inputModel;
  CursorModel get _cursorModel => widget.ffi.cursorModel;

  List<String> get _inputs {
    switch (_mode) {
      case _Mode.single:
        return [_input];
      case _Mode.clickEnter:
        return const [_kLeftClick, 'VK_RETURN'];
      case _Mode.clickY:
        return const [_kLeftClick, 'y'];
    }
  }

  String get _label {
    switch (_mode) {
      case _Mode.single:
        return _kInputs[_input] ?? _input;
      case _Mode.clickEnter:
        return 'Click+Enter';
      case _Mode.clickY:
        return 'Click+Y';
    }
  }

  @override
  void initState() {
    super.initState();
    final mode = bind.mainGetLocalOption(key: _kOptionMode);
    _mode = _Mode.values
        .firstWhere((m) => m.name == mode, orElse: () => _Mode.clickEnter);
    final input = bind.mainGetLocalOption(key: _kOptionInput);
    if (_kInputs.containsKey(input)) _input = input;
  }

  @override
  void dispose() {
    _inputModel.onScreenTap = null;
    _setBlockedRect(null);
    super.dispose();
  }

  Future<void> _pressNext() async {
    final inputModel = _inputModel;
    final inputs = _inputs;
    final input = inputs[_turn % inputs.length];
    _turn = (_turn + 1) % inputs.length;
    await _send(inputModel, input, true);
    await Future.delayed(_kHold);
    await _send(inputModel, input, false);
  }

  Future<void> _send(InputModel inputModel, String input, bool down) async {
    if (input == _kLeftClick || input == _kRightClick) {
      final button =
          input == _kLeftClick ? MouseButtons.left : MouseButtons.right;
      await (down ? inputModel.tapDown(button) : inputModel.tapUp(button));
    } else {
      inputModel.inputKey(input, down: down, press: false);
    }
  }

  void _toggle() {
    HapticFeedback.mediumImpact();
    setState(() => _on = !_on);
    _turn = 0;
    _inputModel.onScreenTap = _on ? _pressNext : null;
  }

  void _nextMode() {
    HapticFeedback.selectionClick();
    setState(() {
      _turn = 0;
      _mode = _Mode.values[(_mode.index + 1) % _Mode.values.length];
    });
    bind.mainSetLocalOption(key: _kOptionMode, value: _mode.name);
  }

  Future<void> _showSettings(Offset globalPosition) async {
    final size = MediaQuery.of(context).size;
    final picked = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
          globalPosition.dx,
          globalPosition.dy,
          size.width - globalPosition.dx,
          size.height - globalPosition.dy),
      items: [
        for (final e in _kInputs.entries)
          CheckedPopupMenuItem<String>(
              value: e.key,
              checked: _mode == _Mode.single && e.key == _input,
              child: Text(e.value)),
      ],
    );
    if (picked == null || !mounted) return;
    setState(() {
      _input = picked;
      _turn = 0;
      _mode = _Mode.single;
    });
    bind.mainSetLocalOption(key: _kOptionInput, value: picked);
    bind.mainSetLocalOption(key: _kOptionMode, value: _mode.name);
  }

  // Touches on the button must not also move or click the remote mouse.
  void _setBlockedRect(Rect? rect) {
    if (rect == _blockedRect) return;
    if (_blockedRect != null) _cursorModel.removeBlockedRect(_blockedRect!);
    if (rect != null) _cursorModel.addBlockedRect(rect);
    _blockedRect = rect;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final maxX = max(0.0, constraints.maxWidth - _kWidth);
      final maxY = max(0.0, constraints.maxHeight - _kHeight);
      final wanted = _position ?? Offset(maxX - _kMargin, maxY / 3);
      // Clamp only what is shown, so the button returns to its place when the
      // keyboard closes.
      final shown = Offset(wanted.dx.clamp(0.0, maxX).toDouble(),
          wanted.dy.clamp(0.0, maxY).toDouble());
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _setBlockedRect(shown & const Size(_kWidth, _kHeight));
      });
      return Stack(children: [
        Positioned(
          left: shown.dx,
          top: shown.dy,
          width: _kWidth,
          height: _kHeight,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: (_) => _position = shown,
            onPanUpdate: (d) =>
                setState(() => _position = (_position ?? shown) + d.delta),
            onPanEnd: (_) => setState(() => _position = shown),
            child: Column(children: [
              _roundButton(),
              const SizedBox(height: _kLabelGap),
              _modeLabel(),
            ]),
          ),
        ),
      ]);
    });
  }

  Widget _roundButton() {
    return GestureDetector(
      onTap: _toggle,
      onLongPressStart: (d) => _showSettings(d.globalPosition),
      child: Container(
        width: _kButtonSize,
        height: _kButtonSize,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: _on
              ? Colors.blue.withOpacity(0.8)
              : Colors.black.withOpacity(0.5),
          border: Border.all(color: Colors.white.withOpacity(0.8), width: 2),
        ),
        child: const Icon(Icons.touch_app, color: Colors.white, size: 34),
      ),
    );
  }

  Widget _modeLabel() {
    return GestureDetector(
      onTap: _nextMode,
      child: Container(
        width: _kWidth,
        height: _kLabelHeight,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
          color: Colors.black.withOpacity(0.5),
          borderRadius: BorderRadius.circular(_kLabelHeight / 2),
          border: Border.all(color: Colors.white.withOpacity(0.6)),
        ),
        child: FittedBox(
          child: Text(_label,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.bold)),
        ),
      ),
    );
  }
}
