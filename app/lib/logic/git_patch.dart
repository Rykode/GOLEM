import '../git/diff_body.dart';
import '../src/rust/api/types.dart';

/// Why a patch cannot be built for a file. The UI shows a note for each instead of the checkboxes.
enum PatchRefusal {
  /// Nothing is selected (or only context rows).
  nothingSelected,

  /// Untracked: git has nothing to split, the file can only be staged whole.
  untracked,

  /// Added: there is no earlier version to take lines from.
  added,
  deleted,
  renamed,
  conflicted,

  /// A modified file whose diff has no text lines: a binary file, or only a permission change.
  noText,

  /// A file type change (a symlink that became a file, or the reverse) or a submodule pointer: git cannot split these.
  special,
}

class PatchResult {
  const PatchResult.ok(String this.patch) : refusal = null;
  const PatchResult.refused(PatchRefusal this.refusal) : patch = null;

  final String? patch;
  final PatchRefusal? refusal;
}

/// Why [file] cannot be split into hunks or lines on the side being shown, or null when it can. [rows] is the diff of
/// that side. Whole files are always staged with the row button; this only guards the checkboxes.
PatchRefusal? partialRefusal(GitChangedFile file, List<DiffRow> rows, {required bool staged}) {
  final status = file.status.padRight(2);
  final x = status[0];
  final y = status[1];
  if (status == '??') return PatchRefusal.untracked;
  if (x == 'U' || y == 'U' || status == 'AA' || status == 'DD') return PatchRefusal.conflicted;
  if (x == 'R' || x == 'C' || y == 'R' || y == 'C') return PatchRefusal.renamed;
  final side = staged ? x : y;
  if (side == 'A') return PatchRefusal.added;
  if (side == 'D') return PatchRefusal.deleted;
  if (side == 'T') return PatchRefusal.special;
  if (!rows.any((r) => r.kind == 'add' || r.kind == 'delete')) return PatchRefusal.noText;
  // A submodule diff is the pointer commit as two text lines; applying half of it means nothing.
  if (rows.any((r) => isChangeRow(r) && (r.content ?? '').startsWith('Subproject commit '))) return PatchRefusal.special;
  return null;
}

/// True for the rows a checkbox can select: added and deleted lines.
bool isChangeRow(DiffRow row) => row.kind == 'add' || row.kind == 'delete';

/// The row indexes of the changed lines of the hunk whose header is at [header].
List<int> hunkChangeRows(List<DiffRow> rows, int header) {
  final out = <int>[];
  for (var i = header + 1; i < rows.length && !rows[i].isHeader; i++) {
    if (isChangeRow(rows[i])) out.add(i);
  }
  return out;
}

final _hunkHeader = RegExp(r'^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@');

String _quoted(String prefix, String path) {
  final plain = !path.contains(RegExp(r'["\\\x00-\x1f]'));
  if (plain) return '$prefix$path';
  final escaped = path.runes.map((c) {
    return switch (c) {
      0x5c => r'\\',
      0x22 => r'\"',
      0x0a => r'\n',
      0x09 => r'\t',
      0x0d => r'\r',
      _ when c < 0x20 => '\\${c.toRadixString(8).padLeft(3, '0')}',
      _ => String.fromCharCode(c),
    };
  }).join();
  return '"$prefix$escaped"';
}

/// One line of a hunk as it will be written: [sign] is ' ', '-' or '+', and [marker] lines are the
/// "no newline at end of file" text that follows the line before them. [src] is the row it came from.
class _Out {
  const _Out(this.sign, this.text, this.src, {this.marker = false});

  final String sign;
  final String text;
  final int src;
  final bool marker;
}

bool _isChangeOrMarker(DiffRow row) => row.kind == 'add' || row.kind == 'delete' || row.kind == 'no_newline';

/// The lines of the hunk in rows `[head] + 1 .. [end]` that a patch holds for [sel]. [staged] false stages: an
/// unselected deletion stays as context and an unselected addition is left out. [staged] true unstages (the patch is
/// applied in reverse): an unselected addition stays as context and an unselected deletion is left out. A marker
/// follows its line: written if that line was, dropped if it was.
List<_Out> _emit(List<DiffRow> rows, int head, int end, Set<int> sel, bool staged) {
  final out = <_Out>[];
  var lastEmitted = false;
  for (var k = head + 1; k < end; k++) {
    final row = rows[k];
    final content = row.content!;
    switch (row.kind) {
      case 'context':
        out.add(_Out(' ', content, k));
        lastEmitted = true;
      case 'add':
        if (sel.contains(k)) {
          out.add(_Out('+', content, k));
          lastEmitted = true;
        } else if (staged) {
          out.add(_Out(' ', content, k));
          lastEmitted = true;
        } else {
          lastEmitted = false;
        }
      case 'delete':
        if (sel.contains(k)) {
          out.add(_Out('-', content, k));
          lastEmitted = true;
        } else if (!staged) {
          out.add(_Out(' ', content, k));
          lastEmitted = true;
        } else {
          lastEmitted = false;
        }
      default:
        if (lastEmitted) out.add(_Out('', content, k, marker: true));
    }
  }
  return out;
}

/// The row of the first changed line that carries a no-newline marker while another line follows it on the same side
/// of the patch (a line without a final newline has to be the last one), or -1. Only change rows count: a marker the
/// diff itself had on a context line is the end of the file by construction.
int _markerViolation(List<_Out> out, List<DiffRow> rows) {
  for (var i = 1; i < out.length; i++) {
    if (!out[i].marker) continue;
    final base = out[i - 1];
    final onOld = base.sign == ' ' || base.sign == '-';
    final onNew = base.sign == ' ' || base.sign == '+';
    for (var j = i + 1; j < out.length; j++) {
      final later = out[j];
      if (later.marker) continue;
      final clash = (onOld && (later.sign == ' ' || later.sign == '-')) || (onNew && (later.sign == ' ' || later.sign == '+'));
      if (clash && isChangeRow(rows[base.src])) return base.src;
    }
  }
  return -1;
}

/// The row that pairs with change row [r] across the old and new side: the first addition after a deletion, or the
/// closest deletion before an addition, inside the same block of changes.
int? _partner(List<DiffRow> rows, int r, int end) {
  if (rows[r].kind == 'delete') {
    for (var k = r + 1; k < end && _isChangeOrMarker(rows[k]); k++) {
      if (rows[k].kind == 'add') return k;
    }
  } else {
    for (var k = r - 1; k > 0 && _isChangeOrMarker(rows[k]); k--) {
      if (rows[k].kind == 'delete') return k;
    }
  }
  return null;
}

/// All change rows of the block of consecutive changes that holds [r].
Set<int> _block(List<DiffRow> rows, int r, int end) {
  var lo = r;
  while (lo - 1 > 0 && _isChangeOrMarker(rows[lo - 1])) {
    lo--;
  }
  var hi = r;
  while (hi + 1 < end && _isChangeOrMarker(rows[hi + 1])) {
    hi++;
  }
  return {
    for (var k = lo; k <= hi; k++)
      if (isChangeRow(rows[k])) k,
  };
}

/// [selection] plus the rows git needs to apply it. A line without a final newline has to be the last of its side, so
/// a changed line cannot be picked on its own next to one: keeping the old last line as context (with its marker) and
/// adding a line after it would glue the two lines together in the index. The old and new copy of that line are picked
/// as a pair (which is how the newline gets added), and when that is not enough the whole block of changes is.
Set<int> closeSelection(List<DiffRow> rows, Set<int> selection, {required bool staged}) {
  final sel = {...selection};
  var i = 0;
  while (i < rows.length) {
    if (!rows[i].isHeader) {
      i++;
      continue;
    }
    var end = i + 1;
    while (end < rows.length && !rows[end].isHeader) {
      end++;
    }
    for (var guard = 0; guard <= end - i; guard++) {
      final bad = _markerViolation(_emit(rows, i, end, sel, staged), rows);
      if (bad < 0) break;
      if (!sel.contains(bad)) {
        sel.add(bad);
        final partner = _partner(rows, bad, end);
        if (partner != null) sel.add(partner);
      } else {
        final before = sel.length;
        sel.addAll(_block(rows, bad, end));
        if (sel.length == before) break;
      }
    }
    i = end;
  }
  return sel;
}

/// A unified diff of [file] holding only the selected change rows of [rows], for `git apply --cached`.
///
/// [selection] holds row indexes (see [closeSelection] for the rows added to it). [staged] false stages the working
/// tree changes: an unselected deletion stays as context, an unselected addition is left out. [staged] true unstages
/// (the patch is applied in reverse to the index): an unselected addition stays as context, an unselected deletion is
/// left out. Line counts are recounted here and git is told to recount as well; line endings and "no newline at end
/// of file" markers pass through untouched, so a CRLF file and a file without a final newline stay byte for byte.
PatchResult buildPatch(GitChangedFile file, List<DiffRow> rows, Set<int> selection, {required bool staged}) {
  final refusal = partialRefusal(file, rows, staged: staged);
  if (refusal != null) return PatchResult.refused(refusal);

  final sel = closeSelection(rows, selection, staged: staged);
  final out = StringBuffer();
  var shift = 0;
  var any = false;
  var i = 0;
  while (i < rows.length) {
    final head = rows[i];
    if (!head.isHeader) {
      i++;
      continue;
    }
    final match = _hunkHeader.firstMatch(head.text!);
    var end = i + 1;
    while (end < rows.length && !rows[end].isHeader) {
      end++;
    }
    if (match == null) {
      i = end;
      continue;
    }
    final body = StringBuffer();
    var oldCount = 0;
    var newCount = 0;
    var changed = false;
    for (final line in _emit(rows, i, end, sel, staged)) {
      if (line.marker) {
        body.write('${line.text}\n');
        continue;
      }
      body.write('${line.sign}${line.text}\n');
      if (line.sign != '+') oldCount++;
      if (line.sign != '-') newCount++;
      if (line.sign != ' ') changed = true;
    }
    if (changed) {
      final oldStart = int.parse(match.group(1)!);
      final newStart = int.parse(match.group(3)!);
      // A range of zero lines is written with the line before it, so the line numbers shift by one there.
      int resultStart;
      int sourceStart;
      if (staged) {
        // The index (the new side) is what the patch applies to; the old side is what it becomes.
        sourceStart = newStart;
        resultStart = (newCount == 0 ? sourceStart + 1 : sourceStart) - shift;
        if (oldCount == 0) resultStart -= 1;
        out.write('@@ -$resultStart,$oldCount +$sourceStart,$newCount @@\n');
      } else {
        sourceStart = oldStart;
        resultStart = (oldCount == 0 ? sourceStart + 1 : sourceStart) + shift;
        if (newCount == 0) resultStart -= 1;
        out.write('@@ -$sourceStart,$oldCount +$resultStart,$newCount @@\n');
      }
      out.write(body);
      shift += newCount - oldCount;
      any = true;
    }
    i = end;
  }
  if (!any) return const PatchResult.refused(PatchRefusal.nothingSelected);
  final path = file.path;
  final head = 'diff --git ${_quoted('a/', path)} ${_quoted('b/', path)}\n--- ${_quoted('a/', path)}\n+++ ${_quoted('b/', path)}\n';
  return PatchResult.ok('$head$out');
}
