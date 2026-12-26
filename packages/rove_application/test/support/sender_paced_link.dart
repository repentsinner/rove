import 'package:mocktail/mocktail.dart';
import 'package:rove_domain/rove_domain.dart';

/// An open link whose controller is fed its program line by line, for a
/// test that needs only to know which backend answers.
class SenderPacedLink extends Mock implements CommunicationRepository {
  @override
  Future<ControllerBackend?> getConnectionBackend() async =>
      ControllerBackend.grblHal;
}
