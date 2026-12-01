/// What a file row can ask git to ignore.
enum GitIgnoreKind { file, folder, extension }

typedef GitIgnoreChoice = ({GitIgnoreKind kind, String pattern});

/// Escapes what a literal path would otherwise mean to git: a leading `#` or `!`, and glob characters.
String escapeGitIgnoreLiteral(String text) {
  final escaped = text.replaceAllMapped(RegExp(r'[*?\[\]]'), (m) => '\\${m[0]}');
  return escaped.startsWith('#') || escaped.startsWith('!') ? '\\$escaped' : escaped;
}

/// The extension of the last path segment without the dot, or null when there is none (`Makefile`, `.gitignore`,
/// a folder).
String? gitIgnoreExtension(String path) {
  if (path.endsWith('/')) return null;
  final name = path.split('/').last;
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot == name.length - 1) return null;
  return name.substring(dot + 1);
}

/// The patterns offered for [path] (project relative, `/` separated, a trailing `/` for a whole untracked folder).
/// In the project's own `.gitignore` they are anchored at the project folder; in the global file an anchor would
/// match nothing, so they use plain names.
List<GitIgnoreChoice> gitIgnoreChoices(String path, {required bool global}) {
  var clean = path.replaceAll('\\', '/');
  while (clean.startsWith('./')) {
    clean = clean.substring(2);
  }
  if (clean.isEmpty) return const [];
  final isFolder = clean.endsWith('/');
  final segments = clean.split('/').where((s) => s.isNotEmpty).toList();
  if (segments.isEmpty) return const [];
  final choices = <GitIgnoreChoice>[];
  if (isFolder) {
    final pattern = global ? '${escapeGitIgnoreLiteral(segments.last)}/' : '/${segments.map(escapeGitIgnoreLiteral).join('/')}/';
    return [(kind: GitIgnoreKind.folder, pattern: pattern)];
  }
  choices.add((
    kind: GitIgnoreKind.file,
    pattern: global ? escapeGitIgnoreLiteral(segments.last) : '/${segments.map(escapeGitIgnoreLiteral).join('/')}',
  ));
  if (segments.length > 1) {
    final parents = segments.sublist(0, segments.length - 1);
    choices.add((
      kind: GitIgnoreKind.folder,
      pattern: global ? '${escapeGitIgnoreLiteral(parents.last)}/' : '/${parents.map(escapeGitIgnoreLiteral).join('/')}/',
    ));
  }
  final ext = gitIgnoreExtension(clean);
  if (ext != null) choices.add((kind: GitIgnoreKind.extension, pattern: '*.${escapeGitIgnoreLiteral(ext)}'));
  return choices;
}
