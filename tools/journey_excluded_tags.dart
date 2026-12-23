// ignore_for_file: prefer-match-file-name

// Prints the test tags a journey run excludes on a target, one line per
// capability as `<tag> <capability> <reason>`. The reason is `lacks` when
// the controller does not have the capability, and `parity-gap` when it
// does and Rove's backend for it does not (§spec:backend-agnostic-journeys). A sim's CI job reads it, so the
// targets' declarations in test/journeys/journey_capabilities.dart are
// the one list.
//
// Run: dart tools/journey_excluded_tags.dart <target>
// (`dart run` would build the native assets first.)

import 'dart:io';

import '../test/journeys/journey_capabilities.dart';

void main(List<String> arguments) {
  final labels = [for (final kind in JourneyTargetKind.values) kind.label];
  final kind = JourneyTargetKind.values
      .where((kind) => arguments.length == 1 && kind.label == arguments.single)
      .firstOrNull;
  if (kind == null) {
    stderr.writeln('usage: journey_excluded_tags.dart <${labels.join('|')}>');
    exitCode = 64;
    return;
  }
  for (final capability in kind.lacks) {
    stdout.writeln('${capability.tag} ${capability.name} lacks');
  }
  for (final capability in kind.parityGaps) {
    stdout.writeln('${capability.tag} ${capability.name} parity-gap');
  }
}
