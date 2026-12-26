import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

void main() {
  test('a transport exception names its cause only when it has one', () {
    expect(
      const TransportException('port closed').toString(),
      'TransportException: port closed',
    );
    expect(
      const TransportException('port closed', 'EOF').toString(),
      'TransportException: port closed (caused by: EOF)',
    );
  });

  test('a protocol exception names its cause only when it has one', () {
    expect(
      const ProtocolException('bad frame').toString(),
      'ProtocolException: bad frame',
    );
    expect(
      const ProtocolException('bad frame', 'EOF').toString(),
      'ProtocolException: bad frame (caused by: EOF)',
    );
  });
}
