/// A result type that represents either success or failure
///
/// This type provides a clean way to handle operations that can fail,
/// avoiding exceptions for expected failure cases and providing structured
/// error information.
sealed class Result<T, E> {
  const Result();

  /// Create a successful result
  const factory Result.success(T value) = Success<T, E>;

  /// Create a failed result
  const factory Result.failure(E error) = Failure<T, E>;

  /// Whether this result represents success
  bool get isSuccess => this is Success<T, E>;

  /// Whether this result represents failure
  bool get isFailure => this is Failure<T, E>;

  /// Get the success value (throws if failure)
  T get value {
    if (this case Success<T, E>(:final value)) {
      return value;
    }
    throw StateError('Cannot get value from failure result');
  }

  /// Get the error (throws if success)
  E get error {
    if (this case Failure<T, E>(:final error)) {
      return error;
    }
    throw StateError('Cannot get error from success result');
  }

  /// Transform the success value if present
  Result<U, E> map<U>(U Function(T) transform) {
    if (this case Success<T, E>(:final value)) {
      return Result.success(transform(value));
    }

    return Result.failure((this as Failure<T, E>).error);
  }

  /// Transform the error if present
  Result<T, F> mapError<F>(F Function(E) transform) {
    if (this case Failure<T, E>(:final error)) {
      return Result.failure(transform(error));
    }

    return Result.success((this as Success<T, E>).value);
  }

  /// Execute a function if this is a success
  Result<U, E> flatMap<U>(Result<U, E> Function(T) transform) {
    if (this case Success<T, E>(:final value)) {
      return transform(value);
    }

    return Result.failure((this as Failure<T, E>).error);
  }

  /// Get the value or a default if failure
  T getOrElse(T defaultValue) {
    if (this case Success<T, E>(:final value)) {
      return value;
    }

    return defaultValue;
  }

  /// Get the value or compute a default if failure
  T getOrElseGet(T Function() defaultValue) {
    if (this case Success<T, E>(:final value)) {
      return value;
    }

    return defaultValue();
  }
}

/// Success result containing a value
final class Success<T, E> extends Result<T, E> {
  @override
  final T value;

  const Success(this.value);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Success<T, E> &&
          runtimeType == other.runtimeType &&
          value == other.value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => 'Success($value)';
}

/// Failure result containing an error
final class Failure<T, E> extends Result<T, E> {
  @override
  final E error;

  const Failure(this.error);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Failure<T, E> &&
          runtimeType == other.runtimeType &&
          error == other.error;

  @override
  int get hashCode => error.hashCode;

  @override
  String toString() => 'Failure($error)';
}
