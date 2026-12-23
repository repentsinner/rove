import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

void main() {
  group('ZReferenceValidity', () {
    test('has three states: unknown, valid, invalidated', () {
      expect(ZReferenceValidity.values, hasLength(3));
      expect(ZReferenceValidity.unknown, isNotNull);
      expect(ZReferenceValidity.valid, isNotNull);
      expect(ZReferenceValidity.invalidated, isNotNull);
    });
  });

  group('ZReferenceNode', () {
    test('starts with unknown validity and null timestamp', () {
      const node = ZReferenceNode();
      expect(node.validity, ZReferenceValidity.unknown);
      expect(node.timestamp, isNull);
    });

    test('can be created with valid state and timestamp', () {
      final now = DateTime(2025);
      final node = ZReferenceNode(
        validity: ZReferenceValidity.valid,
        timestamp: now,
      );
      expect(node.validity, ZReferenceValidity.valid);
      expect(node.timestamp, now);
    });

    test('supports equatable', () {
      final now = DateTime(2025);
      final a = ZReferenceNode(
        validity: ZReferenceValidity.valid,
        timestamp: now,
      );
      final b = ZReferenceNode(
        validity: ZReferenceValidity.valid,
        timestamp: now,
      );
      expect(a, equals(b));
    });
  });

  group('ZReferenceChain', () {
    test('default constructor produces all-unknown nodes', () {
      const chain = ZReferenceChain();
      expect(chain.machineHome.validity, ZReferenceValidity.unknown);
      expect(chain.tlsReference.validity, ZReferenceValidity.unknown);
      expect(chain.currentTlo.validity, ZReferenceValidity.unknown);
      expect(chain.wcsZOrigin.validity, ZReferenceValidity.unknown);
      expect(chain.spoilboardZ.validity, ZReferenceValidity.unknown);
    });

    test('validating machineHome sets it to valid', () {
      final now = DateTime(2025);
      const chain = ZReferenceChain();
      final updated = chain.withMachineHomeValid(now);
      expect(updated.machineHome.validity, ZReferenceValidity.valid);
      expect(updated.machineHome.timestamp, now);
    });

    test('validating TLS reference sets it to valid', () {
      final now = DateTime(2025);
      const chain = ZReferenceChain();
      final updated = chain.withTlsReferenceValid(now);
      expect(updated.tlsReference.validity, ZReferenceValidity.valid);
      expect(updated.tlsReference.timestamp, now);
    });

    test('validating current TLO sets it to valid', () {
      final now = DateTime(2025);
      const chain = ZReferenceChain();
      final updated = chain.withCurrentTloValid(now);
      expect(updated.currentTlo.validity, ZReferenceValidity.valid);
      expect(updated.currentTlo.timestamp, now);
    });

    test('validating WCS Z origin sets it to valid', () {
      final now = DateTime(2025);
      const chain = ZReferenceChain();
      final updated = chain.withWcsZOriginValid(now);
      expect(updated.wcsZOrigin.validity, ZReferenceValidity.valid);
      expect(updated.wcsZOrigin.timestamp, now);
    });

    test('validating spoilboard Z sets it to valid', () {
      final now = DateTime(2025);
      const chain = ZReferenceChain();
      final updated = chain.withSpoilboardZValid(now);
      expect(updated.spoilboardZ.validity, ZReferenceValidity.valid);
      expect(updated.spoilboardZ.timestamp, now);
    });

    group('cascade invalidation', () {
      late ZReferenceChain fullyValid;

      setUp(() {
        final now = DateTime(2025);
        fullyValid = ZReferenceChain(
          machineHome: ZReferenceNode(
            validity: ZReferenceValidity.valid,
            timestamp: now,
          ),
          tlsReference: ZReferenceNode(
            validity: ZReferenceValidity.valid,
            timestamp: now,
          ),
          currentTlo: ZReferenceNode(
            validity: ZReferenceValidity.valid,
            timestamp: now,
          ),
          wcsZOrigin: ZReferenceNode(
            validity: ZReferenceValidity.valid,
            timestamp: now,
          ),
          spoilboardZ: ZReferenceNode(
            validity: ZReferenceValidity.valid,
            timestamp: now,
          ),
        );
      });

      test('invalidating TLS cascades to TLO and WCS Z', () {
        final invalidated = fullyValid.withTlsReferenceInvalidated();
        expect(
          invalidated.tlsReference.validity,
          ZReferenceValidity.invalidated,
        );
        expect(invalidated.currentTlo.validity, ZReferenceValidity.invalidated);
        expect(invalidated.wcsZOrigin.validity, ZReferenceValidity.invalidated);
        // Upstream and unrelated nodes are unaffected
        expect(invalidated.machineHome.validity, ZReferenceValidity.valid);
        expect(invalidated.spoilboardZ.validity, ZReferenceValidity.valid);
      });

      test('tool change invalidates TLO and WCS Z (without TLS)', () {
        final invalidated = fullyValid.withToolChangeInvalidation();
        expect(invalidated.currentTlo.validity, ZReferenceValidity.invalidated);
        expect(invalidated.wcsZOrigin.validity, ZReferenceValidity.invalidated);
        // TLS and upstream unaffected
        expect(invalidated.machineHome.validity, ZReferenceValidity.valid);
        expect(invalidated.tlsReference.validity, ZReferenceValidity.valid);
        expect(invalidated.spoilboardZ.validity, ZReferenceValidity.valid);
      });

      test('session end invalidates TLS and all dependents', () {
        final invalidated = fullyValid.withSessionEndInvalidation();
        expect(
          invalidated.tlsReference.validity,
          ZReferenceValidity.invalidated,
        );
        expect(invalidated.currentTlo.validity, ZReferenceValidity.invalidated);
        expect(invalidated.wcsZOrigin.validity, ZReferenceValidity.invalidated);
        // Machine home stays valid (survives across sessions post-homing)
        expect(invalidated.machineHome.validity, ZReferenceValidity.valid);
        expect(invalidated.spoilboardZ.validity, ZReferenceValidity.valid);
      });
    });

    test('isFullyConstrained when all nodes are valid', () {
      final now = DateTime(2025);
      final chain = ZReferenceChain(
        machineHome: ZReferenceNode(
          validity: ZReferenceValidity.valid,
          timestamp: now,
        ),
        tlsReference: ZReferenceNode(
          validity: ZReferenceValidity.valid,
          timestamp: now,
        ),
        currentTlo: ZReferenceNode(
          validity: ZReferenceValidity.valid,
          timestamp: now,
        ),
        wcsZOrigin: ZReferenceNode(
          validity: ZReferenceValidity.valid,
          timestamp: now,
        ),
        spoilboardZ: ZReferenceNode(
          validity: ZReferenceValidity.valid,
          timestamp: now,
        ),
      );
      expect(chain.isFullyConstrained, isTrue);
    });

    test('isFullyConstrained is false when any node is not valid', () {
      const chain = ZReferenceChain();
      expect(chain.isFullyConstrained, isFalse);
    });

    test('supports equatable', () {
      const a = ZReferenceChain();
      const b = ZReferenceChain();
      expect(a, equals(b));
    });
  });
}
