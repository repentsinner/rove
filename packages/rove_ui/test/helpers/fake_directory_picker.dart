import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';

/// Answers the native folder picker with [pick] for the running test.
void useDirectoryPicker(Future<Uri?> Function() pick) {
  final previous = FilePickerPlatform.instance;
  FilePickerPlatform.instance = _FakeDirectoryPicker(pick);
  addTearDown(() => FilePickerPlatform.instance = previous);
}

class _FakeDirectoryPicker extends FilePickerPlatform {
  _FakeDirectoryPicker(this._pick);

  final Future<Uri?> Function() _pick;

  @override
  Future<Uri?> pickDirectory({
    String? dialogTitle,
    String? initialDirectory,
    AndroidOptions androidOptions = const AndroidOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) => _pick();
}
