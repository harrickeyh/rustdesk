// A floating, movable button that presses one input, or takes turns between two.
//   Tap the round button: press the next input.
//   Tap the label below it: switch between one button, click + Enter and click + Y.
//   Hold the round button: choose the button for the first mode.
//   Drag: move it.

import 'dart:async';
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
const Duration _kTapHold = Duration(milliseconds: 50);

final Map<String, String> _kInputs = {
  _kLeftClick: 'Click',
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

enum _Mode { single, clickEnter, clickY }

class AutoPressButton extends StatefulWidget {
  final FFI ffi;
  const AutoPressButton({super.key, required this.ffi});

  @override
  State<AutoPressButton> createState() => _AutoPressButtonState();
}

class _AutoPressButtonState extends State<AutoPressButton>
    with WidgetsBindingObserver {
  Offset? _position;
  Rect? _blockedRect;

  _Mode _mode = _Mode.single;
  String _input = _kLeftClick;

  Timer? _releaseTimer;
  int _turn = 0;
  // Input currently pressed on the remote side.
  String? _pressed;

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
    WidgetsBinding.instance.addObserver(this);
    final mode = bind.mainGetLocalOption(key: _kOptionMode);
    _mode = _Mode.values
        .firstWhere((m) => m.name == mode, orElse: () => _Mode.single);
    final input = bind.mainGetLocalOption(key: _kOptionInput);
    if (_kInputs.containsKey(input)) _input = input;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _release();
    _setBlockedRect(null);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Timers may not run in the background, so don't leave an input pressed.
    if (state != AppLifecycleState.resumed) _release();
  }

  void _pressNext() {
    _release();
    final inputs = _inputs;
    final input = inputs[_turn % inputs.length];
    _turn = (_turn + 1) % inputs.length;
    _pressed = input;
    _send(input, true);
    _releaseTimer = Timer(_kTapHold, _release);
  }

  void _release() {
    _releaseTimer?.cancel();
    _releaseTimer = null;
    final input = _pressed;
    if (input == null) return;
    _pressed = null;
    _send(input, false);
  }

  void _send(String input, bool down) {
    if (input == _kLeftClick || input == _kRightClick) {
      final button =
          input == _kLeftClick ? MouseButtons.left : MouseButtons.right;
      down ? _inputModel.tapDown(button) : _inputModel.tapUp(button);
    } else {
      _inputModel.inputKey(input, down: down, press: false);
    }
  }

  void _onTap() {
    HapticFeedback.lightImpact();
    _pressNext();
  }

  void _nextMode() {
    HapticFeedback.selectionClick();
    setState(() {
      _release();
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
      _release();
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
      onTap: _onTap,
      onLongPressStart: (d) => _showSettings(d.globalPosition),
      child: Container(
        width: _kButtonSize,
        height: _kButtonSize,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.black.withOpacity(0.5),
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
