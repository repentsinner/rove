import 'package:bloc/bloc.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:logging/logging.dart';

final _log = Logger('InlayHintSettingsCubit');

/// Cubit managing inlay hint annotation preferences.
///
/// Holds the active [InlayHintSettings] and exposes methods to
/// change annotation style and visibility threshold. The overlay
/// widget reads these settings to decide which formatter to use
/// and which commands to annotate.
class InlayHintSettingsCubit extends Cubit<InlayHintSettings> {
  InlayHintSettingsCubit() : super(InlayHintSettings.defaults);

  /// Change the annotation style (pseudocode / natural language).
  void setAnnotationStyle(AnnotationStyle style) {
    _log.fine('Annotation style changed to ${style.displayName}');
    emit(state.copyWith(annotationStyle: style));
  }

  /// Change the visibility threshold (all / moderate+ / rare only / off).
  void setVisibilityThreshold(VisibilityThreshold threshold) {
    _log.fine('Visibility threshold changed to ${threshold.displayName}');
    emit(state.copyWith(visibilityThreshold: threshold));
  }
}
