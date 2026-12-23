import 'package:meta/meta.dart';

/// The part of java.math.BigDecimal that HL7's FHIRPath engine
/// (org.hl7.fhir.core 7.0.10 FHIRPathEngine) does its arithmetic in: an
/// exact decimal, an unscaled integer and a scale, value = unscaled x
/// 10^-scale. The scale is what Java keeps: `1.0 + 1.00` is `2.00`,
/// `2.50 * 2` is `5.00`, and the text is Java's toString (`1.0E-7`).
///
/// Each method names the Java method it follows (OpenJDK 17
/// java/math/BigDecimal.java).
@immutable
class JavaBigDecimal implements Comparable<JavaBigDecimal> {
  /// A value [unscaled] x 10^-[scale].
  const JavaBigDecimal(this.unscaled, this.scale);

  /// An integer value, scale 0 (BigDecimal.valueOf(long)).
  JavaBigDecimal.fromInt(int value) : this(BigInt.from(value), 0);

  /// The digits before the point times 10^-scale.
  final BigInt unscaled;

  /// How many digits are after the point; negative for trailing zeros
  /// before it (`2.0E+2` is 20 with scale -1).
  final int scale;

  static final _grammar =
      RegExp(r'^([+-]?)(\d*)(?:\.(\d*))?(?:[eE]([+-]?\d+))?$');

  /// BigDecimal(String): an optional sign, digits with an optional point,
  /// and an optional exponent. Null when [text] is not one (where Java
  /// throws NumberFormatException).
  static JavaBigDecimal? tryParse(String? text) {
    if (text == null) return null;
    final m = _grammar.firstMatch(text);
    if (m == null) return null;
    final whole = m.group(2) ?? '';
    final fraction = m.group(3) ?? '';
    if (whole.isEmpty && fraction.isEmpty) return null;
    final exponent = m.group(4) == null ? 0 : int.tryParse(m.group(4)!);
    if (exponent == null) return null;
    var digits = BigInt.parse('$whole$fraction');
    if (m.group(1) == '-') digits = -digits;
    return JavaBigDecimal(digits, fraction.length - exponent);
  }

  static final _ten = BigInt.from(10);

  static BigInt _pow10(int n) => _ten.pow(n);

  /// signum().
  int get signum => unscaled.sign;

  /// precision(): the number of digits in the unscaled value (1 for zero).
  int get precision =>
      unscaled == BigInt.zero ? 1 : unscaled.abs().toString().length;

  /// This value with [newScale] (larger), unscaled padded with zeros.
  JavaBigDecimal _withScale(int newScale) =>
      JavaBigDecimal(unscaled * _pow10(newScale - scale), newScale);

  /// add(BigDecimal): exact, at the larger scale.
  JavaBigDecimal add(JavaBigDecimal other) {
    final s = scale > other.scale ? scale : other.scale;
    return JavaBigDecimal(
      _withScale(s).unscaled + other._withScale(s).unscaled,
      s,
    );
  }

  /// subtract(BigDecimal).
  JavaBigDecimal subtract(JavaBigDecimal other) => add(other.negate());

  /// multiply(BigDecimal): exact, the scales added.
  JavaBigDecimal multiply(JavaBigDecimal other) =>
      JavaBigDecimal(unscaled * other.unscaled, scale + other.scale);

  /// negate().
  JavaBigDecimal negate() => JavaBigDecimal(-unscaled, scale);

  /// abs().
  JavaBigDecimal abs() => signum < 0 ? negate() : this;

  /// compareTo(BigDecimal): by value, scale ignored.
  @override
  int compareTo(JavaBigDecimal other) {
    final s = scale > other.scale ? scale : other.scale;
    return _withScale(s).unscaled.compareTo(other._withScale(s).unscaled).sign;
  }

  /// divideToIntegralValue(BigDecimal): the quotient truncated toward zero,
  /// at the preferred scale this.scale - divisor.scale where the value
  /// allows (trailing zeros stripped toward a negative one, zeros added
  /// for a positive one); a zero quotient has the preferred scale. The
  /// divisor is not zero.
  JavaBigDecimal divideToIntegralValue(JavaBigDecimal divisor) {
    final preferred = scale - divisor.scale;
    // this / divisor = (u1 x 10^-s1) / (u2 x 10^-s2), both made integers.
    final shift = divisor.scale - scale;
    final num = shift >= 0 ? unscaled * _pow10(shift) : unscaled;
    final den =
        shift >= 0 ? divisor.unscaled : divisor.unscaled * _pow10(-shift);
    final q = num ~/ den; // BigInt ~/ truncates toward zero
    if (q == BigInt.zero) return JavaBigDecimal(BigInt.zero, preferred);
    final result = JavaBigDecimal(q, 0);
    if (preferred > 0) return result._withScale(preferred);
    var u = result.unscaled;
    var s = 0;
    while (s > preferred && u % _ten == BigInt.zero) {
      u = u ~/ _ten;
      s--;
    }
    return JavaBigDecimal(u, s);
  }

  /// The precision of MathContext.DECIMAL128 (IEEE 754-2008 decimal128).
  static const int decimal128Digits = 34;

  /// divide(divisor, new MathContext(digits, RoundingMode.HALF_EVEN)), by
  /// default MathContext.DECIMAL128: the quotient rounded half-even to
  /// [digits] significant digits. An exact quotient has its trailing zeros
  /// stripped toward the preferred scale (this.scale - divisor.scale); a
  /// zero dividend is zero at the preferred scale. The divisor is not
  /// zero.
  JavaBigDecimal divide(
    JavaBigDecimal divisor, {
    int digits = decimal128Digits,
  }) {
    final preferred = scale - divisor.scale;
    if (unscaled == BigInt.zero) return JavaBigDecimal(BigInt.zero, preferred);
    final negative = unscaled.sign != divisor.unscaled.sign;
    final a = unscaled.abs();
    final b = divisor.unscaled.abs();
    // Work at a scale that gives the quotient at least digits + 1 digits.
    final work = digits +
        2 +
        b.toString().length -
        a.toString().length +
        scale -
        divisor.scale;
    final shift = work - scale + divisor.scale;
    final n = shift >= 0 ? a * _pow10(shift) : a;
    final d = shift >= 0 ? b : b * _pow10(-shift);
    var q = n ~/ d;
    final sticky = n % d != BigInt.zero;
    final drop = q.toString().length - digits;
    var newScale = work;
    var exact = !sticky;
    if (drop > 0) {
      final unit = _pow10(drop);
      final rest = q % unit;
      q = q ~/ unit;
      newScale -= drop;
      if (rest != BigInt.zero) exact = false;
      final twice = rest * BigInt.two;
      final up = twice > unit || (twice == unit && (sticky || q.isOdd));
      if (up) q += BigInt.one;
      if (q.toString().length > digits) {
        q = q ~/ _ten;
        newScale--;
      }
    }
    if (exact) {
      while (newScale > preferred && q % _ten == BigInt.zero) {
        q = q ~/ _ten;
        newScale--;
      }
    }
    return JavaBigDecimal(negative ? -q : q, newScale);
  }

  /// remainder(BigDecimal): this - divideToIntegralValue(d) x d, so it has
  /// the sign of this (divideAndRemainder). The divisor is not zero.
  JavaBigDecimal remainder(JavaBigDecimal divisor) =>
      subtract(divideToIntegralValue(divisor).multiply(divisor));

  /// stripTrailingZeros(): zero is 0 (scale 0).
  JavaBigDecimal stripTrailingZeros() {
    if (unscaled == BigInt.zero) return JavaBigDecimal(BigInt.zero, 0);
    var u = unscaled;
    var s = scale;
    while (u % _ten == BigInt.zero) {
      u = u ~/ _ten;
      s--;
    }
    return JavaBigDecimal(u, s);
  }

  /// setScale(newScale, RoundingMode.HALF_UP): a half rounds away from
  /// zero (`-0.5` to `-1`, `0.125` at 2 places to `0.13`).
  JavaBigDecimal setScaleHalfUp(int newScale) {
    if (newScale >= scale) return _withScale(newScale);
    final unit = _pow10(scale - newScale);
    final magnitude = unscaled.abs();
    var q = magnitude ~/ unit;
    if ((magnitude % unit) * BigInt.two >= unit) q += BigInt.one;
    return JavaBigDecimal(unscaled.isNegative ? -q : q, newScale);
  }

  /// setScale(0) on a value whose scale is negative (no rounding needed).
  JavaBigDecimal setScaleZero() => scale < 0 ? _withScale(0) : this;

  /// intValueExact(): the value as a 32-bit int, or null where Java throws
  /// ArithmeticException (a fraction, or outside the int range).
  int? intValueExact() {
    BigInt whole;
    if (scale <= 0) {
      whole = unscaled * _pow10(-scale);
    } else {
      final d = _pow10(scale);
      if (unscaled % d != BigInt.zero) return null;
      whole = unscaled ~/ d;
    }
    if (whole < BigInt.from(-2147483648) || whole > BigInt.from(2147483647)) {
      return null;
    }
    return whole.toInt();
  }

  /// longValue() for a value inside the long range: the integer part,
  /// truncated toward zero.
  BigInt get integerPart {
    if (scale <= 0) return unscaled * _pow10(-scale);
    return unscaled ~/ _pow10(scale); // truncates toward zero
  }

  /// toString(): plain when the scale is not negative and the exponent is
  /// at least -6, otherwise scientific (`1.0E-7`, `2.0E+2`).
  @override
  String toString() {
    final coefficient = unscaled.abs().toString();
    final sign = unscaled.isNegative ? '-' : '';
    if (scale == 0) return '$sign$coefficient';
    final adjusted = -scale + (coefficient.length - 1);
    if (scale > 0 && adjusted >= -6) {
      return '$sign${_plain(coefficient, scale)}';
    }
    final head = coefficient.length > 1
        ? '${coefficient[0]}.${coefficient.substring(1)}'
        : coefficient;
    final exponent = adjusted >= 0 ? '+$adjusted' : '$adjusted';
    return '$sign${head}E$exponent';
  }

  /// toPlainString(): no exponent.
  String toPlainString() {
    final coefficient = unscaled.abs().toString();
    final sign = unscaled.isNegative ? '-' : '';
    if (scale <= 0) {
      if (unscaled == BigInt.zero) return '0';
      return '$sign$coefficient${'0' * -scale}';
    }
    return '$sign${_plain(coefficient, scale)}';
  }

  static String _plain(String coefficient, int scale) {
    if (coefficient.length > scale) {
      final point = coefficient.length - scale;
      return '${coefficient.substring(0, point)}.'
          '${coefficient.substring(point)}';
    }
    return '0.${'0' * (scale - coefficient.length)}$coefficient';
  }

  @override
  bool operator ==(Object other) =>
      other is JavaBigDecimal &&
      other.unscaled == unscaled &&
      other.scale == scale;

  @override
  int get hashCode => Object.hash(unscaled, scale);
}
