import 'package:flutter_test/flutter_test.dart';

import '../hardware/controller_test_fixture.dart' show grblHalIsSim;
import '../hardware/linuxcnc_sim_fixture.dart' show linuxCncIsMachine;
import 'grblhal_target.dart';
import 'journey_capabilities.dart';
import 'journey_target.dart';
import 'linuxcnc_target.dart';

/// The targets a journey is declared for, each built anew for a test.
/// A target's journeys carry its kind's tag, and a CI job runs one target
/// by selecting the tag. The address keys say whether a backend's target
/// is its sim or a machine (§spec:hardware-testing).
final Map<JourneyTargetKind, JourneyTarget Function()> journeyTargets = {
  (linuxCncIsMachine
          ? JourneyTargetKind.linuxCncMachine
          : JourneyTargetKind.linuxCncSim):
      LinuxCncTarget.new,
  (grblHalIsSim
          ? JourneyTargetKind.grblHalSim
          : JourneyTargetKind.grblHalMachine):
      GrblHalTarget.new,
};

/// Declares [body] once for every target (§spec:backend-agnostic-journeys).
///
/// A journey that [needs] a capability carries the capability's tag, so a
/// job against a target without it excludes the journey by name. A journey
/// that reaches a target lacking the capability fails there, as does one
/// whose target has no address: a run that finds no controller is not a
/// pass (§spec:simulator-journeys).
///
/// [targetTags] adds tags to one target's variant alone: the tag of a
/// defect that target has, which its job excludes and no other does.
void journey(
  String description,
  Future<void> Function(JourneyTarget target) body, {
  Set<JourneyCapability> needs = const {},
  Map<JourneyTargetKind, List<String>> targetTags = const {},
}) {
  for (final MapEntry(key: kind, value: create) in journeyTargets.entries) {
    test(
      '$description (${kind.label})',
      () async {
        final missing = needs.difference(kind.capabilities);
        if (missing.isNotEmpty) {
          fail(
            '${kind.label} does not declare '
            '${missing.map((capability) => capability.name).join(', ')}. '
            'Exclude ${missing.map((capability) => capability.tag).join(',')} '
            'from its run.',
          );
        }
        final gaps = needs.intersection(kind.parityGaps);
        if (gaps.isNotEmpty) {
          fail(
            '${gaps.map((capability) => capability.name).join(', ')} is a '
            "parity gap of Rove's backend on ${kind.label}. Exclude "
            '${gaps.map((capability) => capability.tag).join(',')} from its '
            'run until the gap is closed.',
          );
        }
        final target = create();
        if (target.address.isEmpty) {
          fail('No address is set for ${kind.label}.');
        }
        await body(target);
      },
      tags: [
        kind.tag,
        for (final capability in needs) capability.tag,
        ...?targetTags[kind],
      ],
    );
  }
}
