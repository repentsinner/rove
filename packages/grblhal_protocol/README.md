# grblhal_protocol

Dart library for parsing and representing the grblHAL serial protocol.
Covers real-time status reports, configuration settings (`$` commands),
alarm/error codes, and machine state value objects.

## Features

- Real-time status report parsing (position, feed, speed, overrides)
- Configuration setting parsing (`$0`..`$999`)
- Alarm and error code enumerations with descriptions
- Machine configuration value object with typed accessors
- Device info and capability detection
- Zero Flutter dependencies -- pure Dart

## Usage

```dart
import 'package:grblhal_protocol/grblhal_protocol.dart';

// Parse a real-time status report
final report = GrblRealtimeReportParser.parse(
  '<Idle|MPos:0.000,0.000,0.000|FS:0,0>',
);
print(report.status); // MachineStatus.idle
print(report.machinePosition); // ParsedPosition(0.0, 0.0, 0.0)

// Parse configuration settings
final parser = GrblMessageParser();
final result = parser.parse('\$110=5000.000');
if (result is ConfigSettingResult) {
  print(result.setting.index);        // 110
  print(result.setting.numericValue);  // 5000.0
}

// Build a machine configuration
final config = MachineConfiguration(
  settings: {110: result.setting},
);
print(config.xMaxRate); // 5000.0
```

## License

[BSD 3-Clause](LICENSE)
