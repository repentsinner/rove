// ignore_for_file: prefer-match-file-name

// DDD architectural boundary checker.
//
// Enforces unidirectional layer dependencies:
//   domain → (nothing in project)
//   application → domain only
//   ui → application, domain only (not infrastructure)
//
// Run: dart run tools/check_imports.dart

import 'dart:io';

/// Cross-cutting concerns allowed from any layer.
const allowedEverywhere = [
  'package:rove/infrastructure/services/logging_service.dart',
  'package:rove/infrastructure/di/injection.dart',
];

/// A rule that forbids imports matching [forbidden] patterns
/// in files under [sourceDir], unless they match [allowed].
class ImportRule {
  final String sourceDir;
  final List<String> forbidden;
  final String reason;

  const ImportRule({
    required this.sourceDir,
    required this.forbidden,
    required this.reason,
  });
}

const rules = [
  ImportRule(
    sourceDir: 'lib/domain',
    forbidden: [
      'package:rove/application/',
      'package:rove/infrastructure/',
      'package:rove/ui/',
      'package:rove/scene/',
      'package:rove/services/',
    ],
    reason: 'Domain layer must not depend on other project layers',
  ),
  ImportRule(
    sourceDir: 'lib/application',
    forbidden: ['package:rove/infrastructure/', 'package:rove/ui/'],
    reason: 'Application layer can only depend on domain',
  ),
  ImportRule(
    sourceDir: 'lib/ui',
    forbidden: ['package:rove/infrastructure/'],
    reason: 'UI layer must not depend on infrastructure directly',
  ),
];

final _importPattern = RegExp(r'''^\s*import\s+['"]([^'"]+)['"]\s*;''');

class Violation {
  final String file;
  final int line;
  final String import;
  final String reason;

  const Violation({
    required this.file,
    required this.line,
    required this.import,
    required this.reason,
  });

  @override
  String toString() => '$file:$line — $import\n  ($reason)';
}

List<Violation> checkFile(File file, ImportRule rule) {
  final violations = <Violation>[];
  final lines = file.readAsLinesSync();

  for (var i = 0; i < lines.length; i++) {
    final match = _importPattern.firstMatch(lines[i]);
    if (match == null) continue;

    final importUri = match.group(1)!;
    if (allowedEverywhere.contains(importUri)) continue;
    for (final forbidden in rule.forbidden) {
      if (importUri.startsWith(forbidden)) {
        violations.add(
          Violation(
            file: file.path,
            line: i + 1,
            import: importUri,
            reason: rule.reason,
          ),
        );
      }
    }
  }

  return violations;
}

void main() {
  final allViolations = <Violation>[];

  for (final rule in rules) {
    final dir = Directory(rule.sourceDir);
    if (!dir.existsSync()) continue;

    final dartFiles = dir
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'));

    for (final file in dartFiles) {
      allViolations.addAll(checkFile(file, rule));
    }
  }

  if (allViolations.isEmpty) {
    stdout.writeln('No architectural boundary violations found.');
    exit(0);
  }

  stderr.writeln(
    '${allViolations.length} architectural boundary violation(s) found:\n',
  );
  for (final v in allViolations) {
    stderr.writeln('  $v\n');
  }
  exit(1);
}
