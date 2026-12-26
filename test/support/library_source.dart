import 'dart:io';

import 'package:path/path.dart' as p;

final RegExp _partDirectivePattern = RegExp(
  r"""^\s*part\s+['"]([^'"]+)['"]\s*;""",
  multiLine: true,
);

/// Reads [entryPath] along with any top-level `part` files it declares and
/// any [extraPaths], deduplicating normalized paths so source-scanning tests
/// work across split libraries.
String readLibrarySource(
  String entryPath, {
  List<String> extraPaths = const [],
}) {
  final seen = <String>{p.normalize(entryPath)};
  final entrySource = File(entryPath).readAsStringSync();
  final buffer = StringBuffer(entrySource);
  final entryDir = p.dirname(entryPath);

  void appendFile(String path) {
    final normalized = p.normalize(path);
    if (!seen.add(normalized)) return;
    buffer.writeln();
    buffer.write(File(normalized).readAsStringSync());
  }

  for (final match in _partDirectivePattern.allMatches(entrySource)) {
    final relPath = match.group(1);
    if (relPath == null || relPath.isEmpty) continue;
    appendFile(p.join(entryDir, relPath));
  }

  for (final extra in extraPaths) {
    appendFile(extra);
  }

  return buffer.toString();
}
