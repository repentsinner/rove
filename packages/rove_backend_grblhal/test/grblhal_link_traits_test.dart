import 'package:rove_backend_grblhal/src/grblhal_link_traits.dart';
import 'package:test/test.dart';

void main() {
  /// @spec §spec:backend-seam — grblHAL's answers to the questions the
  /// shared repository asks about its link.
  group('GrblLinkTraits', () {
    const traits = GrblLinkTraits();

    test('refuses text holding a real-time character', () {
      expect(traits.canCarryText('feed?'), isFalse);
      expect(traits.canCarryText('a\x18b'), isFalse);
    });

    test('carries printable text', () {
      expect(traits.canCarryText('G0 X10'), isTrue);
    });

    test(r'treats a $J= line as a jog, in any case and after indent', () {
      expect(traits.commandsJog(r'$J=G91 X1 F100'), isTrue);
      expect(traits.commandsJog(r'  $j=G91 X1 F100'), isTrue);
    });

    test('treats any other line as no jog', () {
      expect(traits.commandsJog('G0 X1'), isFalse);
      expect(traits.commandsJog(r'$H'), isFalse);
    });

    /// @spec §spec:homing — grblHAL answers `$H` when the cycle ends and
    /// writes the homed flag in a later report.
    test('can report the machine homed after it answers a home command', () {
      expect(traits.homedTrailsHomeAnswer, isTrue);
    });
  });
}
