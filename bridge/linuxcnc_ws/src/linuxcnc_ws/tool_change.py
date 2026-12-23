"""Manual tool-change handshake over HAL (SPEC §spec:linuxcnc-display-supplant).

LinuxCNC's interpreter owns M6: on a manual tool change it raises
``iocontrol.0.tool-change`` and stalls in ``WAITING_FOR_IO`` until
``iocontrol.0.tool-changed`` goes high. The native flow uses the
``hal_manualtoolchange`` component, which pops AXIS's dialog. To complete
the handshake headless — so an M6 advances without AXIS — the bridge owns
the equivalent HAL component: it surfaces the pending change to Rove, and
the operator's acknowledgement drives ``tool-changed``.

The HAL nets (operator INI/HAL) replace the auto-loopback with::

    net tool-change   iocontrol.0.tool-change   => rove-toolchange.change
    net tool-number   iocontrol.0.tool-prep-number => rove-toolchange.number
    net tool-changed  rove-toolchange.changed   => iocontrol.0.tool-changed

The ``hal`` module exists only on a LinuxCNC host (like ``linuxcnc``), so
the component is injected. With no component configured the handshake is
inert — ``pending`` is always false — and an M6 there behaves as the host's
own HAL nets dictate (e.g. the sim's loopback).
"""

from typing import Any

# HAL pin names on the bridge's component.
_PIN_CHANGE = "change"
_PIN_CHANGED = "changed"
_PIN_NUMBER = "number"

# Component name HAL nets reference.
COMPONENT_NAME = "rove-toolchange"


class ToolChange:
    """Drives the io ``tool-change``/``tool-changed`` handshake.

    Wraps a HAL component carrying three pins:

    - ``change`` (bit in): the interpreter's request, high during M6.
    - ``number`` (s32 in): the requested tool number.
    - ``changed`` (bit out): the acknowledgement; raised on confirm,
      lowered once the interpreter drops ``change``.

    The component is created by the caller (``hal.component`` exists only on
    a host) and passed in. State is derived from the live pins, so a
    reconnecting client loses nothing.
    """

    def __init__(self, component: Any):
        self._comp = component

    @classmethod
    def create(cls, hal: Any) -> "ToolChange":
        """Build the bridge's tool-change component from the ``hal`` module.

        Creates the three pins and marks the component ready. Called once at
        daemon start on a LinuxCNC host.
        """
        comp = hal.component(COMPONENT_NAME)
        comp.newpin(_PIN_CHANGE, hal.HAL_BIT, hal.HAL_IN)
        comp.newpin(_PIN_NUMBER, hal.HAL_S32, hal.HAL_IN)
        comp.newpin(_PIN_CHANGED, hal.HAL_BIT, hal.HAL_OUT)
        comp.ready()
        return cls(comp)

    @property
    def pending(self) -> bool:
        """True while the interpreter is waiting for the tool change.

        The request pin is high from M6 until the acknowledgement settles;
        the acknowledgement pin gates it so a completed change reads as not
        pending even before the interpreter drops the request.
        """
        return bool(self._comp[_PIN_CHANGE]) and not bool(self._comp[_PIN_CHANGED])

    @property
    def tool_number(self) -> int:
        """The requested tool number (``iocontrol.0.tool-prep-number``)."""
        return int(self._comp[_PIN_NUMBER])

    def acknowledge(self) -> None:
        """Raise ``changed`` to complete the pending change.

        A no-op when nothing is pending, so a stray acknowledgement cannot
        spuriously satisfy a future change.
        """
        if bool(self._comp[_PIN_CHANGE]) and not bool(self._comp[_PIN_CHANGED]):
            self._comp[_PIN_CHANGED] = True

    def reset(self) -> None:
        """Lower ``changed`` unconditionally, clearing any stale latch.

        ``settle`` only runs inside a status poll, so a client that
        disconnects after ``acknowledge`` raised ``changed`` — but before a
        poll observed the interpreter dropping ``change`` — leaves
        ``changed`` latched high across the reconnect. A future M6 would
        then read ``pending`` (``change AND NOT changed``) as False and
        auto-advance past the operator confirmation. Called on each new
        client connect so a stale latch cannot satisfy a later change.
        Idempotent: a no-op when ``changed`` is already low.
        """
        self._comp[_PIN_CHANGED] = False

    def settle(self) -> None:
        """Lower ``changed`` once the interpreter drops ``change``.

        Called each status poll so the acknowledgement pin tracks the
        request: the bridge keeps ``changed`` high only as long as the
        interpreter still asserts ``change``, then releases it for the next
        cycle.
        """
        if bool(self._comp[_PIN_CHANGED]) and not bool(self._comp[_PIN_CHANGE]):
            self._comp[_PIN_CHANGED] = False
