// Gene - Dec, 20, 2026: switch from deprecated flutter/material.dart to material_ui for Flutter 3.50
// import 'package:flutter/material.dart';
import 'package:material_ui/material_ui.dart';
import 'tool_handler.dart';

class TextToolHandler extends ToolHandler {
  TextToolHandler(super.delegate);

  @override
  void onPanStart(DragStartDetails details, Offset pos) {
    delegate.showTextPrompt(pos);
  }

  @override
  void onPanUpdate(DragUpdateDetails details, Offset pos) {}

  @override
  void onPanEnd(DragEndDetails details) {}

  @override
  void onTapUp(TapUpDetails details, Offset pos) {
    delegate.showTextPrompt(pos);
  }
}
