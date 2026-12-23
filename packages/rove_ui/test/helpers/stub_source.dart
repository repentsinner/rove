import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mocktail/mocktail.dart';

/// A mock bloc's `state` and `stream`, driven by the test.
///
/// [stub] points a mock at [current] and a broadcast stream; [emit] then
/// moves the state and delivers it on the stream, as a real bloc would.
class StubSource<S> {
  StubSource(this.current);

  S current;
  final StreamController<S> _controller = StreamController<S>.broadcast();

  void emit(S next) {
    current = next;
    _controller.add(next);
  }

  void stub(BlocBase<S> mock) {
    when(() => mock.state).thenAnswer((_) => current);
    when(() => mock.stream).thenAnswer((_) => _controller.stream);
  }

  Future<void> close() => _controller.close();
}
