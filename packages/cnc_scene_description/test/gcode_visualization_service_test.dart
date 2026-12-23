import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

void main() {
  /// @spec §spec:visualization-package-structure — Intra-segment cursor interpolation
  group('GCodeVisualizationService.generateToolpathLines', () {
    group('intra-segment progress encoding', () {
      test(
        'linear segments get distinct cumulativeTimeStart and cumulativeTime',
        () {
          // 3 motion commands: initial position + 2 linear moves
          final path = GCodePath(
            motionCommands: [
              GCodeParserCommand(
                type: .linearMove,
                position: vm.Vector3(0, 0, 0),
                feedRate: 1000,
                lineNumber: 0,
              ),
              GCodeParserCommand(
                type: .linearMove,
                position: vm.Vector3(10, 0, 0),
                feedRate: 1000,
                lineNumber: 1,
              ),
              GCodeParserCommand(
                type: .linearMove,
                position: vm.Vector3(20, 0, 0),
                feedRate: 1000,
                lineNumber: 2,
              ),
            ],
            bounds: BoundingBox(
              minBounds: vm.Vector3(0, 0, 0),
              maxBounds: vm.Vector3(20, 0, 0),
            ),
            totalOperations: 3,
          );

          final objects = GCodeVisualizationService.generateToolpathLines(path);

          // Segments start from command index 1 (first move from prev position)
          // With 3 total motion commands:
          // Segment 0 (cmd 1): startProgress = 1/3, endProgress = 2/3
          // Segment 1 (cmd 2): startProgress = 2/3, endProgress = 3/3
          expect(objects, hasLength(2));

          final seg0 = objects[0];
          expect(seg0.seg.progressStart, isNotNull);
          expect(
            seg0.seg.progressStart,
            closeTo(1 / 3, 0.001),
            reason: 'segment 0 start progress = cmdIdx / total',
          );
          expect(
            seg0.seg.progressEnd,
            closeTo(2 / 3, 0.001),
            reason: 'segment 0 end progress = (cmdIdx + 1) / total',
          );

          final seg1 = objects[1];
          expect(seg1.seg.progressStart, isNotNull);
          expect(
            seg1.seg.progressStart,
            closeTo(2 / 3, 0.001),
            reason: 'segment 1 start progress = cmdIdx / total',
          );
          expect(
            seg1.seg.progressEnd,
            closeTo(1.0, 0.001),
            reason: 'segment 1 end progress = (cmdIdx + 1) / total',
          );
        },
      );

      test(
        'rapid segments get distinct cumulativeTimeStart and cumulativeTime',
        () {
          final path = GCodePath(
            motionCommands: [
              GCodeParserCommand(
                type: .rapidMove,
                position: vm.Vector3(0, 0, 0),
                lineNumber: 0,
              ),
              GCodeParserCommand(
                type: .rapidMove,
                position: vm.Vector3(50, 0, 0),
                lineNumber: 1,
              ),
            ],
            bounds: BoundingBox(
              minBounds: vm.Vector3(0, 0, 0),
              maxBounds: vm.Vector3(50, 0, 0),
            ),
            totalOperations: 2,
          );

          final objects = GCodeVisualizationService.generateToolpathLines(path);

          expect(objects, hasLength(1));
          final seg = objects[0];
          expect(seg.seg.progressStart, isNotNull);
          expect(
            seg.seg.progressStart,
            closeTo(0.5, 0.001),
            reason: 'rapid start progress = cmdIdx / total',
          );
          expect(
            seg.seg.progressEnd,
            closeTo(1.0, 0.001),
            reason: 'rapid end progress = (cmdIdx + 1) / total',
          );
        },
      );

      test(
        'arc sub-segments get identical start and end progress (atomic)',
        () {
          // Arc: both cumulativeTimeStart and cumulativeTime = end progress
          final path = GCodePath(
            motionCommands: [
              GCodeParserCommand(
                type: .linearMove,
                position: vm.Vector3(0, 0, 0),
                feedRate: 1000,
                lineNumber: 0,
              ),
              GCodeParserCommand(
                type: .clockwiseArc,
                position: vm.Vector3(10, 0, 0),
                center: vm.Vector3(5, 0, 0),
                feedRate: 500,
                lineNumber: 1,
              ),
            ],
            bounds: BoundingBox(
              minBounds: vm.Vector3(0, 0, 0),
              maxBounds: vm.Vector3(10, 0, 0),
            ),
            totalOperations: 2,
          );

          final objects = GCodeVisualizationService.generateToolpathLines(path);

          // Arc tessellates into multiple sub-segments
          expect(objects, isNotEmpty);

          for (final obj in objects) {
            expect(
              obj.seg.progressStart,
              equals(obj.seg.progressEnd),
              reason: 'arc sub-segments have identical start/end (atomic)',
            );
          }
        },
      );

      test('segment start progress equals previous segment end progress', () {
        // 4 linear moves → 3 segments with continuous progress
        final path = GCodePath(
          motionCommands: [
            GCodeParserCommand(
              type: .linearMove,
              position: vm.Vector3(0, 0, 0),
              feedRate: 1000,
              lineNumber: 0,
            ),
            GCodeParserCommand(
              type: .linearMove,
              position: vm.Vector3(10, 0, 0),
              feedRate: 1000,
              lineNumber: 1,
            ),
            GCodeParserCommand(
              type: .linearMove,
              position: vm.Vector3(20, 0, 0),
              feedRate: 1000,
              lineNumber: 2,
            ),
            GCodeParserCommand(
              type: .linearMove,
              position: vm.Vector3(30, 0, 0),
              feedRate: 1000,
              lineNumber: 3,
            ),
          ],
          bounds: BoundingBox(
            minBounds: vm.Vector3(0, 0, 0),
            maxBounds: vm.Vector3(30, 0, 0),
          ),
          totalOperations: 4,
        );

        final objects = GCodeVisualizationService.generateToolpathLines(path);

        expect(objects, hasLength(3));

        // Each segment's start should equal the previous segment's end
        for (int i = 1; i < objects.length; i++) {
          expect(
            objects[i].seg.progressStart,
            closeTo(objects[i - 1].seg.progressEnd, 0.001),
            reason: 'segment $i start == segment ${i - 1} end (continuous)',
          );
        }
      });
    });

    /// @spec §spec:work-envelope-protection — per-segment violation tinting
    group('envelope violation tinting', () {
      test(
        'segments with commandIndex in violatingMotionIndices are marked',
        () {
          // 3 motion commands: initial position + 2 linear moves
          final path = GCodePath(
            motionCommands: [
              GCodeParserCommand(
                type: .linearMove,
                position: vm.Vector3(0, 0, 0),
                feedRate: 1000,
                lineNumber: 0,
              ),
              GCodeParserCommand(
                type: .linearMove,
                position: vm.Vector3(10, 0, 0),
                feedRate: 1000,
                lineNumber: 1,
              ),
              GCodeParserCommand(
                type: .linearMove,
                position: vm.Vector3(20, 0, 0),
                feedRate: 1000,
                lineNumber: 2,
              ),
            ],
            bounds: BoundingBox(
              minBounds: vm.Vector3(0, 0, 0),
              maxBounds: vm.Vector3(20, 0, 0),
            ),
            totalOperations: 3,
          );

          // Mark motion command index 2 (the second segment) as violating.
          final objects = GCodeVisualizationService.generateToolpathLines(
            path,
            violatingMotionIndices: {2},
          );

          // 2 segments: commandIndex 1 and commandIndex 2
          expect(objects, hasLength(2));
          expect(objects[0].seg.isViolation, isFalse, reason: 'cmd 1 is clean');
          expect(
            objects[1].seg.isViolation,
            isTrue,
            reason: 'cmd 2 is violation',
          );
        },
      );

      test('no violations when set is empty', () {
        final path = GCodePath(
          motionCommands: [
            GCodeParserCommand(
              type: .linearMove,
              position: vm.Vector3(0, 0, 0),
              feedRate: 1000,
              lineNumber: 0,
            ),
            GCodeParserCommand(
              type: .linearMove,
              position: vm.Vector3(10, 0, 0),
              feedRate: 1000,
              lineNumber: 1,
            ),
          ],
          bounds: BoundingBox(
            minBounds: vm.Vector3(0, 0, 0),
            maxBounds: vm.Vector3(10, 0, 0),
          ),
          totalOperations: 2,
        );

        final objects = GCodeVisualizationService.generateToolpathLines(path);
        expect(objects.every((o) => !o.seg.isViolation), isTrue);
      });

      test('arc sub-segments inherit violation from parent command', () {
        final path = GCodePath(
          motionCommands: [
            GCodeParserCommand(
              type: .linearMove,
              position: vm.Vector3(0, 0, 0),
              feedRate: 1000,
              lineNumber: 0,
            ),
            GCodeParserCommand(
              type: .clockwiseArc,
              position: vm.Vector3(10, 0, 0),
              center: vm.Vector3(5, 0, 0),
              feedRate: 500,
              lineNumber: 1,
            ),
          ],
          bounds: BoundingBox(
            minBounds: vm.Vector3(0, 0, 0),
            maxBounds: vm.Vector3(10, 0, 0),
          ),
          totalOperations: 2,
        );

        final objects = GCodeVisualizationService.generateToolpathLines(
          path,
          violatingMotionIndices: {1},
        );

        // Arc tessellates into multiple sub-segments — all are violations
        final arcObjects = objects;
        expect(arcObjects, isNotEmpty);
        for (final obj in arcObjects) {
          expect(
            obj.seg.isViolation,
            isTrue,
            reason: 'arc sub-segment is violation',
          );
        }
      });
    });
  });

  /// @spec §spec:visualization-package-structure — Pre-resolved vertex colors
  group('GCodeVisualizationService pre-resolved colors', () {
    final style = ToolpathStyle(theme: _StubCncSceneTheme());

    /// A 0→10 X path whose first move runs at [firstFeedRate] and second at
    /// [secondFeedRate], both under [spindleMode] at [spindleSpeed].
    GCodePath twoSegmentPath({
      double firstFeedRate = 1000,
      double secondFeedRate = 500,
      SpindleMode spindleMode = .off,
      double spindleSpeed = 0,
    }) {
      return GCodePath(
        motionCommands: [
          GCodeParserCommand(
            type: .linearMove,
            position: vm.Vector3(0, 0, 0),
            feedRate: firstFeedRate,
            lineNumber: 0,
            spindleMode: spindleMode,
            spindleSpeed: spindleSpeed,
          ),
          GCodeParserCommand(
            type: .linearMove,
            position: vm.Vector3(10, 0, 0),
            feedRate: secondFeedRate,
            lineNumber: 1,
            spindleMode: spindleMode,
            spindleSpeed: spindleSpeed,
          ),
        ],
        bounds: BoundingBox(
          minBounds: vm.Vector3(0, 0, 0),
          maxBounds: vm.Vector3(10, 0, 0),
        ),
        totalOperations: 2,
      );
    }

    test('normal segments take their category color without encoding', () {
      // Theme set, but no violation, no through-cut, no feedrate/spindle
      // encoding: each segment carries its category's theme color, so a
      // batch mixing in violation colors keeps its other segments' color.
      final objects = GCodeVisualizationService.generateToolpathLines(
        twoSegmentPath(),
        style: style,
      );
      expect(objects, isNotEmpty);
      for (final obj in objects) {
        expect(obj.seg.color, const SceneColor(0, 1, 0, 1));
      }
    });

    test("each move is as wide as the theme's line style for its "
        'category', () {
      final path = GCodeParser().parseString(
        'G0 X0 Y0 Z0\nG0 X10\nG1 X20 F500\nG2 X30 Y0 I5 J0\nG3 X40 Y0 I5 J0',
      );

      final widths = {
        for (final line in GCodeVisualizationService.generateToolpathLines(
          path,
          style: style,
        ))
          line.seg.category: line.widthPixels,
      };

      expect(widths, {
        LineCategory.rapidMove: 2,
        LineCategory.linearMove: 3,
        LineCategory.clockwiseArc: 4,
        LineCategory.counterClockwiseArc: 4,
      });
    });

    test('each build takes the widths of the style it is given', () {
      final path = GCodeParser().parseString('G0 X0 Y0 Z0\nG1 X20 F500');
      double cuttingWidth(ToolpathStyle style) =>
          GCodeVisualizationService.generateToolpathLines(
            path,
            style: style,
          ).single.widthPixels;

      expect(cuttingWidth(style), 3);
      expect(cuttingWidth(ToolpathStyle(theme: _WideCncSceneTheme())), 9);
      expect(cuttingWidth(style), 3);
    });

    test('a build without a style ignores the style of the build '
        'before', () {
      final path = GCodeParser().parseString('G0 X0 Y0 Z0\nG1 X20 F500');
      GCodeVisualizationService.generateToolpathLines(
        path,
        style: ToolpathStyle(theme: _WideCncSceneTheme(), maxFeedRate: 2000),
      );

      final line = GCodeVisualizationService.generateToolpathLines(path).single;

      expect(line.widthPixels, CncLayoutConstants.defaultCuttingMoveThickness);
      expect(line.seg.color, isNull);
    });

    test('a frame line takes the colors and widths of its style', () {
      final path = GCodeParser().parseString('G0 X0 Y0 Z0\nG53 G1 X20 F500');

      final line = GCodeVisualizationService.generateFrameLines(path, [
        1,
      ], style: ToolpathStyle(theme: _WideCncSceneTheme())).single;

      expect(line.widthPixels, 9);
      expect(line.seg.color, const SceneColor(0, 1, 0, 1));
    });

    test('segments carry no color without a theme', () {
      final objects = GCodeVisualizationService.generateToolpathLines(
        twoSegmentPath(),
        violatingMotionIndices: {1},
      );

      expect(objects.map((o) => o.seg.color), everyElement(isNull));
    });

    test('violation segments get violation color', () {
      final objects = GCodeVisualizationService.generateToolpathLines(
        twoSegmentPath(),
        style: style,
        violatingMotionIndices: {1},
      );
      final violating = objects.where((o) => o.seg.isViolation);
      expect(violating, isNotEmpty);
      for (final obj in violating) {
        expect(obj.seg.color, isNotNull);
        // Stub returns (1, 0, 0, 1) for violation
        expect(obj.seg.color!.r, 1.0);
        expect(obj.seg.color!.g, 0.0);
      }
    });

    test('feedrate encoding produces non-null resolvedColor', () {
      final objects = GCodeVisualizationService.generateToolpathLines(
        twoSegmentPath(),
        style: ToolpathStyle(theme: style.theme, maxFeedRate: 2000),
      );
      // All toolpath segments should have resolved colors from feedrate
      for (final obj in objects) {
        expect(
          obj.seg.color,
          isNotNull,
          reason: 'feedrate encoding should set resolvedColor',
        );
      }
    });

    test('spindle encoding scales opacity by speed over the limit', () {
      GCodePath spindlePath(SpindleMode mode, double speed) => twoSegmentPath(
        firstFeedRate: 0,
        secondFeedRate: 0,
        spindleMode: mode,
        spindleSpeed: speed,
      );
      double alphaOf(GCodePath path) =>
          GCodeVisualizationService.generateToolpathLines(
            path,
            style: ToolpathStyle(theme: style.theme, maxSpindleSpeed: 24000),
          ).single.seg.color!.a;

      final full = alphaOf(spindlePath(.clockwise, 24000));
      final half = alphaOf(spindlePath(.clockwise, 12000));
      final off = alphaOf(spindlePath(.off, 0));

      expect(full, 1.0);
      expect(half, lessThan(full));
      expect(off, lessThan(half));
    });
  });

  /// @spec §spec:work-envelope-protection — the scene draws each move the
  /// envelope check reads, so a finding tints the segment it names.
  group('modal motion', () {
    test('each bare axis line draws its own segment', () {
      final path = GCodeParser().parseString('G1 X0 Y0 Z0 F500\nX60\nY60');

      final lines = GCodeVisualizationService.generateToolpathLines(
        path,
        violatingMotionIndices: {1},
      );

      expect(lines.map((l) => (l.start, l.end)), [
        (vm.Vector3(0, 0, 0), vm.Vector3(60, 0, 0)),
        (vm.Vector3(60, 0, 0), vm.Vector3(60, 60, 0)),
      ]);
      expect(lines.map((l) => l.seg.isViolation), [true, false]);
    });

    test('a segment with an end out of work coordinates is not drawn', () {
      final path = GCodeParser().parseString(
        'G1 X1 Y0 Z1\nG53 G0 Z-5\nG0 X3\nG0 Z2\nG0 X4\nG38.2 Z-9\nG0 X5',
      );

      final lines = GCodeVisualizationService.generateToolpathLines(path);

      expect(lines.map((l) => (l.start, l.end)), [
        (vm.Vector3(3, 0, 2), vm.Vector3(4, 0, 2)),
      ]);
    });
  });

  /// @spec §spec:reference-frame-transforms — the toolpath is drawn as one
  /// category per frame, and a segment spanning two frames in machine space.
  group('frames', () {
    final offset = vm.Vector3(-100, -50, -20);
    // 0 work, 1 Z in machine, 2 and 3 in machine, 4 work, then a probe
    // leaves Z unknown at 5.
    final path = GCodeParser().parseString(
      'G0 X10 Y10 Z5\nG53 G0 Z0\nG53 G0 X0 Y0\nG53 G0 X100\n'
      'G0 X20 Y20 Z5\nG38.2 Z-9\nG0 X5',
    );

    test('a segment is sorted by the frames of its two ends', () {
      final segments = GCodeVisualizationService.frameSegments(path);

      expect(segments.machine, [3]);
      expect(segments.spanning, [1, 2, 4]);
    });

    test('a G53 park move is drawn at the machine position', () {
      final lines = GCodeVisualizationService.generateFrameLines(path, [
        1,
      ], workOffset: offset);

      expect(lines.map((l) => (l.start, l.end)), [
        (vm.Vector3(-90, -40, -15), vm.Vector3(-90, -40, 0)),
      ]);
    });

    test('a segment between two frames is drawn in machine coordinates', () {
      final lines = GCodeVisualizationService.generateFrameLines(path, [
        2,
        4,
      ], workOffset: offset);

      expect(lines.map((l) => (l.start, l.end)), [
        (vm.Vector3(-90, -40, 0), vm.Vector3(0, 0, 0)),
        (vm.Vector3(100, 0, 0), vm.Vector3(-80, -30, -15)),
      ]);
    });

    test('a machine-frame segment ignores the work offset', () {
      final lines = GCodeVisualizationService.generateFrameLines(path, [
        3,
      ], workOffset: offset);

      expect(lines.map((l) => (l.start, l.end)), [
        (vm.Vector3(0, 0, 0), vm.Vector3(100, 0, 0)),
      ]);
    });

    test('a probe leaves no line to or from its unknown end', () {
      // 2 holds the unknown Z the probe left; 3 names it in machine
      // coordinates.
      final probed = GCodeParser().parseString(
        'G0 X1 Y1 Z1\nG0 X2\nG38.2 Z-9\nG0 X5\nG53 G0 Z0',
      );

      final segments = GCodeVisualizationService.frameSegments(probed);
      final work = GCodeVisualizationService.generateToolpathLines(probed);

      expect(segments.machine, isEmpty);
      expect(segments.spanning, isEmpty);
      expect(work.map((l) => (l.start, l.end)), [
        (vm.Vector3(1, 1, 1), vm.Vector3(2, 1, 1)),
      ]);
    });

    group('frame signatures', () {
      final start = vm.Vector3(-150, -150, -10);
      const startRelative = FrameSignature(
        .startRelative,
        .startRelative,
        .startRelative,
      );
      const workX = FrameSignature(.work, .startRelative, .startRelative);
      // 0 and 1 start-relative, 2 and 3 in work coordinates.
      final split = GCodeParser().parseString(
        'G91\nG0 X1 Y1 Z1\nG0 X1\nG90\nG0 X20 Y20 Z5\nG0 X30\n',
      );

      List<(vm.Vector3, vm.Vector3)> drawn(
        GCodePath path,
        FrameSignature signature,
      ) => [
        for (final line in GCodeVisualizationService.generateToolpathLines(
          path,
          signature: signature,
        ))
          (line.start, line.end),
      ];

      test('a G91 then G90 program splits into start-relative and work '
          'segments with a spanning one between', () {
        final segments = GCodeVisualizationService.frameSegments(split);

        expect(segments.signatures, {
          startRelative: [1],
        });
        expect(segments.spanning, [2]);
        expect(segments.machine, isEmpty);
        expect(drawn(split, .work), [
          (vm.Vector3(20, 20, 5), vm.Vector3(30, 20, 5)),
        ]);
        expect(drawn(split, startRelative), [
          (vm.Vector3(1, 1, 1), vm.Vector3(2, 1, 1)),
        ]);
      });

      test('a spanning segment places each axis of its ends by its frame', () {
        final lines = GCodeVisualizationService.generateFrameLines(
          split,
          [2],
          workOffset: offset,
          startPosition: start,
        );

        expect(lines.map((l) => (l.start, l.end)), [
          (vm.Vector3(-148, -149, -9), vm.Vector3(-80, -30, -15)),
        ]);
      });

      test('a spanning segment with a start-relative end says so', () {
        expect(
          GCodeVisualizationService.frameSegments(split).spansStart,
          isTrue,
        );
        expect(
          GCodeVisualizationService.frameSegments(path).spansStart,
          isFalse,
        );
      });

      test('G91 then G90 on one axis gives each signature its segments', () {
        // After G90 X20, Y and Z still hold the start.
        final oneAxis = GCodeParser().parseString(
          'G91\nG1 X5 F600\nG1 X5\nG90\nG1 X20\nG1 X30\n',
        );

        final segments = GCodeVisualizationService.frameSegments(oneAxis);
        final span = GCodeVisualizationService.generateFrameLines(
          oneAxis,
          segments.spanning,
          workOffset: offset,
          startPosition: start,
        );

        expect(segments.signatures, {
          startRelative: [1],
          workX: [3],
        });
        expect(segments.spanning, [2]);
        expect(span.map((l) => (l.start, l.end)), [
          (vm.Vector3(-140, -150, -10), vm.Vector3(-80, -150, -10)),
        ]);
        expect(drawn(oneAxis, workX), [
          (vm.Vector3(20, 0, 0), vm.Vector3(30, 0, 0)),
        ]);
        expect(drawn(oneAxis, .work), isEmpty);
      });

      test('a 2D program is one signature with Z at the start', () {
        final flat = GCodeParser().parseString('G0 X0 Y0\nG1 X10 F300\n');
        const signature = FrameSignature(.work, .work, .startRelative);

        expect(GCodeVisualizationService.frameSegments(flat).signatures, {
          signature: [1],
        });
        expect(drawn(flat, signature), [
          (vm.Vector3(0, 0, 0), vm.Vector3(10, 0, 0)),
        ]);
      });

      test('a G53 move from an unnamed start keeps its signature', () {
        // X and Y hold the start while G53 names Z.
        final parked = GCodeParser().parseString('G53 G0 Z0\nG53 G0 Z-1\n');
        const signature = FrameSignature(
          .startRelative,
          .startRelative,
          .machine,
        );

        expect(GCodeVisualizationService.frameSegments(parked).signatures, {
          signature: [1],
        });
      });

      test('an all-absolute program has only the work signature', () {
        final absolute = GCodeParser().parseString(
          'G90\nG0 X0 Y0 Z5\nG1 X10 Y0 Z-1 F300\n',
        );

        final segments = GCodeVisualizationService.frameSegments(absolute);

        expect(segments.signatures, isEmpty);
        expect(segments.spanning, isEmpty);
        expect(segments.spansStart, isFalse);
      });

      test('a signature translates each axis by its frame', () {
        expect(
          workX.translation(workOffset: offset, start: start),
          vm.Vector3(-100, -150, -10),
        );
        expect(
          const FrameSignature(
            .startRelative,
            .startRelative,
            .machine,
          ).translation(workOffset: offset, start: start),
          vm.Vector3(-150, -150, 0),
        );
      });

      test('a signature names its category stably', () {
        expect(FrameSignature.work.categoryName, 'gcode');
        expect(workX.categoryName, 'gcode:w,s,s');
        expect(
          const FrameSignature(.machine, .machine, .work).categoryName,
          'gcode:m,m,w',
        );
      });
    });

    test('a frame line carries the progress of its command', () {
      final lines = GCodeVisualizationService.generateFrameLines(
        path,
        [3],
        violatingMotionIndices: {3},
      );

      expect(lines.single.seg.progressEnd, closeTo(4 / 6, 1e-9));
      expect(lines.single.seg.isViolation, isTrue);
    });
  });
}

/// Stub theme returning known colors for testing.
class _StubCncSceneTheme implements CncSceneTheme {
  @override
  SceneColor colorOf(Object? key) {
    return switch (key) {
      LineCategory.jobEnvelopeViolation => const SceneColor(1, 0, 0, 1),
      LineCategory.throughCut => const SceneColor(1, 0, 1, 1),
      _ => const SceneColor(0, 1, 0, 1),
    };
  }

  @override
  SceneLineStyle lineStyleOf(Object? key) => SceneLineStyle(
    widthPixels: switch (key) {
      LineCategory.rapidMove => 2,
      LineCategory.linearMove => 3,
      LineCategory.clockwiseArc || LineCategory.counterClockwiseArc => 4,
      _ => 1,
    },
  );
}

/// A theme whose every line is 9 pixels wide.
class _WideCncSceneTheme extends _StubCncSceneTheme {
  @override
  SceneLineStyle lineStyleOf(Object? key) =>
      const SceneLineStyle(widthPixels: 9);
}

extension on LinePrimitive {
  ToolpathSegmentKey get seg => key! as ToolpathSegmentKey;
}
