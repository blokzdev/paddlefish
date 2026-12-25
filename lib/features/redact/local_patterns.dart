/// How personal details are written in the countries whose languages the app speaks.
///
/// What a document says has nothing to do with the language of the app, so all of these are always looked for. A number
/// counts only if its check digits are right, if nothing else is written that way, or if a label gives it away.
library;

/// Numbers people are known by, each with a test of its check digits.
final idNumbers = <(String, bool Function(String)?)>[
  // Spain: DNI and NIE.
  (r'\b(?:\d{8}|\d{1,2}\.\d{3}\.\d{3}|[xyz]-?\d{7})[ -]?[a-z]\b', _isDni),
  // Brazil: CPF and CNPJ. Chile: RUT. Argentina: CUIT.
  (r'(?<![\d.])\d{3}\.\d{3}\.\d{3}-\d{2}(?!\d)', _isCpf),
  (r'(?<![\d.])\d{2}\.\d{3}\.\d{3}/\d{4}-\d{2}(?!\d)', null),
  (r'(?<![\d.])\d{1,2}\.\d{3}\.\d{3}-[\dk]\b', _isRut),
  (r'(?<![\d-])(?:20|23|24|27|30|33|34)-\d{8}-\d(?![\d-])', _isCuit),
  // Mexico: CURP and RFC.
  (r'\b[a-z]{4}\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])[hm][a-z]{5}[a-z\d]\d\b', null),
  (r'\b[a-zñ&]{3,4}-?\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])-?[a-z\d]{2}[\da]\b', null),
  // France: social security number. Italy: codice fiscale.
  (r'(?<!\d)[12] ?\d{2} ?(?:0[1-9]|1[0-2]) ?(?:\d{2}|2[ab]) ?\d{3} ?\d{3} ?\d{2}(?!\d)', _isNir),
  (r'\b[a-z]{6}\d{2}[abcdehlmprst][0-7]\d[a-z]\d{3}[a-z]\b', null),
  // Turkey, Poland and Indonesia: identity numbers.
  (r'(?<![\d.,+-])[1-9]\d{10}(?![\d-]|[.,]\d)', _isTurkish),
  (r'(?<![\d.,+-])\d{11}(?![\d-]|[.,]\d)', _isPesel),
  (
    r'(?<![\d.,+-])(?:1[1-9]|21|3[1-6]|5[1-3]|6[1-5]|7[1-6]|8[12]|9[1-7])\d{4}(?:[04][1-9]|[1256]\d|[37][01])(?:0[1-9]|1[0-2])\d{6}(?![\d-]|[.,]\d)',
    null,
  ),
  // United Kingdom: National Insurance number.
  (r'\b[a-ceghj-prstw-z][a-ceghj-nprstw-z] ?\d{2} ?\d{2} ?\d{2} ?[a-d]\b', null),
];

/// Words before a number that say it is somebody's: "Kundennummer", "nº de cuenta".
const labels =
    // English.
    'passport|licen[cs]e|account|acct|routing|sort|member(?:ship)?|patient|policy|insurance|claim|customer|employee|'
    'medical record|mrn|national insurance|social (?:security|insurance)|ssn|nino|sin|tax|tin|ein|vat|id|'
    // Spanish and Portuguese.
    'pasaporte|c[ée]dula|dni|nif|cif|rfc|curp|cuil|cuit|rut|licencia|cuenta|clabe|p[óo]liza|seguridad social|'
    'seguro social|nss|clientes?|empleado|paciente|expediente|siniestro|afiliado|passaporte|rg|cpf|cnpj|cnh|conta|'
    'ag[êe]ncia|ap[óo]lice|matr[íi]cula|prontu[áa]rio|pis|nis|sinistro|'
    // French and Italian.
    "passeport|permis(?: de conduire)?|identit[ée]|cni|compte|s[ée]curit[ée] sociale|assurance sociale|nas|adh[ée]rent|"
    'client|salari[ée]|(?:contrat|de police)|passaporto|patente|identit[àa]|codice fiscale|partita iva|p\\. ?iva|conto|'
    'polizza|tessera sanitaria|cliente|paziente|matricola|'
    // German and Dutch.
    'reisepass|(?:personal)?ausweis|f[üu]hrerschein|kontos?|blz|steuer-?id|steuer|idnr|versicherungs|(?:sozial|'
    'renten|kranken)versicherungs|versicherten|kunden|patienten|personal|policen?|schaden|mitglieds?|vertrags|paspoort|'
    'rijbewijs|identiteitskaart|bsn|burgerservice|rekening|polis|klant|pati[ëe]nt(?:en)?|personeels|lid|schade|'
    // Polish.
    'paszport(?:u)?|dow[óo]d(?:u)?(?: osobist(?:y|ego))?|prawa? jazdy|pesel|nip|regon|konta|rachun(?:ek|ku)|polis[ay]|'
    'klienta?|pacjenta?|pracownika?|'
    // Indonesian and Turkish.
    'paspor|ktp|nik|npwp|bpjs|pelanggan|pasien|karyawan|anggota|klaim|pasaport|kimlik|ehliyet|tckn|vergi|vkn|hesap|'
    'poli[çc]e|m[üu][şs]teri|personel|[üu]ye|sgk';

/// What may stand between a label and its number: "Kunden-Nr. 123", "hesap numarası: 123", "conta nº 123".
const numberWords =
    'number|num|no|nr|code|id|n[°ºo]|n[úu]m(?:ero)?|num[ée]ro|numero|n[úu]mero|nummer|numer|nomor|numaras[ıi]|c[óo]digo|'
    'kod|kode';

/// Words before a day someone was born on.
const birthWords =
    'born|birth|birthday|dob|d\\.o\\.b|nacimiento|nacid[oa]|nascimento|nascid[oa]|naissance|n[ée]e?|nascita|nat[oa]|'
    'geburtsdatum|geburtstag|geboren|geb|geboortedatum|urodzenia|urodzon[ya]|ur|lahir|do[ğg]um tarihi';

// A postal code and a town: "10115 Berlin", "1012 AB Amsterdam", "00-238 Warszawa", "01304-001 São Paulo".
const _town =
    r"(?:(?:,| -)? ?(?:[a-z]{1,2}-)?(?:\d{4} ?[a-z]{2}|\d{2}-\d{3}|\d{5}(?:-\d{3})?|\d{4}) \p{L}[\p{L}'-]+"
    r"(?: \p{Lu}[\p{L}'-]+){0,2})?";
const _name = r"[\p{L}\d'’.-]+";

/// Addresses outside of the English-speaking world. In each of them a name has a capital, see [hasCapital].
const streets = [
  // 12 rue de la Paix, 75002 Paris
  '\\b\\d{1,4}(?: ?(?:bis|ter|quater))?,? (?:rue|avenue|av\\.|boulevard|bd|place|chemin|all[ée]e|impasse|route|quai|'
      "passage)(?: [\\p{L}\\d'’-]+){1,5}?"
      '(?=,|\\.| -|  |\$| \\d{5}\\b)$_town',
  // Calle Mayor 5, 28013 Madrid; Rua Augusta, 1200; ul. Długa 5/7; Jl. Sudirman No. 1
  '(?<![\\p{L}\\d])(?:calle|c/|avenida|avda\\.?|av\\.|plaza|paseo|carrera|cra\\.?|rua|travessa|pra[çc]a|alameda|via|'
      'viale|corso|piazza|ul\\.|ulica|al\\.|aleja|pl\\.|jl\\.?|jalan)(?: $_name){1,5}?,? '
      '(?:n[º°o]?[.:]? ?|# ?)?\\d{1,5}(?:[/-]\\d{1,4})?(?: ?[a-z](?![\\p{L}\\d]))?(?![.,]?\\d)$_town',
  // Hauptstraße 5, 10115 Berlin; Berliner Allee 7a; Kerkstraat 12
  "(?<![\\p{L}\\d])(?:[\\p{L}'.-]+ ){0,2}?[\\p{L}-]*(?:stra(?:ß|ss)e|str\\.|weg|platz|allee|gasse|damm|ufer|straat|laan|"
      'plein|gracht|kade|dijk|singel) \\d{1,4}(?: ?[a-z](?![\\p{L}\\d]))?(?:-\\d{1,3})?(?![.,]?\\d)$_town',
  // Atatürk Caddesi No: 12, 34000 İstanbul
  '(?<![\\p{L}\\d])(?:$_name ){1,3}(?:caddesi|cad\\.|cd\\.|soka[ğk][ıi]?|sok\\.|sk\\.|bulvar[ıi]|blv\\.),? '
      'no ?[.:]? ?\\d{1,4}(?:[/-][a-z\\d]{1,3})?$_town',
];

/// Whether [address] names a place rather than the way somewhere: its own name starts with a capital.
bool hasCapital(String address) {
  final words = address.split(RegExp('[ ,]+')).where((w) => w.startsWith(RegExp(r'\p{L}', unicode: true))).toList();
  final small = RegExp(
    r"^(?:bis|ter|quater|d[eiou]?s?|del|della|dell'.*|de|la|les?|l'.*|d'.*|el|los|das|dos|van|der|den|n[º°o]?[.:]?)$",
  );
  final isKind = RegExp(
    r'^(?:rue|avenue|av\.|avda\.?|avenida|boulevard|bd|place|route|passage|impasse|all[ée]e|chemin|quai|calle|c/|plaza|paseo|carrera|'
    r'cra\.?|rua|travessa|pra[çc]a|alameda|via|viale|corso|piazza|ul\.|ulica|al\.|aleja|pl\.|jl\.?|jalan|'
    r'stra(?:ß|ss)e|weg|platz|allee|plein|d(?:er|ie|as|en|em)|am|im)$',
    caseSensitive: false,
  );
  final names = words.where((w) => !small.hasMatch(w) && !isKind.hasMatch(w)).toList();
  // In Italian also a way: "via Zoom 2" is one, "via Roma 10, 00184 Roma" and "Via Roma 10" are streets.
  if (address.startsWith('via ') && !address.contains(RegExp(r'\d{4}'))) return false;
  return names.isNotEmpty && names.first.startsWith(RegExp(r'\p{Lu}', unicode: true));
}

String _digits(String s) => s.replaceAll(RegExp(r'\D'), '');
int _sum(String digits, List<int> weights) {
  var sum = 0;
  for (final (i, w) in weights.indexed) {
    sum += (digits.codeUnitAt(i) - 0x30) * w;
  }
  return sum;
}

bool _isDni(String s) {
  final plain = s.toUpperCase().replaceAll(RegExp('[ .-]'), '');
  final number = plain
      .substring(0, plain.length - 1)
      .replaceFirstMapped(RegExp('^[XYZ]'), (m) => '${'XYZ'.indexOf(m[0]!)}');
  return plain.endsWith('TRWAGMYFPDXBNJZSQVHLCKE'[int.parse(number) % 23]);
}

bool _isCpf(String s) {
  final d = _digits(s);
  int check(int n) => _sum(d, [for (var i = n + 1; i > 1; i--) i]) * 10 % 11 % 10;
  return d.split('').toSet().length > 1 && '${check(9)}${check(10)}' == d.substring(9);
}

bool _isRut(String s) {
  final d = _digits(s.substring(0, s.length - 2)).padLeft(8, '0'),
      rest = 11 - _sum(d, const [3, 2, 7, 6, 5, 4, 3, 2]) % 11;
  return s.toLowerCase().endsWith(switch (rest) {
    11 => '0',
    10 => 'k',
    _ => '$rest',
  });
}

bool _isCuit(String s) {
  final d = _digits(s);
  return (11 - _sum(d, const [5, 4, 3, 2, 7, 6, 5, 4, 3, 2]) % 11) % 11 == int.parse(d[10]);
}

bool _isNir(String s) {
  // Corsica's departments count as 19 and 18 here.
  final d = _digits(s.toLowerCase().replaceFirst('2a', '19').replaceFirst('2b', '18'));
  return d.length == 15 && 97 - int.parse(d.substring(0, 13)) % 97 == int.parse(d.substring(13));
}

bool _isTurkish(String s) {
  final odd = _sum(s, const [1, 0, 1, 0, 1, 0, 1, 0, 1]), even = _sum(s, const [0, 1, 0, 1, 0, 1, 0, 1]);
  return (odd * 7 - even) % 10 == int.parse(s[9]) && (odd + even + int.parse(s[9])) % 10 == int.parse(s[10]);
}

bool _isPesel(String s) {
  final month = int.parse(s.substring(2, 4)) % 20, day = int.parse(s.substring(4, 6));
  return month >= 1 &&
      month <= 12 &&
      day >= 1 &&
      day <= 31 &&
      _sum(s, const [1, 3, 7, 9, 1, 3, 7, 9, 1, 3, 1]) % 10 == 0 &&
      s.split('').toSet().length > 1;
}
