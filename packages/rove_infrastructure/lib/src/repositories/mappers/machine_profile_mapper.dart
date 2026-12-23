import 'dart:convert';

import 'package:rove_domain/rove_domain.dart';
import 'named_destination_mapper.dart';

/// Maps MachineProfile domain entities to/from JSON persistence format.
class MachineProfileMapper {
  /// Serialize [profile] to its portable document form.
  static ProfileDocument toDocument(MachineProfile profile) =>
      ProfileDocument(json.encode(toJson(profile)));

  /// Read a profile from [document].
  ///
  /// Throws [InvalidProfileDocument] when the document is not JSON or is
  /// not a JSON object.
  static MachineProfile fromDocument(ProfileDocument document) {
    final Object? decoded;
    try {
      decoded = json.decode(document.content);
    } on FormatException {
      throw const InvalidProfileDocument('Invalid JSON file');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const InvalidProfileDocument('Not a profile file');
    }
    return fromJson(decoded);
  }

  static Map<String, dynamic> toJson(MachineProfile profile) {
    return {
      'id': profile.id,
      'name': profile.name,
      'controllerAddress': profile.controllerAddress,
      if (profile.detectedBackend != null)
        'detectedBackend': profile.detectedBackend!.name,
      if (profile.programDirectory != null)
        'programDirectory': profile.programDirectory,
      'wellKnownDestinations': profile.wellKnownDestinations.values
          .map((d) => WellKnownDestinationMapper.toJson(d))
          .toList(),
      'namedDestinations': profile.namedDestinations
          .map((d) => NamedDestinationMapper.toJson(d))
          .toList(),
      'machineDestinationLabels': {
        for (final entry in profile.machineDestinationLabels.entries)
          entry.key.name: entry.value,
      },
      'clearanceHeightOffset': profile.clearanceHeightOffset,
      'machineFront': profile.machineFront.name,
      'fixtureLabels': profile.fixtureLabels.map(
        (k, v) => MapEntry(k.toString(), v),
      ),
    };
  }

  /// Tolerant parse: unknown or absent values read as null (profiles
  /// written by other app versions must keep loading).
  static ControllerBackend? _parseDetectedBackend(Object? raw) {
    if (raw is! String) return null;
    return ControllerBackend.values.asNameMap()[raw];
  }

  /// Tolerant parse: an absent or unknown side reads as the default.
  static MachineFront _parseMachineFront(Object? raw) =>
      (raw is String ? MachineFront.values.asNameMap()[raw] : null) ??
      MachineFront.standard;

  static Map<int, String> _parseFixtureLabels(Object? raw) {
    if (raw is! Map) return const {};

    return raw.map((k, v) => MapEntry(int.parse(k.toString()), v as String));
  }

  static Map<WellKnownDestinationKind, WellKnownDestination>
  _parseWellKnownDestinations(Object? raw) {
    if (raw is! List) return {};

    final result = <WellKnownDestinationKind, WellKnownDestination>{};
    for (final item in raw) {
      final wk = WellKnownDestinationMapper.fromJson(
        item as Map<String, dynamic>,
      );
      result[wk.kind] = wk;
    }
    return result;
  }

  static Map<MachineDestinationKind, String> _parseMachineDestinationLabels(
    Object? raw,
  ) {
    if (raw is! Map) return {};

    return raw.map(
      (k, v) => MapEntry(
        MachineDestinationKind.values.byName(k as String),
        v as String,
      ),
    );
  }

  static MachineProfile fromJson(Map<String, dynamic> json) {
    final namedJson = json['namedDestinations'] as List<dynamic>? ?? [];
    final namedDestinations = namedJson
        .map((d) => NamedDestinationMapper.fromJson(d as Map<String, dynamic>))
        .toList();

    final wellKnown = _parseWellKnownDestinations(
      json['wellKnownDestinations'],
    );

    final machineLabels = _parseMachineDestinationLabels(
      json['machineDestinationLabels'],
    );

    return MachineProfile(
      id: json['id'] as String,
      name: json['name'] as String,
      controllerAddress: json['controllerAddress'] as String,
      detectedBackend: _parseDetectedBackend(json['detectedBackend']),
      programDirectory: json['programDirectory'] as String?,
      namedDestinations: namedDestinations,
      wellKnownDestinations: wellKnown.isNotEmpty ? wellKnown : null,
      machineDestinationLabels: machineLabels.isNotEmpty ? machineLabels : null,
      clearanceHeightOffset:
          (json['clearanceHeightOffset'] as num?)?.toDouble() ?? 0.0,
      machineFront: _parseMachineFront(json['machineFront']),
      fixtureLabels: _parseFixtureLabels(json['fixtureLabels']),
    );
  }
}
