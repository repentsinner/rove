import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

const _flags = [false, true];
const _homedFacts = <bool?>[null, false, true];

void main() {
  /// @spec §spec:route-management — a route runs only while the controller
  /// reports the machine homed
  /// @spec §spec:state-management — one rule gates the control and the
  /// action
  group('RouteDrivePolicy.refuseDrive', () {
    test('lets a drive go only with no drive in progress, a jog available '
        'and the machine homed', () {
      for (final driving in _flags) {
        for (final jogAvailable in _flags) {
          for (final homed in _homedFacts) {
            final refusal = RouteDrivePolicy.refuseDrive(
              driving: driving,
              jogAvailable: jogAvailable,
              homed: homed,
            );
            expect(
              refusal == null,
              !driving && jogAvailable && homed == true,
              reason:
                  'driving=$driving jogAvailable=$jogAvailable '
                  'homed=$homed',
            );
          }
        }
      }
    });

    test('names the drive in progress first', () {
      expect(
        RouteDrivePolicy.refuseDrive(
          driving: true,
          jogAvailable: false,
          homed: false,
        ),
        RouteDriveRefusal.driving,
      );
    });

    test('names the jog rule before the homed fact', () {
      expect(
        RouteDrivePolicy.refuseDrive(
          driving: false,
          jogAvailable: false,
          homed: false,
        ),
        RouteDriveRefusal.jogUnavailable,
      );
    });

    test('names the homed fact while the controller has not reported it', () {
      for (final homed in const <bool?>[null, false]) {
        expect(
          RouteDrivePolicy.refuseDrive(
            driving: false,
            jogAvailable: true,
            homed: homed,
          ),
          RouteDriveRefusal.notHomed,
        );
      }
    });
  });
}
