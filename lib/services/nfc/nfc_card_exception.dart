class NfcCardException implements Exception {
  final String message;
  const NfcCardException(this.message);

  @override
  String toString() => message;
}

/// Thrown when the card has never had a PIN set — callers should route the
/// user to the card-setup flow instead of showing a generic error.
class NfcPinNotSetException extends NfcCardException {
  const NfcPinNotSetException() : super('이 카드는 PIN이 설정되어 있지 않습니다.');
}
