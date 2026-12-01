import 'package:flutter_test/flutter_test.dart';
import 'package:godothub/git/diff_body.dart';
import 'package:godothub/logic/git_patch.dart';
import 'package:godothub/src/rust/api/types.dart';

GitDiffLine l(String kind, String content) => GitDiffLine(kind: kind, content: content);

const modified = GitChangedFile(path: 'src/f.gd', status: ' M');

/// A hunk `@@ -2,5 +2,5 @@` that replaces `b` with `B` and `d` with `D`.
List<DiffRow> twoReplacements() => buildDiffRows(
  GitDiffResult(
    hunks: [
      GitDiffHunk(
        oldStart: 1,
        oldLines: 5,
        newStart: 1,
        newLines: 5,
        lines: [l('context', 'a'), l('delete', 'b'), l('add', 'B'), l('context', 'c'), l('delete', 'd'), l('add', 'D'), l('context', 'e')],
      ),
    ],
  ),
);

/// Row indexes by position: 0 header, 1 a, 2 -b, 3 +B, 4 c, 5 -d, 6 +D, 7 e.
void main() {
  group('whole hunks', () {
    test('a whole hunk selected keeps its own header and every line', () {
      final r = buildPatch(modified, twoReplacements(), {2, 3, 5, 6}, staged: false);
      expect(r.refusal, isNull);
      expect(
        r.patch,
        'diff --git a/src/f.gd b/src/f.gd\n--- a/src/f.gd\n+++ b/src/f.gd\n'
        '@@ -1,5 +1,5 @@\n a\n-b\n+B\n c\n-d\n+D\n e\n',
      );
    });

    test('only the selected hunk is in the patch and a later hunk is shifted by the earlier one', () {
      final rows = buildDiffRows(
        GitDiffResult(
          hunks: [
            GitDiffHunk(
              oldStart: 1,
              oldLines: 3,
              newStart: 1,
              newLines: 4,
              lines: [l('context', 'a'), l('add', 'x'), l('context', 'b'), l('context', 'c')],
            ),
            GitDiffHunk(
              oldStart: 20,
              oldLines: 3,
              newStart: 21,
              newLines: 3,
              lines: [l('context', 't'), l('delete', 'u'), l('add', 'U'), l('context', 'v')],
            ),
          ],
        ),
      );
      // Rows: 0 header, 1 a, 2 +x, 3 b, 4 c, 5 header, 6 t, 7 -u, 8 +U, 9 v.
      final second = buildPatch(modified, rows, {7, 8}, staged: false);
      expect(second.patch, contains('@@ -20,3 +20,3 @@\n t\n-u\n+U\n v\n'));
      expect(second.patch, isNot(contains('+x')));
      final both = buildPatch(modified, rows, {2, 7, 8}, staged: false);
      // The first hunk adds one line, so the second one starts one line later in the result.
      expect(both.patch, contains('@@ -1,3 +1,4 @@'));
      expect(both.patch, contains('@@ -20,3 +21,3 @@'));
    });
  });

  group('line level', () {
    test('an unselected deletion stays as context and an unselected addition is dropped, with the counts recounted', () {
      final r = buildPatch(modified, twoReplacements(), {2, 3}, staged: false);
      expect(r.patch, endsWith('@@ -1,5 +1,5 @@\n a\n-b\n+B\n c\n d\n e\n'), reason: 'old 5 (a b c d e) and new 5 (a B c d e)');
    });

    test('selecting only an addition counts one more line on the new side', () {
      final r = buildPatch(modified, twoReplacements(), {3}, staged: false);
      expect(r.patch, endsWith('@@ -1,5 +1,6 @@\n a\n b\n+B\n c\n d\n e\n'));
    });

    test('selecting only a deletion counts one fewer line on the new side', () {
      final r = buildPatch(modified, twoReplacements(), {5}, staged: false);
      expect(r.patch, endsWith('@@ -1,5 +1,4 @@\n a\n b\n c\n-d\n e\n'));
    });

    test('unstaging flips the rule: an unselected addition is context, an unselected deletion is dropped', () {
      final r = buildPatch(modified, twoReplacements(), {2, 3}, staged: true);
      // Index now has a B c D e: reversing -b +B leaves c, and D stays.
      expect(r.patch, endsWith('@@ -1,5 +1,5 @@\n a\n-b\n+B\n c\n D\n e\n'));
    });

    test('context lines around the change are kept and a hunk with nothing selected is left out', () {
      final r = buildPatch(modified, twoReplacements(), {5, 6}, staged: false);
      expect(r.patch, endsWith('@@ -1,5 +1,5 @@\n a\n b\n c\n-d\n+D\n e\n'));
      expect('@@'.allMatches(r.patch!).length, 2, reason: 'the "@@ ... @@" of one hunk');
    });

    test('nothing selected is refused', () {
      final r = buildPatch(modified, twoReplacements(), {}, staged: false);
      expect(r.patch, isNull);
      expect(r.refusal, PatchRefusal.nothingSelected);
      // Selecting a context row or a header selects no change.
      expect(buildPatch(modified, twoReplacements(), {0, 1}, staged: false).refusal, PatchRefusal.nothingSelected);
    });
  });

  group('line endings', () {
    test('a CRLF file keeps the carriage return on every line', () {
      final rows = buildDiffRows(
        GitDiffResult(
          hunks: [
            GitDiffHunk(
              oldStart: 1,
              oldLines: 2,
              newStart: 1,
              newLines: 2,
              lines: [l('context', 'a\r'), l('delete', 'b\r'), l('add', 'B\r')],
            ),
          ],
        ),
      );
      final r = buildPatch(modified, rows, {2, 3}, staged: false);
      expect(r.patch, endsWith('@@ -1,2 +1,2 @@\n a\r\n-b\r\n+B\r\n'));
    });

    test('"No newline at end of file" follows the line it belongs to', () {
      const marker = r'\ No newline at end of file';
      final rows = buildDiffRows(
        GitDiffResult(
          hunks: [
            GitDiffHunk(
              oldStart: 1,
              oldLines: 2,
              newStart: 1,
              newLines: 2,
              lines: [l('context', 'a'), l('delete', 'c'), l('no_newline', marker), l('add', 'C'), l('no_newline', marker)],
            ),
          ],
        ),
      );
      // Rows: 0 header, 1 a, 2 -c, 3 marker, 4 +C, 5 marker. The marker takes no line number and does not count.
      expect(rows[3].oldNum, isNull);
      expect(rows[3].newNum, isNull);
      final all = buildPatch(modified, rows, {2, 4}, staged: false);
      expect(all.patch, endsWith('@@ -1,2 +1,2 @@\n a\n-c\n$marker\n+C\n$marker\n'));
      // The unselected addition goes, and so does its marker.
      final onlyDelete = buildPatch(modified, rows, {2}, staged: false);
      expect(onlyDelete.patch, endsWith('@@ -1,2 +1,1 @@\n a\n-c\n$marker\n'));
    });
  });

  group('refusals', () {
    final rows = twoReplacements();
    PatchRefusal? why(String status, {bool staged = false, List<DiffRow>? withRows}) =>
        buildPatch(GitChangedFile(path: 'f', status: status), withRows ?? rows, {2, 3}, staged: staged).refusal;

    test('an untracked file is refused and so is a new, deleted, renamed or conflicted one', () {
      expect(why('??'), PatchRefusal.untracked);
      expect(why('A ', staged: true), PatchRefusal.added);
      expect(why(' A'), PatchRefusal.added);
      expect(why(' D'), PatchRefusal.deleted);
      expect(why('D ', staged: true), PatchRefusal.deleted);
      expect(why('R '), PatchRefusal.renamed);
      expect(why('RM'), PatchRefusal.renamed);
      expect(why('UU'), PatchRefusal.conflicted);
      expect(why('AA'), PatchRefusal.conflicted);
    });

    test('a modified file with no text hunks (binary or only a mode change) is refused', () {
      expect(why(' M', withRows: const []), PatchRefusal.noText);
    });

    test('the side that is not being shown does not matter', () {
      // Added in the index, then modified in the working tree: lines of the working tree change can be staged.
      expect(why('AM'), isNull);
      // Modified in the working tree, staged lines can be unstaged although the work tree side is something else.
      expect(why('MD', staged: true), isNull);
    });

    test('a path with a quote or backslash is written quoted', () {
      final r = buildPatch(GitChangedFile(path: 'a"b\\c.gd', status: ' M'), rows, {2, 3}, staged: false);
      expect(r.patch, startsWith('diff --git "a/a\\"b\\\\c.gd" "b/a\\"b\\\\c.gd"\n--- "a/a\\"b\\\\c.gd"\n+++ "b/a\\"b\\\\c.gd"\n'));
    });
  });

  group('no newline at end of file next to a partial selection', () {
    const marker = r'\ No newline at end of file';
    // Old file "a\nb" (no final newline), new file "a\nb\nc\n": git writes -b, marker, +b, +c.
    // Rows: 0 header, 1 a, 2 -b, 3 marker, 4 +b, 5 +c.
    List<DiffRow> rows() => buildDiffRows(
      GitDiffResult(
        hunks: [
          GitDiffHunk(
            oldStart: 1,
            oldLines: 2,
            newStart: 1,
            newLines: 3,
            lines: [l('context', 'a'), l('delete', 'b'), l('no_newline', marker), l('add', 'b'), l('add', 'c')],
          ),
        ],
      ),
    );
    const head = 'diff --git a/src/f.gd b/src/f.gd\n--- a/src/f.gd\n+++ b/src/f.gd\n';
    // The same text the Rust tests replay with real git.
    const whole = '$head@@ -1,2 +1,3 @@\n a\n-b\n$marker\n+b\n+c\n';
    const pair = '$head@@ -1,2 +1,2 @@\n a\n-b\n$marker\n+b\n';

    test('staging only the new line takes the pair that gives the last line its newline', () {
      expect(buildPatch(modified, rows(), {5}, staged: false).patch, whole);
    });

    test('staging only the new copy of the last line takes the old one too', () {
      expect(buildPatch(modified, rows(), {4}, staged: false).patch, pair);
    });

    test('the pair alone is a valid selection and leaves the new line out', () {
      expect(buildPatch(modified, rows(), {2, 4}, staged: false).patch, pair);
    });

    test('selecting only the old line without its replacement stays a plain deletion', () {
      expect(buildPatch(modified, rows(), {2}, staged: false).patch, '$head@@ -1,2 +1,1 @@\n a\n-b\n$marker\n');
    });

    test('closeSelection reports what the patch will really contain', () {
      expect(closeSelection(rows(), {5}, staged: false), {2, 4, 5});
      expect(closeSelection(rows(), {2, 4, 5}, staged: false), {2, 4, 5});
      expect(closeSelection(rows(), {1}, staged: false), {1});
    });

    test('unstaging the marker line takes the whole block', () {
      expect(buildPatch(modified, rows(), {2}, staged: true).patch, whole);
      expect(closeSelection(rows(), {2}, staged: true), {2, 4, 5});
    });

    test('unstaging a line after the marker line needs no expansion', () {
      // Reverse: the index has b, c; taking out +c leaves b (with its newline).
      expect(buildPatch(modified, rows(), {5}, staged: true).patch, '$head@@ -1,2 +1,3 @@\n a\n b\n+c\n');
      expect(buildPatch(modified, rows(), {4}, staged: true).patch, '$head@@ -1,2 +1,3 @@\n a\n+b\n c\n');
    });

    test('a marker on the new side only (a line added after a final line that had its newline) is left alone', () {
      final r = buildDiffRows(
        GitDiffResult(
          hunks: [
            GitDiffHunk(
              oldStart: 1,
              oldLines: 2,
              newStart: 1,
              newLines: 3,
              lines: [l('context', 'a'), l('context', 'b'), l('add', 'c'), l('no_newline', marker)],
            ),
          ],
        ),
      );
      expect(buildPatch(modified, r, {3}, staged: false).patch, '$head@@ -1,2 +1,3 @@\n a\n b\n+c\n$marker\n');
    });

    test('a replaced last line without a newline on both sides keeps its pair', () {
      final r = buildDiffRows(
        GitDiffResult(
          hunks: [
            GitDiffHunk(
              oldStart: 1,
              oldLines: 2,
              newStart: 1,
              newLines: 2,
              lines: [l('context', 'a'), l('delete', 'b'), l('no_newline', marker), l('add', 'B'), l('no_newline', marker)],
            ),
          ],
        ),
      );
      const both = '$head@@ -1,2 +1,2 @@\n a\n-b\n$marker\n+B\n$marker\n';
      expect(buildPatch(modified, r, {2, 4}, staged: false).patch, both);
      // Only the new line: the old one would stay as context with its marker and the new line would follow it.
      expect(buildPatch(modified, r, {4}, staged: false).patch, both);
    });
  });

  group('refusals: type changes and submodules', () {
    test('a file type change (symlink to file) is refused', () {
      final r = twoReplacements();
      expect(buildPatch(const GitChangedFile(path: 'f', status: ' T'), r, {2, 3}, staged: false).refusal, PatchRefusal.special);
      expect(buildPatch(const GitChangedFile(path: 'f', status: 'T '), r, {2, 3}, staged: true).refusal, PatchRefusal.special);
    });

    test('a submodule pointer change is refused', () {
      final r = buildDiffRows(
        GitDiffResult(
          hunks: [
            GitDiffHunk(
              oldStart: 1,
              oldLines: 1,
              newStart: 1,
              newLines: 1,
              lines: [l('delete', 'Subproject commit 1111111'), l('add', 'Subproject commit 2222222')],
            ),
          ],
        ),
      );
      expect(buildPatch(modified, r, {1, 2}, staged: false).refusal, PatchRefusal.special);
    });

    test('a source line that merely resembles the submodule text is not mistaken for one', () {
      final r = buildDiffRows(
        GitDiffResult(
          hunks: [
            GitDiffHunk(
              oldStart: 1,
              oldLines: 2,
              newStart: 1,
              newLines: 2,
              lines: [l('context', 'a'), l('delete', ' Subproject commit x'), l('add', 'y')],
            ),
          ],
        ),
      );
      expect(buildPatch(modified, r, {2, 3}, staged: false).refusal, isNull);
    });
  });

  group('names git would quote', () {
    test('unicode and spaces are written as they are, tabs and quotes C-quoted', () {
      final rows = twoReplacements();
      String head(String path) =>
          buildPatch(GitChangedFile(path: path, status: ' M'), rows, {2, 3}, staged: false).patch!.split('@@').first;
      expect(head('café 1.gd'), 'diff --git a/café 1.gd b/café 1.gd\n--- a/café 1.gd\n+++ b/café 1.gd\n');
      expect(head('日本語.gd'), 'diff --git a/日本語.gd b/日本語.gd\n--- a/日本語.gd\n+++ b/日本語.gd\n');
      expect(head('a\tb.gd'), 'diff --git "a/a\\tb.gd" "b/a\\tb.gd"\n--- "a/a\\tb.gd"\n+++ "b/a\\tb.gd"\n');
    });
  });
}
