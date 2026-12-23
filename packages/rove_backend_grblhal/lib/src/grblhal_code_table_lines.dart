import 'package:cnc_machine_domain/cnc_machine_domain.dart';

final RegExp _alarmCodeLine = RegExp(r'^\[ALARMCODE:(\d+)\|\|(.+)\]$');
final RegExp _errorCodeLine = RegExp(r'^\[ERRORCODE:(\d+)\|\|(.+)\]$');

/// Parse one line of grblHAL's alarm code table: `[ALARMCODE:N||text]`.
///
/// Returns null for any other line. [now] stamps the entry.
MachineAlarm? parseGrblAlarmCodeLine(String line, {required DateTime now}) {
  final entry = _codeAndDescription(_alarmCodeLine, line);
  if (entry == null) return null;
  return MachineAlarm(
    code: entry.code,
    description: entry.description,
    detectedAt: now,
  );
}

/// Parse one line of grblHAL's error code table: `[ERRORCODE:N||text]`.
///
/// Returns null for any other line. [now] stamps the entry.
MachineError? parseGrblErrorCodeLine(String line, {required DateTime now}) {
  final entry = _codeAndDescription(_errorCodeLine, line);
  if (entry == null) return null;
  return MachineError(
    code: entry.code,
    description: entry.description,
    detectedAt: now,
  );
}

({int code, String description})? _codeAndDescription(
  RegExp pattern,
  String line,
) {
  final match = pattern.firstMatch(line);
  if (match == null) return null;
  final code = int.tryParse(match.group(1) ?? '');
  final description = match.group(2);
  if (code == null || description == null) return null;
  return (code: code, description: description);
}
