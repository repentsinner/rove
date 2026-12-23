import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// Parsed firmware identification from grblHAL protocol messages.
@immutable
class DeviceInfo extends Equatable {
  /// Firmware name (e.g., 'GrblHAL', 'Grbl').
  final String? firmware;

  /// Firmware version string.
  final String version;

  /// Board identifier from VER response, if present.
  final String? board;

  const DeviceInfo({this.firmware, required this.version, this.board});

  /// Human-readable display string.
  String get displayString {
    if (firmware != null) return '$firmware $version';
    if (board != null) return '$version ($board)';
    return version;
  }

  @override
  List<Object?> get props => [firmware, version, board];
}

/// Parses device identification from grblHAL protocol messages.
class DeviceInfoParser {
  static final _grblHalBannerRe = RegExp(
    r'GrblHAL\s+(\d+\.\d+[a-z]?)',
    caseSensitive: false,
  );

  static final _grblBannerRe = RegExp(
    r'Grbl\s+(\d+\.\d+[a-z]?)',
    caseSensitive: false,
  );

  static final _verRe = RegExp(r'^\[VER:([^:\]]+)(?::([^\]]+))?\]$');

  /// Try to parse device info from a protocol message.
  /// Returns null if the message doesn't contain device identification.
  static DeviceInfo? tryParse(String message) {
    // VER build info takes priority — most detailed
    final verMatch = _verRe.firstMatch(message);
    if (verMatch != null) {
      return DeviceInfo(version: verMatch.group(1)!, board: verMatch.group(2));
    }

    // GrblHAL welcome banner (check before Grbl since GrblHAL contains 'Grbl')
    final grblHalMatch = _grblHalBannerRe.firstMatch(message);
    if (grblHalMatch != null) {
      return DeviceInfo(firmware: 'GrblHAL', version: grblHalMatch.group(1)!);
    }

    // Standard Grbl welcome banner
    final grblMatch = _grblBannerRe.firstMatch(message);
    if (grblMatch != null) {
      return DeviceInfo(firmware: 'Grbl', version: grblMatch.group(1)!);
    }

    return null;
  }
}
