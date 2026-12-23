final _controls = RegExp(
  '[\u0000-\u001f\u007f-\u009f\u202a-\u202e\u2066-\u2069]',
);

/// A plain file name made of [name], which a stranger chose.
///
/// Path parts go, and so do characters that change how the rest is shown.
String safeFileName(String name) {
  final last = name.replaceAll(_controls, '').split(RegExp(r'[/\\]')).last;
  final plain = last.trim();
  return RegExp(r'^\.*$').hasMatch(plain) ? 'unnamed file' : plain;
}
