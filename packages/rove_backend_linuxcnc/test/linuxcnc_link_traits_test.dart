import 'package:rove_backend_linuxcnc/src/linuxcnc_link_traits.dart';
import 'package:test/test.dart';

void main() {
  /// @spec §spec:backend-seam — LinuxCNC's answers to the questions the
  /// shared repository asks about its link.
  group('LinuxCncLinkTraits', () {
    const traits = LinuxCncLinkTraits();

    test('carries any text, because a JSON frame holds it', () {
      expect(traits.canCarryText('feed?'), isTrue);
      expect(traits.canCarryText('a\x18b'), isTrue);
    });

    test(r'treats no line as a jog, a $J= line included', () {
      expect(traits.commandsJog(r'$J=G91 X1 F100'), isFalse);
      expect(traits.commandsJog('G0 X1'), isFalse);
    });

    /// @spec §spec:homing — the bridge answers after the snapshot that
    /// shows the outcome.
    test('reports the outcome of a home command before it answers', () {
      expect(traits.homedTrailsHomeAnswer, isFalse);
    });
  });
}
