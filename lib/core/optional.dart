/// Distinguishes "leave this column alone" from "set it to null" in PATCH-style
/// calls. `Optional<String?>.value(null)` means clear.
final class Optional<T> {
  const Optional.value(T value) : _value = value, isPresent = true;

  const Optional.absent() : _value = null, isPresent = false;

  final T? _value;
  final bool isPresent;

  T get value => _value as T;
}
