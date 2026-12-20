/// Runs regular expressions directly, on platforms without isolates (web).
///
/// See `regex_timeout_isolate.dart`. A browser's regular expressions cannot
/// be stopped once started, and there is no isolate to stop, so here a match
/// has no deadline: the time limit of the evaluation is checked only
/// between matches.
library;

/// Whether a match in [input] for [re] exists. Never null here.
Future<bool?> regexHasMatch(RegExp re, String input, int timeoutMillis) async =>
    re.hasMatch(input);

/// `input.replaceAll(re, replacement)`, or [tooLong] when the result would
/// be longer than [maxLength] characters (0 or less: no limit).
Future<Object?> regexReplaceAll(
  RegExp re,
  String input,
  String replacement,
  int maxLength,
  int timeoutMillis,
) async {
  if (maxLength > 0) {
    var made = 0;
    var position = 0;
    for (final match in re.allMatches(input)) {
      made += match.start - position + replacement.length;
      position = match.end;
      if (made > maxLength) return tooLong;
    }
    if (made + input.length - position > maxLength) return tooLong;
  }
  return input.replaceAll(re, replacement);
}

/// What [regexReplaceAll] gives for a result that would be too long.
const Object tooLong = _TooLong();

class _TooLong {
  const _TooLong();
}
