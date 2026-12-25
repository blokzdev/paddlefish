/// Letters that count as the same when people look for words: with or without capitals and accents.
///
/// Not everybody types the accent in "Muñoz", scans lose theirs, and Turkish has an i with a dot and one without.
/// Whoever removes a name from a document wants all of them.
library;

const _alike = [
  'aàáâãäåāăą',
  'cçćĉċč',
  'dďđ',
  'eèéêëēĕėęě',
  'gĝğġģ',
  'iìíîïĩīĭįıİ',
  'lĺļľŀł',
  'nñńņň',
  'oòóôõöøōŏő',
  'rŕŗř',
  'sśŝşšș',
  'tţťț',
  'uùúûüũūŭůűų',
  'yýÿŷ',
  'zźżž',
];

final _kin = {
  for (final all in _alike)
    for (final letter in all.split('')) letter: all,
};

/// A pattern for one [character] in any form, for regular expressions with `unicode` that don't mind capitals.
String anyFormOf(String character) {
  final letter = String.fromCharCode(character.runes.first);
  final all = _kin[letter == 'İ' ? letter : letter.toLowerCase()];
  // The accent can also be a character of its own.
  return all == null ? RegExp.escape(character) : '[$all]\\p{M}*';
}

/// [text] in small letters without accents. As long as before, so that places in it stay the same.
String plainLetters(String text) {
  final out = StringBuffer();
  for (final c in text.split('')) {
    final small = c.toLowerCase();
    out.write(_kin[c == 'İ' ? c : small]?[0] ?? (small.length == 1 ? small : c));
  }
  return '$out';
}
