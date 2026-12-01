import 'package:flutter_test/flutter_test.dart';
import 'package:godothub/git/git_actions.dart';
import 'package:godothub/ui/feedback/toast.dart';

import '../ui/i18n_setup.dart';

void main() {
  setUp(setUpTestI18n);
  tearDown(ghToasts.clear);

  const fast = Duration(milliseconds: 5);

  GhToastItem? restoreToast() => ghToasts.toasts.where((t) => t.action?.label == gitTr('restore_discarded')).firstOrNull;

  Future<void> idle() => Future<void>.delayed(const Duration(milliseconds: 150));

  group('gitActWhenFree', () {
    test('keeps trying while the controller is busy, then runs and reports success', () async {
      var calls = 0;
      final ok = await gitActWhenFree(
        () async {
          if (++calls < 4) throw StateError('busy');
        },
        success: 'done',
        poll: fast,
      );
      expect(ok, isTrue);
      expect(calls, 4);
      expect(ghToasts.toasts.map((t) => t.message), ['done']);
    });

    test('a real error is shown at once and not retried', () async {
      var calls = 0;
      final ok = await gitActWhenFree(() async {
        calls++;
        throw 'disk full';
      }, poll: fast);
      expect(ok, isFalse);
      expect(calls, 1);
      expect(ghToasts.toasts.single.type, GhToastType.error);
    });

    test('gives up after the wait and says so through onGaveUp', () async {
      var gaveUp = false;
      final ok = await gitActWhenFree(
        () async => throw StateError('busy'),
        poll: fast,
        wait: const Duration(milliseconds: 30),
        onGaveUp: () => gaveUp = true,
      );
      expect(ok, isFalse);
      expect(gaveUp, isTrue);
    });
  });

  group('Restore toast', () {
    test('a Restore pressed while another operation runs waits for it instead of doing nothing', () async {
      var attempts = 0;
      final restored = <String>[];
      await gitDiscardAct(() async => 'snap1', (id) async {
        if (++attempts < 3) throw StateError('busy');
        restored.add(id);
      }, 'Discarded.');
      final toast = restoreToast()!;
      toast.action!.onClick();
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(restored, ['snap1']);
      expect(attempts, 3);
      expect(ghToasts.toasts.any((t) => t.message == gitTr('restored_ok')), isTrue);
    });

    test('a Restore that never gets the controller shows an error and keeps a Restore button', () async {
      gitRestoreWait = const Duration(milliseconds: 20);
      addTearDown(() => gitRestoreWait = const Duration(seconds: 60));
      await gitDiscardAct(() async => 'snap1', (id) async => throw StateError('busy'), 'Discarded.');
      ghToasts.dismissToast(ghToasts.toasts.single.id);
      // Same as pressing the button: it is gone from the toast list, then the action runs.
      await gitDiscardAct(() async => 'snap1', (id) async => throw StateError('busy'), 'Discarded.');
      restoreToast()!.action!.onClick();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final error = ghToasts.toasts.where((t) => t.type == GhToastType.error).single;
      expect(error.message, gitTr('restore_busy'));
      expect(error.action?.label, gitTr('restore_discarded'));
    });

    test('a discard that fails after the snapshot offers Restore on the error toast', () async {
      final restored = <String>[];
      final ok = await gitDiscardAct(
        () async => throw "Couldn't remove a.txt: in use (your changes are saved as snapshot 1790000000-1 and can be restored)",
        (id) async => restored.add(id),
        'Discarded.',
      );
      expect(ok, isFalse);
      final toast = ghToasts.toasts.single;
      expect(toast.type, GhToastType.error);
      expect(toast.action?.label, gitTr('restore_discarded'));
      toast.action!.onClick();
      await idle();
      expect(restored, ['1790000000-1']);
    });

    test('any other failure has no Restore button', () async {
      await gitDiscardAct(() async => throw 'Not a git repository', (id) async {}, 'Discarded.');
      expect(ghToasts.toasts.single.action, isNull);
    });

    test('snapshotIdInError reads the id Rust puts at the end of the message', () {
      expect(snapshotIdInError('x (your changes are saved as snapshot 1790000000 and can be restored)'), '1790000000');
      expect(snapshotIdInError('x (your changes are saved as snapshot 1790000000-12 and can be restored)'), '1790000000-12');
      expect(snapshotIdInError('Couldn\'t restore the files'), isNull);
    });
  });
}
