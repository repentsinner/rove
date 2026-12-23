/// Marker for typed machine updates crossing the backend seam
/// (SPEC §spec:backend-seam).
///
/// Backend message parsers return these; the message distributor
/// routes each update to its typed stream without knowing which
/// backend produced it.
abstract interface class MachineUpdate {}
