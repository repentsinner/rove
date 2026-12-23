import 'dart:async';

import 'package:bloc/bloc.dart';

/// The owner's state changes, each with the state it replaced
/// (§spec:derived-state).
///
/// A consumer that acts on an edge of another component's fact, such as a
/// run letting go of the link, reads the edge from the pair instead of
/// keeping the owner's previous state itself. The pair is taken from the
/// owner when the consumer subscribes, as a bloc listener takes it, so a
/// consumer composed after the owner's last change still reads the state
/// that change left. Each pair is delivered as the owner's state is, with no
/// later turn of its own, so it keeps its order against the consumer's other
/// subscriptions.
extension StateChanges<S> on BlocBase<S> {
  /// Each state the owner emits after the subscription, paired with the
  /// state it replaced.
  Stream<Change<S>> get changes => Stream.multi((controller) {
    var current = state;
    final subscription = stream.listen(
      (next) {
        final change = Change(currentState: current, nextState: next);
        current = next;
        controller.addSync(change);
      },
      onError: controller.addErrorSync,
      onDone: controller.closeSync,
    );
    controller
      ..onPause = subscription.pause
      ..onResume = subscription.resume
      ..onCancel = subscription.cancel;
  });
}
