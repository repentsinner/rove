import 'dart:async';

import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart';

/// Infrastructure implementation of [OverrideService].
///
/// Maps domain override actions to domain commands and dispatches them
/// through the communication repository. Each command carries both the
/// relative [OverrideAdjustment] (grblHAL steps its own register) and the
/// resolved absolute target percent (LinuxCNC sets an absolute scale, so
/// Rove holds the target). The service reads the controller-reported
/// percentages from [MessageDistributor.overrideUpdates] and computes the
/// target an absolute backend needs (§spec:linuxcnc-display-supplant).
///
/// The percentages are the controller's, reported on one link, so each is
/// held under the link generation and reads as unreported on the next
/// link and while the link is closed (§spec:derived-state).
///
/// Each tap holds its target as the percentage, so taps made before the
/// next report step from one another. Every report replaces it, because
/// the controller is the authority: it clamps a target it will not run
/// at, and a target kept past such a report would be stepped from and
/// never reached. A report written before the controller acted on a tap
/// puts the percentage back, and the tap after it repeats a step.
class OverrideServiceImpl implements OverrideService {
  /// [link] owns the generation the percentages are held under.
  OverrideServiceImpl({
    required CommunicationRepository communicationRepository,
    required ConnectionStateProvider link,
    required MessageDistributor messageDistributor,
  }) : _communicationRepository = communicationRepository,
       _link = link,
       _feed = LinkHeld(link),
       _rapids = LinkHeld(link),
       _spindle = LinkHeld(link) {
    _overrideSubscription = messageDistributor.overrideUpdates.listen((update) {
      _feed.hold(update.feedOverride);
      _rapids.hold(update.rapidsOverride);
      _spindle.hold(update.spindleOverride);
    });
  }

  final CommunicationRepository _communicationRepository;
  final ConnectionStateProvider _link;
  late final StreamSubscription<OverrideUpdate> _overrideSubscription;
  static final _log = Logger('OverrideServiceImpl');

  /// Coarse and fine override steps, and the discrete reset/rapid levels
  /// (percent). Mirror grblHAL's realtime-override granularity so the two
  /// backends step identically (§spec:overrides): coarse ±10, fine ±1.
  static const int _coarseStep = 10;
  static const int _fineStep = 1;
  static const int _resetPercent = 100;
  static const int _halfPercent = 50;
  static const int _quarterPercent = 25;
  static const int _stopPercent = 0;

  /// Floor for a resolved target. A decrease from below one step would
  /// otherwise yield a negative percent that an absolute backend rejects
  /// (the bridge's scale guard returns invalid_command_args). Clamp at
  /// 0%; the bridge's negative-scale rejection stays as defense-in-depth.
  static const int _minPercent = 0;

  /// Each override's percentage on the open link: the last the controller
  /// reported, or the target of a tap made since.
  final LinkHeld<int> _feed;
  final LinkHeld<int> _rapids;
  final LinkHeld<int> _spindle;

  /// Resolves [adjustment] against [percent], holds the target, and sends
  /// the command [build] makes for it. A target the link refuses is
  /// withdrawn, because the controller never heard of it.
  void _adjust(
    LinkHeld<int> percent,
    OverrideAdjustment adjustment,
    MachineCommand Function(int target) build, {
    required String label,
  }) {
    final generation = _link.openLinkGeneration;
    final before = percent.open;
    final target = _resolve(adjustment, before ?? _resetPercent);
    percent.hold(target);
    _log.fine('$label override: ${adjustment.name} → $target%');
    unawaited(
      _communicationRepository.sendCommand(build(target)).then((sent) {
        if (sent) return;
        // A report or a later tap that replaced the target stands.
        if (_link.openLinkGeneration != generation) return;
        if (percent.open != target) return;
        if (before == null) {
          percent.forget();
        } else {
          percent.hold(before);
        }
      }),
    );
  }

  /// Resolve a relative [adjustment] to an absolute target percent against
  /// [current]. Increments/decrements step from the current value; the
  /// discrete actions set a fixed level. The result floors at [_minPercent];
  /// the controller is the authority on the upper bound (LinuxCNC clamps
  /// against its INI maxima), so the resolver does not cap above.
  static int _resolve(OverrideAdjustment adjustment, int current) {
    final resolved = switch (adjustment) {
      OverrideAdjustment.reset => _resetPercent,
      OverrideAdjustment.coarseIncrease => current + _coarseStep,
      OverrideAdjustment.coarseDecrease => current - _coarseStep,
      OverrideAdjustment.fineIncrease => current + _fineStep,
      OverrideAdjustment.fineDecrease => current - _fineStep,
      OverrideAdjustment.half => _halfPercent,
      OverrideAdjustment.quarter => _quarterPercent,
      OverrideAdjustment.stop => _stopPercent,
    };
    return resolved < _minPercent ? _minPercent : resolved;
  }

  @override
  void adjustFeedOverride(FeedOverrideAction action) {
    final adjustment = switch (action) {
      FeedOverrideAction.reset => OverrideAdjustment.reset,
      FeedOverrideAction.coarseIncrease => OverrideAdjustment.coarseIncrease,
      FeedOverrideAction.coarseDecrease => OverrideAdjustment.coarseDecrease,
      FeedOverrideAction.fineIncrease => OverrideAdjustment.fineIncrease,
      FeedOverrideAction.fineDecrease => OverrideAdjustment.fineDecrease,
    };
    _adjust(
      _feed,
      adjustment,
      (target) => FeedOverrideCommand(adjustment, targetPercent: target),
      label: 'Feed',
    );
  }

  @override
  void adjustRapidOverride(RapidOverrideAction action) {
    final adjustment = switch (action) {
      RapidOverrideAction.reset => OverrideAdjustment.reset,
      RapidOverrideAction.half => OverrideAdjustment.half,
      RapidOverrideAction.quarter => OverrideAdjustment.quarter,
    };
    _adjust(
      _rapids,
      adjustment,
      (target) => RapidOverrideCommand(adjustment, targetPercent: target),
      label: 'Rapid',
    );
  }

  @override
  void adjustSpindleOverride(SpindleOverrideAction action) {
    final adjustment = switch (action) {
      SpindleOverrideAction.reset => OverrideAdjustment.reset,
      SpindleOverrideAction.coarseIncrease => OverrideAdjustment.coarseIncrease,
      SpindleOverrideAction.coarseDecrease => OverrideAdjustment.coarseDecrease,
      SpindleOverrideAction.fineIncrease => OverrideAdjustment.fineIncrease,
      SpindleOverrideAction.fineDecrease => OverrideAdjustment.fineDecrease,
      SpindleOverrideAction.stop => OverrideAdjustment.stop,
    };
    _adjust(
      _spindle,
      adjustment,
      (target) => SpindleOverrideCommand(adjustment, targetPercent: target),
      label: 'Spindle',
    );
  }

  /// Release the override-status subscription.
  void dispose() {
    unawaited(_overrideSubscription.cancel());
  }
}
