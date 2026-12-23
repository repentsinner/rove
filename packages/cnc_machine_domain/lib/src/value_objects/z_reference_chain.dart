import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// Validity state of a single Z reference point.
enum ZReferenceValidity {
  /// Not yet established (e.g., machine not homed).
  unknown,

  /// Established and trusted.
  valid,

  /// Previously valid but invalidated by an upstream event
  /// (tool change, session end, etc.).
  invalidated,
}

/// A single node in the Z reference chain, carrying validity and timestamp.
@immutable
class ZReferenceNode extends Equatable {
  /// Current validity state.
  final ZReferenceValidity validity;

  /// When this node was last validated (null if never validated).
  final DateTime? timestamp;

  const ZReferenceNode({
    this.validity = ZReferenceValidity.unknown,
    this.timestamp,
  });

  /// Return a copy marked as invalidated, preserving the timestamp.
  ZReferenceNode invalidated() => ZReferenceNode(
    validity: ZReferenceValidity.invalidated,
    timestamp: timestamp,
  );

  @override
  List<Object?> get props => [validity, timestamp];
}

/// Tracks provenance and validity of each Z reference point in the
/// machine's coordinate chain.
///
/// Dependency graph (upstream -> downstream):
/// ```
///   machineHome
///       |
///   tlsReference
///       |
///   currentTlo ----> wcsZOrigin
///
///   spoilboardZ  (independent)
/// ```
///
/// Invalidating an upstream node cascades to all dependents.
@immutable
class ZReferenceChain extends Equatable {
  /// Machine home position — always valid after homing, survives across
  /// sessions within the same power cycle.
  final ZReferenceNode machineHome;

  /// TLS (tool length sensor) reference measurement — established by
  /// first TLS probe, invalidated by session end.
  final ZReferenceNode tlsReference;

  /// Current tool length offset — differential from TLS reference,
  /// invalidated by tool change.
  final ZReferenceNode currentTlo;

  /// WCS Z origin — from touch-off (WCO_Z), invalidated by tool change
  /// without TLS recalibration.
  final ZReferenceNode wcsZOrigin;

  /// Spoilboard Z reference — from probe or config, independent of the
  /// tool/TLS chain.
  final ZReferenceNode spoilboardZ;

  const ZReferenceChain({
    this.machineHome = const ZReferenceNode(),
    this.tlsReference = const ZReferenceNode(),
    this.currentTlo = const ZReferenceNode(),
    this.wcsZOrigin = const ZReferenceNode(),
    this.spoilboardZ = const ZReferenceNode(),
  });

  // --- Validation setters (set a node to valid) ---

  /// Mark machine home as valid.
  ZReferenceChain withMachineHomeValid(DateTime timestamp) => ZReferenceChain(
    machineHome: ZReferenceNode(
      validity: ZReferenceValidity.valid,
      timestamp: timestamp,
    ),
    tlsReference: tlsReference,
    currentTlo: currentTlo,
    wcsZOrigin: wcsZOrigin,
    spoilboardZ: spoilboardZ,
  );

  /// Mark TLS reference as valid.
  ZReferenceChain withTlsReferenceValid(DateTime timestamp) => ZReferenceChain(
    machineHome: machineHome,
    tlsReference: ZReferenceNode(
      validity: ZReferenceValidity.valid,
      timestamp: timestamp,
    ),
    currentTlo: currentTlo,
    wcsZOrigin: wcsZOrigin,
    spoilboardZ: spoilboardZ,
  );

  /// Mark current TLO as valid.
  ZReferenceChain withCurrentTloValid(DateTime timestamp) => ZReferenceChain(
    machineHome: machineHome,
    tlsReference: tlsReference,
    currentTlo: ZReferenceNode(
      validity: ZReferenceValidity.valid,
      timestamp: timestamp,
    ),
    wcsZOrigin: wcsZOrigin,
    spoilboardZ: spoilboardZ,
  );

  /// Mark WCS Z origin as valid.
  ZReferenceChain withWcsZOriginValid(DateTime timestamp) => ZReferenceChain(
    machineHome: machineHome,
    tlsReference: tlsReference,
    currentTlo: currentTlo,
    wcsZOrigin: ZReferenceNode(
      validity: ZReferenceValidity.valid,
      timestamp: timestamp,
    ),
    spoilboardZ: spoilboardZ,
  );

  /// Mark spoilboard Z as valid.
  ZReferenceChain withSpoilboardZValid(DateTime timestamp) => ZReferenceChain(
    machineHome: machineHome,
    tlsReference: tlsReference,
    currentTlo: currentTlo,
    wcsZOrigin: wcsZOrigin,
    spoilboardZ: ZReferenceNode(
      validity: ZReferenceValidity.valid,
      timestamp: timestamp,
    ),
  );

  // --- Cascade invalidation ---

  /// Invalidate TLS reference and all dependents (TLO, WCS Z).
  ZReferenceChain withTlsReferenceInvalidated() => ZReferenceChain(
    machineHome: machineHome,
    tlsReference: tlsReference.invalidated(),
    currentTlo: currentTlo.invalidated(),
    wcsZOrigin: wcsZOrigin.invalidated(),
    spoilboardZ: spoilboardZ,
  );

  /// Invalidate on tool change: TLO and WCS Z are invalidated.
  /// TLS reference is unaffected (the reference tool measurement
  /// remains valid).
  ZReferenceChain withToolChangeInvalidation() => ZReferenceChain(
    machineHome: machineHome,
    tlsReference: tlsReference,
    currentTlo: currentTlo.invalidated(),
    wcsZOrigin: wcsZOrigin.invalidated(),
    spoilboardZ: spoilboardZ,
  );

  /// Invalidate machine home and every node measured from it: the
  /// machine position the chain rests on is no longer known.
  ZReferenceChain withMachineHomeInvalidated() => ZReferenceChain(
    machineHome: machineHome.invalidated(),
    tlsReference: tlsReference.invalidated(),
    currentTlo: currentTlo.invalidated(),
    wcsZOrigin: wcsZOrigin.invalidated(),
    spoilboardZ: spoilboardZ,
  );

  /// Invalidate on session end: TLS and all dependents invalidated.
  /// Machine home survives (valid until power cycle).
  ZReferenceChain withSessionEndInvalidation() => ZReferenceChain(
    machineHome: machineHome,
    tlsReference: tlsReference.invalidated(),
    currentTlo: currentTlo.invalidated(),
    wcsZOrigin: wcsZOrigin.invalidated(),
    spoilboardZ: spoilboardZ,
  );

  /// Whether all nodes are valid — the Z reference chain is fully
  /// constrained and the effective envelope can be computed.
  bool get isFullyConstrained =>
      machineHome.validity == ZReferenceValidity.valid &&
      tlsReference.validity == ZReferenceValidity.valid &&
      currentTlo.validity == ZReferenceValidity.valid &&
      wcsZOrigin.validity == ZReferenceValidity.valid &&
      spoilboardZ.validity == ZReferenceValidity.valid;

  @override
  List<Object?> get props => [
    machineHome,
    tlsReference,
    currentTlo,
    wcsZOrigin,
    spoilboardZ,
  ];
}
