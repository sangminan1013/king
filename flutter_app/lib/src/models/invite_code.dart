final _shortCode = RegExp(r'^[A-Za-z0-9]{4}$');
final _legacyKingCode = RegExp(r'^KING-[A-Z0-9]{3}$', caseSensitive: false);
final _legacySixCharacterCode = RegExp(r'^[A-Za-z0-9]{6}$');

bool isValidInviteCode(String code) {
  final trimmed = code.trim();
  return _shortCode.hasMatch(trimmed) ||
      _legacyKingCode.hasMatch(trimmed) ||
      _legacySixCharacterCode.hasMatch(trimmed);
}

String normalizeInviteCode(String code) {
  final trimmed = code.trim();
  if (_legacyKingCode.hasMatch(trimmed)) return trimmed.toUpperCase();
  return _shortCode.hasMatch(trimmed) ? trimmed.toLowerCase() : trimmed;
}
