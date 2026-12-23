import 'package:cnc_machine_domain/cnc_machine_domain.dart';

import 'link_session_holder.dart';

/// Gives [HalIntrospectionService] calls to the connected link's session
/// (§spec:live-introspection, §road:grblhal-pin-fill).
///
/// The cubit that holds this service outlives every link, so the service
/// asks for the session at each call and holds no copy of it
/// (§spec:derived-state). The cubit gates polling on [canEnumerate], a
/// service capability, so adding a backend is registering its driver,
/// never editing a backend enum in the cubit.
class SessionHalIntrospectionService implements HalIntrospectionService {
  final LinkSessionHolder _sessions;

  SessionHalIntrospectionService({required LinkSessionHolder sessions})
    : _sessions = sessions;

  HalIntrospectionService? get _active => _sessions.connected?.introspection;

  @override
  bool get canEnumerate => _active?.canEnumerate ?? false;

  @override
  Future<List<IntrospectionNode>> enumerate() async {
    final delegate = _active;
    if (delegate == null) {
      throw const HalIntrospectionException(
        'no introspection source for the current connection',
      );
    }
    return delegate.enumerate();
  }
}
