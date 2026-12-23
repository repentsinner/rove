import 'package:cnc_machine_domain/cnc_machine_domain.dart';

import '../services/program_runner.dart';

/// Reports of a machine in order, for a test of a [ProgramRunner].
extension ObserveActivity on ProgramRunner {
  /// Reports [activity] from a machine with nothing wrong.
  void observeActivity(ActivityState activity) =>
      observeMachine(safety: const SafetyOk(), activity: activity);
}
