/// Sport ball kinds that can appear in bottles.
///
/// Each type has a single-character [code] used by the compact level format,
/// saves, cloud records and the server verifier. Codes are permanent: never
/// change or reuse one. New types are appended.
enum BallType {
  basketball('B', 'Basketbol'),
  football('F', 'Futbol'),
  baseball('S', 'Beyzbol'),
  tennis('T', 'Tenis'),
  volleyball('V', 'Voleybol'),
  bowling('W', 'Bowling'),
  golf('G', 'Golf'),
  billiards('P', 'Bilardo'),
  americanFootball('A', 'Amerikan Futbolu');

  const BallType(this.code, this.displayName);

  final String code;
  final String displayName;

  /// The five sports of the 1.0 campaign (levels 1–50).
  static const classic = [basketball, football, baseball, tennis, volleyball];

  /// Drawn as an oval inside the round slot (it tumbles as a whole).
  bool get isOval => this == americanFootball;

  static BallType fromCode(String code) {
    for (final type in values) {
      if (type.code == code) return type;
    }
    throw ArgumentError.value(code, 'code', 'Unknown ball code');
  }
}
