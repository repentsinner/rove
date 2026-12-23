"""Surface conformance: wire schema vs the live binding
(SPEC §spec:binding-conformance).

Validates the daemon's stat transcription against the *running*
``linuxcnc.stat`` channel, not its documentation. Unit tests mock the
binding, so mock and daemon can share one wrong assumption — a
documented-bool field typed as int passed CI green once. These
assertions ground every schema name and the transcription itself in
the pinned, running artifact.
"""

from conftest import expected_linuxcnc_version

from linuxcnc_ws.generated import linuxcnc_ws_pb2 as pb
from linuxcnc_ws.snapshot import STAT_FIELDS, to_stat


def _schema_keys(message_type) -> set[str]:
    """Wire (json_name) keys of a generated message — verbatim
    LinuxCNC names by schema convention (proto/linuxcnc_ws.proto)."""
    return {field.json_name for field in message_type.DESCRIPTOR.fields}


def test_linuxcnc_version_matches_pin(linuxcnc_mod):
    assert linuxcnc_mod.version == expected_linuxcnc_version()


def test_stat_fields_and_schema_agree():
    # Static bijection: the daemon transcribes exactly the fields the
    # schema carries. A field added to one side without the other
    # fails here before the live checks run.
    assert set(STAT_FIELDS) == _schema_keys(pb.LinuxCncStat)


def test_every_stat_field_exists_on_live_binding(stat):
    missing = [name for name in STAT_FIELDS if not hasattr(stat, name)]
    assert not missing, f"stat fields absent on live binding: {missing}"


def test_nested_schema_keys_exist_in_live_stat_dicts(stat):
    for attribute, message_type in (
        ("axis", pb.LinuxCncAxisStat),
        ("joint", pb.LinuxCncJointStat),
        ("spindle", pb.LinuxCncSpindleStat),
    ):
        entries = getattr(stat, attribute)
        assert entries, f"live stat.{attribute} is empty"
        wanted = _schema_keys(message_type)
        for index, entry in enumerate(entries):
            missing = wanted - entry.keys()
            assert not missing, (
                f"stat.{attribute}[{index}] lacks schema keys: {sorted(missing)}"
            )


def test_transcription_succeeds_against_live_stat(stat):
    # Exercises the full transcription (including bool→int coercion)
    # through protobuf's ParseDict: a live value whose type the schema
    # cannot carry raises here — the documented-bool bug class, caught
    # mechanically.
    message = to_stat(stat)
    assert message.joints == stat.joints
    assert list(message.actual_position) == list(stat.actual_position)


def _live_attributes(obj) -> set[str]:
    return {
        name
        for name in dir(obj)
        if not name.startswith("_") and not callable(getattr(obj, name))
    }


def test_live_surface_fully_triaged(stat):
    # Under-inclusion is the silent direction: schema ⊆ live passes
    # while a field we forgot — or a new field on a version-pin bump —
    # vanishes without a trace. Set equality against the omissions
    # manifest makes every gap a reviewed decision (and a manifest
    # entry that disappears upstream goes stale loudly).
    from omissions import DELIBERATE_OMISSIONS

    surplus = _live_attributes(stat) - set(STAT_FIELDS)
    assert surplus == DELIBERATE_OMISSIONS["stat"], (
        f"untriaged: {sorted(surplus - DELIBERATE_OMISSIONS['stat'])}; "
        f"stale manifest: {sorted(DELIBERATE_OMISSIONS['stat'] - surplus)}"
    )

    for attribute, message_type in (
        ("axis", pb.LinuxCncAxisStat),
        ("joint", pb.LinuxCncJointStat),
        ("spindle", pb.LinuxCncSpindleStat),
    ):
        entry = getattr(stat, attribute)[0]
        surplus = set(entry.keys()) - _schema_keys(message_type)
        assert surplus == DELIBERATE_OMISSIONS[attribute], (
            f"stat.{attribute}: "
            f"untriaged: {sorted(surplus - DELIBERATE_OMISSIONS[attribute])}; "
            f"stale manifest: "
            f"{sorted(DELIBERATE_OMISSIONS[attribute] - surplus)}"
        )
