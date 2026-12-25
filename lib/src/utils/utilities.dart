/// String helpers used by the engine, ported from org.hl7.fhir.utilities
/// (same semantics as the copies in Ucum-java). These previously leaked in
/// through package:ucum's barrel; since ucum 0.9.0 curates its exports, the
/// engine owns them.
abstract class Utilities {
  /// True when [v] is null or empty (Java Utilities.noString).
  static bool noString(String? v) {
    return v == null || v.isEmpty;
  }

  /// True when [string] is an integer the FHIRPath way: the regex format
  /// `(\+|-)?\d+` (FHIRPath 3.0.0, toInteger() and convertsToInteger()),
  /// whole, with no surrounding white space, and within the Integer range
  /// -2^31 to 2^31-1 (FHIRPath 3.0.0, Integer). The range check is Java
  /// Utilities.isInteger's (core 7.0.10: the digits compared without the
  /// sign); Java also refuses a leading '+', which the spec's format allows,
  /// and counts leading zeros against the range.
  static bool isInteger(String string) {
    // Read character by character: a regular expression overflows the stack
    // on a string of millions of digits.
    var i = string.startsWith('+') || string.startsWith('-') ? 1 : 0;
    final negative = string.startsWith('-');
    if (i == string.length) return false;
    for (var k = i; k < string.length; k++) {
      final c = string.codeUnitAt(k);
      if (c < 0x30 || c > 0x39) return false;
    }
    // Leading zeros carry no value ('0000000000001' is 1), so they do not
    // count against the range; Java counts them.
    while (i < string.length - 1 && string.codeUnitAt(i) == 0x30) {
      i++;
    }
    final digits = string.substring(i);
    if (digits.length > 10) {
      return false;
    }
    if (digits.length == 10) {
      final limit = negative ? '2147483648' : '2147483647';
      if (digits.compareTo(limit) > 0) {
        return false;
      }
    }
    return true;
  }

  /// True when [string] parses as a decimal (Java Utilities.isDecimal).
  static bool isDecimal(String string) {
    if (noString(string)) {
      return false;
    }
    return double.tryParse(string) != null;
  }
}
