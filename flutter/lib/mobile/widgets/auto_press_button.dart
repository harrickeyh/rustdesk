// A floating, movable button that repeats an input until it is tapped again.
//   Tap the round button: start or stop.
//   Tap the label below it: switch between one button, click + Enter and click + Y.
//   Hold the round button: choose the button for the first mode, and the speed.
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
const String _kOptionRate = 'auto-press-rate';

const String _kLeftClick = 'click';
const String _kRightClick = 'right-click';
const List<int> _kRates = [5, 10, 20];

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
  int _rate = 10;

  Timer? _timer;
  // Inputs currently pressed on the remote side.
  List<String> _pressed = const [];

  InputModel get _inputModel => widget.ffi.inputModel;
  CursorModel get _cursorModel => widget.ffi.cursorModel;
  bool get _running => _timer != null;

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
    final rate = int.tryParse(bind.mainGetLocalOption(key: _kOptionRate));
    if (_kRates.contains(rate)) _rate = rate!;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    _setBlockedRect(null);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Never keep pressing while the user can't see the button.
    if (state != AppLifecycleState.resumed && _running) {
      setState(_stop);
    }
  }

  void _start() {
    _timer?.cancel();
    // Hold for half of each cycle: games that read the keyboard once per frame
    // miss a press that is released immediately.
    _timer = Timer.periodic(
        Duration(milliseconds: 500 ~/ _rate), (_) => _toggleInputs());
    _toggleInputs();
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    _release();
  }

  void _toggleInputs() {
    if (_pressed.isNotEmpty) {
      _release();
      return;
    }
    _pressed = _inputs;
    for (final input in _pressed) {
      _send(input, true);
    }
  }

  void _release() {
    for (final input in _pressed) {
      _send(input, false);
    }
    _pressed = const [];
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
    HapticFeedback.mediumImpact();
    setState(() => _running ? _stop() : _start());
  }

  void _nextMode() {
    HapticFeedback.selectionClick();
    setState(() {
      _release();
      _mode = _Mode.values[(_mode.index + 1) % _Mode.values.length];
    });
    bind.mainSetLocalOption(key: _kOptionMode, value: _mode.name);
  }

  Future<void> _showSettings(Offset globalPosition) async {
    setState(_stop);
    final size = MediaQuery.of(context).size;
    final picked = await showMenu<Object>(
      context: context,
      position: RelativeRect.fromLTRB(
          globalPosition.dx,
          globalPosition.dy,
          size.width - globalPosition.dx,
          size.height - globalPosition.dy),
      items: [
        for (final rate in _kRates)
          CheckedPopupMenuItem<Object>(
              value: rate,
              checked: rate == _rate,
              child: Text('$rate times a second')),
        const PopupMenuDivider(),
        for (final e in _kInputs.entries)
          CheckedPopupMenuItem<Object>(
              value: e.key,
              checked: _mode == _Mode.single && e.key == _input,
              child: Text(e.value)),
      ],
    );
    if (picked == null || !mounted) return;
    if (picked is int) {
      setState(() => _rate = picked);
      bind.mainSetLocalOption(key: _kOptionRate, value: '$picked');
    } else if (picked is String) {
      setState(() {
        _input = picked;
        _mode = _Mode.single;
      });
      bind.mainSetLocalOption(key: _kOptionInput, value: picked);
      bind.mainSetLocalOption(key: _kOptionMode, value: _mode.name);
    }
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
          color: _running
              ? Colors.red.withOpacity(0.75)
              : Colors.black.withOpacity(0.5),
          border: Border.all(color: Colors.white.withOpacity(0.8), width: 2),
        ),
        child: Icon(_running ? Icons.stop : Icons.play_arrow,
            color: Colors.white, size: 34),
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
