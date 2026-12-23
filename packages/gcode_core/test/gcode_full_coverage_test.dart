import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

/// Tests for the full grblHAL G-code coverage added to the parser and
/// both inlay hint formatters.
void main() {
  group('Parser: new G-code types', () {
    test('G4 dwell', () {
      final cmd = GCodeCommand.parse('G4 P3.0', 1);
      expect(cmd.commandType, GCodeCommandType.dwell);
      expect(cmd.getParameter('P'), 3.0);
    });

    test('G5 cubic spline', () {
      final cmd = GCodeCommand.parse('G5 X10 Y10 I5 J0', 1);
      expect(cmd.commandType, GCodeCommandType.cubicSpline);
    });

    test('G5.1 quadratic spline', () {
      final cmd = GCodeCommand.parse('G5.1 X10 Y10 I5 J0', 1);
      expect(cmd.commandType, GCodeCommandType.quadraticSpline);
    });

    test('G7 lathe diameter', () {
      final cmd = GCodeCommand.parse('G7', 1);
      expect(cmd.commandType, GCodeCommandType.latheDiameter);
    });

    test('G8 lathe radius', () {
      final cmd = GCodeCommand.parse('G8', 1);
      expect(cmd.commandType, GCodeCommandType.latheRadius);
    });

    test('G10 coordinate system data', () {
      final cmd = GCodeCommand.parse('G10 L2 P1 X0 Y0', 1);
      expect(cmd.commandType, GCodeCommandType.coordinateSystemData);
      expect(cmd.getParameter('L'), 2.0);
      expect(cmd.getParameter('P'), 1.0);
    });

    test('G28.1 store home', () {
      final cmd = GCodeCommand.parse('G28.1', 1);
      expect(cmd.commandType, GCodeCommandType.storeHome);
    });

    test('G28 still parses as homeReturn', () {
      final cmd = GCodeCommand.parse('G28', 1);
      expect(cmd.commandType, GCodeCommandType.homeReturn);
    });

    test('G30.1 store home 2', () {
      final cmd = GCodeCommand.parse('G30.1', 1);
      expect(cmd.commandType, GCodeCommandType.storeHome2);
    });

    test('G33 threading', () {
      final cmd = GCodeCommand.parse('G33 Z-20 K2.0', 1);
      expect(cmd.commandType, GCodeCommandType.threading);
    });

    test('G38.2 probe toward', () {
      final cmd = GCodeCommand.parse('G38.2 Z-10 F50', 1);
      expect(cmd.commandType, GCodeCommandType.probeToward);
    });

    test('G38.3 probe toward no error', () {
      final cmd = GCodeCommand.parse('G38.3 Z-10 F50', 1);
      expect(cmd.commandType, GCodeCommandType.probeTowardNoError);
    });

    test('G38.4 probe away', () {
      final cmd = GCodeCommand.parse('G38.4 Z10 F50', 1);
      expect(cmd.commandType, GCodeCommandType.probeAway);
    });

    test('G38.5 probe away no error', () {
      final cmd = GCodeCommand.parse('G38.5 Z10 F50', 1);
      expect(cmd.commandType, GCodeCommandType.probeAwayNoError);
    });

    test('G40 cutter comp off', () {
      final cmd = GCodeCommand.parse('G40', 1);
      expect(cmd.commandType, GCodeCommandType.cutterCompOff);
    });

    test('G43 tool length offset', () {
      final cmd = GCodeCommand.parse('G43 H1', 1);
      expect(cmd.commandType, GCodeCommandType.toolLengthOffset);
    });

    test('G43.1 dynamic TLO', () {
      final cmd = GCodeCommand.parse('G43.1', 1);
      expect(cmd.commandType, GCodeCommandType.dynamicToolLengthOffset);
    });

    test('G43.2 additional TLO', () {
      final cmd = GCodeCommand.parse('G43.2 H2', 1);
      expect(cmd.commandType, GCodeCommandType.additionalToolLengthOffset);
    });

    test('G49 cancel TLO', () {
      final cmd = GCodeCommand.parse('G49', 1);
      expect(cmd.commandType, GCodeCommandType.cancelToolLengthOffset);
    });

    test('G50 scaling cancel', () {
      final cmd = GCodeCommand.parse('G50', 1);
      expect(cmd.commandType, GCodeCommandType.scalingCancel);
    });

    test('G51 scaling', () {
      final cmd = GCodeCommand.parse('G51 X0.5 Y0.5', 1);
      expect(cmd.commandType, GCodeCommandType.scaling);
    });

    test('G54 work coordinate system', () {
      final cmd = GCodeCommand.parse('G54', 1);
      expect(cmd.commandType, GCodeCommandType.workCoordinateSystem);
    });

    test('G55 work coordinate system', () {
      final cmd = GCodeCommand.parse('G55', 1);
      expect(cmd.commandType, GCodeCommandType.workCoordinateSystem);
    });

    test('G59 work coordinate system', () {
      final cmd = GCodeCommand.parse('G59', 1);
      expect(cmd.commandType, GCodeCommandType.workCoordinateSystem);
    });

    test('G59.1 extended work coordinate system', () {
      final cmd = GCodeCommand.parse('G59.1', 1);
      expect(cmd.commandType, GCodeCommandType.workCoordinateSystem);
    });

    test('G59.2 extended work coordinate system', () {
      final cmd = GCodeCommand.parse('G59.2', 1);
      expect(cmd.commandType, GCodeCommandType.workCoordinateSystem);
    });

    test('G59.3 extended work coordinate system', () {
      final cmd = GCodeCommand.parse('G59.3', 1);
      expect(cmd.commandType, GCodeCommandType.workCoordinateSystem);
    });

    test('G61 exact path mode', () {
      final cmd = GCodeCommand.parse('G61', 1);
      expect(cmd.commandType, GCodeCommandType.exactPathMode);
    });

    test('G73 high-speed peck drilling', () {
      final cmd = GCodeCommand.parse('G73 Z-10 R1 Q2 F100', 1);
      expect(cmd.commandType, GCodeCommandType.highSpeedPeckDrilling);
    });

    test('G76 threading cycle', () {
      final cmd = GCodeCommand.parse('G76 P1 Z-20 I0 J0', 1);
      expect(cmd.commandType, GCodeCommandType.threadingCycle);
    });

    test('G80 cancel canned cycle', () {
      final cmd = GCodeCommand.parse('G80', 1);
      expect(cmd.commandType, GCodeCommandType.cancelCannedCycle);
    });

    test('G81 drilling', () {
      final cmd = GCodeCommand.parse('G81 Z-10 R1 F100', 1);
      expect(cmd.commandType, GCodeCommandType.drilling);
    });

    test('G82 drilling with dwell', () {
      final cmd = GCodeCommand.parse('G82 Z-10 R1 P0.5 F100', 1);
      expect(cmd.commandType, GCodeCommandType.drillingWithDwell);
    });

    test('G83 peck drilling', () {
      final cmd = GCodeCommand.parse('G83 Z-10 R1 Q2 F100', 1);
      expect(cmd.commandType, GCodeCommandType.peckDrilling);
    });

    test('G85 boring', () {
      final cmd = GCodeCommand.parse('G85 Z-10 R1 F100', 1);
      expect(cmd.commandType, GCodeCommandType.boring);
    });

    test('G86 boring spindle stop', () {
      final cmd = GCodeCommand.parse('G86 Z-10 R1 F100', 1);
      expect(cmd.commandType, GCodeCommandType.boringSpindleStop);
    });

    test('G89 boring with dwell', () {
      final cmd = GCodeCommand.parse('G89 Z-10 R1 P0.5 F100', 1);
      expect(cmd.commandType, GCodeCommandType.boringWithDwell);
    });

    test('G91.1 arc incremental mode', () {
      final cmd = GCodeCommand.parse('G91.1', 1);
      expect(cmd.commandType, GCodeCommandType.arcIncrementalMode);
    });

    test('G91 still parses as incrementalDistance', () {
      final cmd = GCodeCommand.parse('G91', 1);
      expect(cmd.commandType, GCodeCommandType.incrementalDistance);
    });

    test('G92 coordinate offset', () {
      final cmd = GCodeCommand.parse('G92 X0 Y0 Z0', 1);
      expect(cmd.commandType, GCodeCommandType.coordinateOffset);
    });

    test('G92.1 clear coordinate offset', () {
      final cmd = GCodeCommand.parse('G92.1', 1);
      expect(cmd.commandType, GCodeCommandType.clearCoordinateOffset);
    });

    test('G95 feed per revolution', () {
      final cmd = GCodeCommand.parse('G95', 1);
      expect(cmd.commandType, GCodeCommandType.feedPerRevolution);
    });

    test('G96 constant surface speed', () {
      final cmd = GCodeCommand.parse('G96', 1);
      expect(cmd.commandType, GCodeCommandType.constantSurfaceSpeed);
    });

    test('G97 RPM mode', () {
      final cmd = GCodeCommand.parse('G97', 1);
      expect(cmd.commandType, GCodeCommandType.rpmMode);
    });

    test('G98 canned return initial', () {
      final cmd = GCodeCommand.parse('G98', 1);
      expect(cmd.commandType, GCodeCommandType.cannedReturnInitial);
    });

    test('G99 canned return R', () {
      final cmd = GCodeCommand.parse('G99', 1);
      expect(cmd.commandType, GCodeCommandType.cannedReturnR);
    });

    test('displayName exists for all types', () {
      for (final type in GCodeCommandType.values) {
        expect(type.displayName, isNotEmpty);
      }
    });

    test('familiarityTier exists for all executable types', () {
      for (final type in GCodeCommandType.values) {
        if (type == GCodeCommandType.comment ||
            type == GCodeCommandType.empty) {
          expect(type.familiarityTier, isNull);
        } else {
          expect(type.familiarityTier, isNotNull);
        }
      }
    });
  });

  group('PseudocodeAnnotationFormatter: new G-codes', () {
    const formatter = PseudocodeAnnotationFormatter();

    test('G4 dwell', () {
      final cmd = GCodeCommand.parse('G4 P3.0', 1);
      expect(formatter.format(cmd), 'dwell(P=3)');
    });

    test('G4 dwell fractional', () {
      final cmd = GCodeCommand.parse('G4 P0.5', 1);
      expect(formatter.format(cmd), 'dwell(P=0.5)');
    });

    test('G10 L2 set WCS offset', () {
      final cmd = GCodeCommand.parse('G10 L2 P1 X0 Y0', 1);
      expect(formatter.format(cmd), 'set_wcs_offset(L=2, P=1, X=0, Y=0)');
    });

    test('G10 L20 redefine WCS offset', () {
      final cmd = GCodeCommand.parse('G10 L20 P1 X0 Y0', 1);
      expect(formatter.format(cmd), 'redefine_wcs_offset(L=20, P=1, X=0, Y=0)');
    });

    test('G10 L1 set tool table', () {
      final cmd = GCodeCommand.parse('G10 L1 P1 R5 Z10', 1);
      expect(formatter.format(cmd), 'set_tool_table(L=1, P=1, Z=10, R=5)');
    });

    test('G28.1 store home', () {
      final cmd = GCodeCommand.parse('G28.1', 1);
      expect(formatter.format(cmd), 'store_home');
    });

    test('G30.1 store home 2', () {
      final cmd = GCodeCommand.parse('G30.1', 1);
      expect(formatter.format(cmd), 'store_home2');
    });

    test('G38.2 probe toward', () {
      final cmd = GCodeCommand.parse('G38.2 Z-10 F50', 1);
      expect(formatter.format(cmd), 'probe_toward(Z=-10, F=50)');
    });

    test('G40 cutter comp off', () {
      final cmd = GCodeCommand.parse('G40', 1);
      expect(formatter.format(cmd), 'cutter_comp_off');
    });

    test('G43 TLO with H', () {
      final cmd = GCodeCommand.parse('G43 H1', 1);
      expect(formatter.format(cmd), 'tlo(H=1)');
    });

    test('G43.1 dynamic TLO', () {
      final cmd = GCodeCommand.parse('G43.1', 1);
      expect(formatter.format(cmd), 'tlo_dynamic');
    });

    test('G49 cancel TLO', () {
      final cmd = GCodeCommand.parse('G49', 1);
      expect(formatter.format(cmd), 'tlo_cancel');
    });

    test('G54 selects WCS 1', () {
      final cmd = GCodeCommand.parse('G54', 1);
      expect(formatter.format(cmd), 'select_wcs(1)');
    });

    test('G55 selects WCS 2', () {
      final cmd = GCodeCommand.parse('G55', 1);
      expect(formatter.format(cmd), 'select_wcs(2)');
    });

    test('G59 selects WCS 6', () {
      final cmd = GCodeCommand.parse('G59', 1);
      expect(formatter.format(cmd), 'select_wcs(6)');
    });

    test('G59.1 selects WCS 7', () {
      final cmd = GCodeCommand.parse('G59.1', 1);
      expect(formatter.format(cmd), 'select_wcs(7)');
    });

    test('G59.3 selects WCS 9', () {
      final cmd = GCodeCommand.parse('G59.3', 1);
      expect(formatter.format(cmd), 'select_wcs(9)');
    });

    test('G61 exact path', () {
      final cmd = GCodeCommand.parse('G61', 1);
      expect(formatter.format(cmd), 'exact_path');
    });

    test('G80 cancel canned cycle', () {
      final cmd = GCodeCommand.parse('G80', 1);
      expect(formatter.format(cmd), 'cancel_canned_cycle');
    });

    test('G81 drilling', () {
      final cmd = GCodeCommand.parse('G81 Z-10 R1 F100', 1);
      expect(formatter.format(cmd), 'drill(Z=-10, R=1, F=100)');
    });

    test('G83 peck drilling', () {
      final cmd = GCodeCommand.parse('G83 Z-10 R1 Q2 F100', 1);
      expect(formatter.format(cmd), 'peck_drill(Z=-10, R=1, Q=2, F=100)');
    });

    test('G91.1 arc incremental mode', () {
      final cmd = GCodeCommand.parse('G91.1', 1);
      expect(formatter.format(cmd), 'arc_ijk_incremental');
    });

    test('G92 coordinate offset', () {
      final cmd = GCodeCommand.parse('G92 X0 Y0 Z0', 1);
      expect(formatter.format(cmd), 'coord_offset(X=0, Y=0, Z=0)');
    });

    test('G92.1 clear coordinate offset', () {
      final cmd = GCodeCommand.parse('G92.1', 1);
      expect(formatter.format(cmd), 'coord_offset_clear');
    });

    test('G95 feed per rev', () {
      final cmd = GCodeCommand.parse('G95', 1);
      expect(formatter.format(cmd), 'feed_per_rev');
    });

    test('G96 CSS mode', () {
      final cmd = GCodeCommand.parse('G96', 1);
      expect(formatter.format(cmd), 'css_mode');
    });

    test('G97 RPM mode', () {
      final cmd = GCodeCommand.parse('G97', 1);
      expect(formatter.format(cmd), 'rpm_mode');
    });
  });

  group('NaturalLanguageAnnotationFormatter: new G-codes', () {
    const formatter = NaturalLanguageAnnotationFormatter();

    test('G4 dwell', () {
      final cmd = GCodeCommand.parse('G4 P3.0', 1);
      expect(formatter.format(cmd), 'dwell 3 seconds');
    });

    test('G4 dwell fractional', () {
      final cmd = GCodeCommand.parse('G4 P0.5', 1);
      expect(formatter.format(cmd), 'dwell 0.5 seconds');
    });

    test('G10 L2 set WCS offset', () {
      final cmd = GCodeCommand.parse('G10 L2 P1 X0 Y0', 1);
      expect(formatter.format(cmd), 'set work offset P=1 to X=0 Y=0');
    });

    test('G10 L20 redefine WCS offset', () {
      final cmd = GCodeCommand.parse('G10 L20 P1 X0 Y0', 1);
      expect(formatter.format(cmd), 'redefine work offset P=1 to X=0 Y=0');
    });

    test('G10 L1 set tool table', () {
      final cmd = GCodeCommand.parse('G10 L1 P1 Z10', 1);
      expect(formatter.format(cmd), 'set tool table entry P=1 to Z=10');
    });

    test('G28.1 store home', () {
      final cmd = GCodeCommand.parse('G28.1', 1);
      expect(formatter.format(cmd), 'store home position');
    });

    test('G30.1 store home 2', () {
      final cmd = GCodeCommand.parse('G30.1', 1);
      expect(formatter.format(cmd), 'store home position 2');
    });

    test('G38.2 probe toward', () {
      final cmd = GCodeCommand.parse('G38.2 Z-10 F50', 1);
      expect(formatter.format(cmd), 'probe toward workpiece to Z=-10 at F=50');
    });

    test('G38.3 probe toward no error', () {
      final cmd = GCodeCommand.parse('G38.3 Z-10 F50', 1);
      expect(
        formatter.format(cmd),
        'probe toward workpiece (no error) to Z=-10 at F=50',
      );
    });

    test('G38.4 probe away', () {
      final cmd = GCodeCommand.parse('G38.4 Z10 F50', 1);
      expect(
        formatter.format(cmd),
        'probe away from workpiece to Z=10 at F=50',
      );
    });

    test('G40 cutter comp off', () {
      final cmd = GCodeCommand.parse('G40', 1);
      expect(formatter.format(cmd), 'cancel cutter compensation');
    });

    test('G43 TLO with H', () {
      final cmd = GCodeCommand.parse('G43 H1', 1);
      expect(formatter.format(cmd), 'apply tool length offset H=1');
    });

    test('G43.1 dynamic TLO', () {
      final cmd = GCodeCommand.parse('G43.1', 1);
      expect(formatter.format(cmd), 'apply dynamic tool length offset');
    });

    test('G49 cancel TLO', () {
      final cmd = GCodeCommand.parse('G49', 1);
      expect(formatter.format(cmd), 'cancel tool length offset');
    });

    test('G54 selects WCS 1', () {
      final cmd = GCodeCommand.parse('G54', 1);
      expect(formatter.format(cmd), 'select work coordinate system 1');
    });

    test('G55 selects WCS 2', () {
      final cmd = GCodeCommand.parse('G55', 1);
      expect(formatter.format(cmd), 'select work coordinate system 2');
    });

    test('G59 selects WCS 6', () {
      final cmd = GCodeCommand.parse('G59', 1);
      expect(formatter.format(cmd), 'select work coordinate system 6');
    });

    test('G59.1 selects WCS 7', () {
      final cmd = GCodeCommand.parse('G59.1', 1);
      expect(formatter.format(cmd), 'select work coordinate system 7');
    });

    test('G59.3 selects WCS 9', () {
      final cmd = GCodeCommand.parse('G59.3', 1);
      expect(formatter.format(cmd), 'select work coordinate system 9');
    });

    test('G61 exact path', () {
      final cmd = GCodeCommand.parse('G61', 1);
      expect(formatter.format(cmd), 'set exact path mode');
    });

    test('G80 cancel canned cycle', () {
      final cmd = GCodeCommand.parse('G80', 1);
      expect(formatter.format(cmd), 'cancel canned cycle');
    });

    test('G81 drilling', () {
      final cmd = GCodeCommand.parse('G81 Z-10 R1 F100', 1);
      expect(formatter.format(cmd), 'drill at Z=-10');
    });

    test('G83 peck drilling', () {
      final cmd = GCodeCommand.parse('G83 Z-10 R1 Q2 F100', 1);
      expect(formatter.format(cmd), 'peck drill at Z=-10');
    });

    test('G91.1 arc incremental mode', () {
      final cmd = GCodeCommand.parse('G91.1', 1);
      expect(formatter.format(cmd), 'set arc IJK incremental mode');
    });

    test('G92 coordinate offset', () {
      final cmd = GCodeCommand.parse('G92 X0 Y0 Z0', 1);
      expect(
        formatter.format(cmd),
        'set coordinate system offset to X=0 Y=0 Z=0',
      );
    });

    test('G92.1 clear coordinate offset', () {
      final cmd = GCodeCommand.parse('G92.1', 1);
      expect(formatter.format(cmd), 'clear coordinate system offset');
    });

    test('G95 feed per rev', () {
      final cmd = GCodeCommand.parse('G95', 1);
      expect(formatter.format(cmd), 'set feed per revolution mode');
    });

    test('G96 CSS mode', () {
      final cmd = GCodeCommand.parse('G96', 1);
      expect(formatter.format(cmd), 'set constant surface speed mode');
    });

    test('G97 RPM mode', () {
      final cmd = GCodeCommand.parse('G97', 1);
      expect(formatter.format(cmd), 'set RPM mode');
    });

    test('G7 lathe diameter', () {
      final cmd = GCodeCommand.parse('G7', 1);
      expect(formatter.format(cmd), 'set lathe diameter mode');
    });

    test('G8 lathe radius', () {
      final cmd = GCodeCommand.parse('G8', 1);
      expect(formatter.format(cmd), 'set lathe radius mode');
    });

    test('G50 cancel scaling', () {
      final cmd = GCodeCommand.parse('G50', 1);
      expect(formatter.format(cmd), 'cancel scaling');
    });

    test('G51 scaling', () {
      final cmd = GCodeCommand.parse('G51', 1);
      expect(formatter.format(cmd), 'enable scaling');
    });

    test('G98 canned return initial', () {
      final cmd = GCodeCommand.parse('G98', 1);
      expect(formatter.format(cmd), 'canned cycle return to initial Z');
    });

    test('G99 canned return R', () {
      final cmd = GCodeCommand.parse('G99', 1);
      expect(formatter.format(cmd), 'canned cycle return to R');
    });
  });
}
