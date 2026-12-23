/// The desktop adapter for [WindowAttention] (§spec:event-journal, delivery
/// outside the window): the system alert sound.
library;

import 'package:flutter/services.dart';
import 'package:rove_ui/rove_ui.dart';
import 'package:window_manager/window_manager.dart';

class DesktopWindowAttention implements WindowAttention {
  const DesktopWindowAttention();

  @override
  Future<bool> isInFront() => windowManager.isFocused();

  @override
  Future<void> attract() => SystemSound.play(SystemSoundType.alert);
}
