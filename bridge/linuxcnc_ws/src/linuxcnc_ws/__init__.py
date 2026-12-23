"""WebSocket bridge exposing LinuxCNC status, command, and error channels.

The bridge transcribes LinuxCNC's native ``stat`` structure verbatim over
JSON — all interpretation lives in the consuming client (Rove's Dart
adapters), keeping this daemon thin enough to rarely change.
"""

__version__ = "0.1.0"
