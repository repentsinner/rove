import 'dart:async';

import 'package:rove_domain/rove_domain.dart';

import '../blocs/jogging/jogging_bloc.dart';
import '../blocs/system_lifecycle/system_lifecycle_cubit.dart';
import '../blocs/system_lifecycle/system_lifecycle_state.dart';
import 'communication_service.dart';

/// One change to the console history.
///
/// The service owns the history. A consumer reads
/// [ConsoleMessageService.messages] again on each change, and keeps no copy
/// of it (§spec:derived-state).
sealed class ConsoleHistoryChange {
  const ConsoleHistoryChange();
}

/// [message] joined the end of the history, after which the [evicted]
/// oldest messages left it.
final class ConsoleMessageAppended extends ConsoleHistoryChange {
  const ConsoleMessageAppended(this.message, {this.evicted = 0});

  final ConsoleMessage message;
  final int evicted;
}

/// [message] replaced the message at [index], which it coalesced into.
final class ConsoleMessageCoalesced extends ConsoleHistoryChange {
  const ConsoleMessageCoalesced(this.index, this.message);

  final int index;
  final ConsoleMessage message;
}

/// The history emptied.
final class ConsoleHistoryCleared extends ConsoleHistoryChange {
  const ConsoleHistoryCleared();
}

/// Console service that manages message history, enrichment, and coalescing
///
/// This service provides persistent console state that survives widget lifecycle
/// changes, so console history is kept when switching between tabs. Whether
/// a typed line may be sent is read from the lifecycle when it is sent.
class ConsoleMessageService {
  /// Messages the history retains; older ones are evicted.
  static const int maxConsoleMessages = 2000;

  /// How far back to search for a coalescing match.
  /// grblHAL interleaves status reports, acks, and errors,
  /// so a match may be a few messages behind the tail.
  static const int _coalescingLookback = 8;

  final CommunicationService _communicationService;

  // Console state
  final List<ConsoleMessage> _messages = [];

  // Stream controllers for reactive updates
  final _changesController = StreamController<ConsoleHistoryChange>.broadcast();

  // Communication service subscriptions
  StreamSubscription<ConsoleMessage>? _messageSubscription;

  /// Sends a typed jog line under the rule the jog controls use.
  final JoggingBloc _jogging;

  /// Owns whether the controller accepts operator input.
  final SystemLifecycleCubit _lifecycle;

  ConsoleMessageService(
    this._communicationService,
    this._jogging,
    this._lifecycle,
  ) {
    _setupMessageListener();
  }

  /// Whether [lifecycleState] lets the operator send a typed line: the
  /// controller advertises [MachineCapability.canMdi] (§spec:mdi-console).
  /// A phase other than operational carries no capabilities.
  static bool acceptsInput(SystemLifecycleState lifecycleState) =>
      lifecycleState.lifecycle.capabilities.contains(MachineCapability.canMdi);

  /// Whether a typed line may be sent now.
  bool get canAcceptInput => acceptsInput(_lifecycle.state);

  /// Changes to the history, in order.
  Stream<ConsoleHistoryChange> get changes => _changesController.stream;

  /// The current console messages, oldest first, as a list that later
  /// changes leave as it is.
  List<ConsoleMessage> get messages => List.unmodifiable(_messages);

  /// Initialize message listener from the backend-neutral console stream.
  ///
  /// Messages arrive as domain [ConsoleMessage]s (§spec:mdi-console); each
  /// backend contributes its own lines, including grbl's $EE-enriched error
  /// descriptions and LinuxCNC's drained operator/error messages.
  void _setupMessageListener() {
    _messageSubscription = _communicationService.consoleMessages.listen(
      _addMessage,
      onError: (Object error) {
        switch (error) {
          case TransportFailure():
            _addMessage(ConsoleMessage.error('Transport: ${error.message}'));
          case ProtocolFailure():
            _addMessage(ConsoleMessage.error('Protocol: ${error.message}'));
          case CommandRejection():
            _addMessage(ConsoleMessage.error('Rejected: ${error.message}'));
          default:
            _addMessage(ConsoleMessage.error('Error: $error'));
        }
      },
    );
  }

  /// Send command to CNC controller and add to console history
  Future<void> sendCommand(String command) async {
    if (command.isEmpty || !canAcceptInput) return;

    // Add sent command to messages
    _addMessage(ConsoleMessage.fromUser(command));

    // Send command to CNC. A line the link refused, or dropped before it
    // had room for it, never reached the controller, and the history says
    // so.
    try {
      // A typed jog obeys the rule the jog controls obey (§spec:jogging).
      final sent = _communicationService.commandsJog(command)
          ? await _jogging.sendTypedJog(
              () => _communicationService.sendCommand(command),
            )
          : await _communicationService.sendCommand(command);
      if (!sent) {
        _addMessage(ConsoleMessage.error('Not sent: $command. Send it again.'));
      }
    } on Exception catch (error) {
      _addMessage(ConsoleMessage.error('Send error: $error'));
    }
  }

  /// Add message with lookback coalescing.
  ///
  /// Scans the last [_coalescingLookback] messages for one whose
  /// [ConsoleMessage.coalescingKey] matches. If found, the existing
  /// message is updated in place (latest value, count incremented).
  /// Otherwise the message is appended.
  void _addMessage(ConsoleMessage newMessage) {
    // Search backwards for a coalescing match
    final searchStart = (_messages.length - _coalescingLookback).clamp(
      0,
      _messages.length,
    );

    for (int i = _messages.length - 1; i >= searchStart; i--) {
      if (_messages[i].canCoalesceWith(newMessage)) {
        final coalesced = _messages[i].coalesceWith(newMessage.value);
        // owns: the console history this service keeps
        _messages[i] = coalesced;
        _changesController.add(ConsoleMessageCoalesced(i, coalesced));

        return;
      }
    }

    // No match — append new message
    _messages.add(newMessage);

    // Truncate old messages to maintain performance
    final evicted = (_messages.length - maxConsoleMessages).clamp(
      0,
      _messages.length,
    );
    if (evicted > 0) _messages.removeRange(0, evicted);

    _changesController.add(
      ConsoleMessageAppended(newMessage, evicted: evicted),
    );
  }

  /// Clear all console messages
  void clearHistory() {
    _messages.clear();
    _changesController.add(const ConsoleHistoryCleared());
  }

  /// Dispose resources and close streams
  void dispose() {
    _messageSubscription?.cancel();
    _changesController.close();
  }
}
