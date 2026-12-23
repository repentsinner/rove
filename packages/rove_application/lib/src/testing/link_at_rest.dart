import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/testing.dart';

export 'package:rove_domain/testing.dart' show FakeLinkMotionRecord;

/// Jog activity on a link at rest, with no jog claimed.
JogActivity noJogActivity() => JogActivity(FakeLinkMotionRecord());
