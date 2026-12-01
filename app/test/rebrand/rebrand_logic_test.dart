import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:godothub/rebrand/rebrand.dart';
import 'package:godothub/src/ui_prefs.dart';
import 'package:godothub/survey/survey.dart';

void main() {
  group('seen flag', () {
    test('shows until marked seen, and reset brings it back', () {
      final prefs = UiPrefsStore(MemoryUiPrefsBackend());
      expect(shouldShowRebrand(prefs), isTrue);
      markRebrandSeen(prefs);
      expect(shouldShowRebrand(prefs), isFalse);
      expect(prefs.getItem(Rebrand.seenKey), '1');
      resetRebrandSeen(prefs);
      expect(shouldShowRebrand(prefs), isTrue);
    });

    test('is stored per install, not per session', () {
      final first = UiPrefsStore(MemoryUiPrefsBackend());
      markRebrandSeen(first);
      expect(shouldShowRebrand(UiPrefsStore(MemoryUiPrefsBackend())), isTrue);
    });
  });

  group('vote', () {
    test('posts a survey response for rebrand-godotden with the chosen option', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final received = Completer<Map<String, Object?>>();
      server.listen((request) async {
        received.complete(jsonDecode(await utf8.decoder.bind(request).join()) as Map<String, Object?>);
        request.response.statusCode = 200;
        await request.response.close();
      });

      await sendRebrandVote('dislike', appVersion: '1.6.5', prefs: UiPrefsStore(MemoryUiPrefsBackend()), endpoint: 'http://127.0.0.1:${server.port}');

      final body = await received.future.timeout(const Duration(seconds: 5));
      expect(body['v'], 2);
      expect(body['surveyId'], 'rebrand-godotden');
      expect(body['answers'], {'vote': 'dislike'});
      expect(body['appVersion'], '1.6.5');
      expect(body['installId'], matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')));
    });

    test('an empty app version is sent as unknown', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final received = Completer<Map<String, Object?>>();
      server.listen((request) async {
        received.complete(jsonDecode(await utf8.decoder.bind(request).join()) as Map<String, Object?>);
        await request.response.close();
      });
      await sendRebrandVote('like', appVersion: '', prefs: UiPrefsStore(MemoryUiPrefsBackend()), endpoint: 'http://127.0.0.1:${server.port}');
      expect((await received.future.timeout(const Duration(seconds: 5)))['appVersion'], 'unknown');
    });

    test('never throws when the server is unreachable or rejects the vote', () async {
      final closed = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final port = closed.port;
      await closed.close(force: true);
      await sendRebrandVote('like', appVersion: '1.0.0', prefs: UiPrefsStore(MemoryUiPrefsBackend()), endpoint: 'http://127.0.0.1:$port');

      final notFound = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => notFound.close(force: true));
      notFound.listen((request) async {
        await request.drain<void>();
        request.response.statusCode = 404;
        await request.response.close();
      });
      await sendRebrandVote('like', appVersion: '1.0.0', prefs: UiPrefsStore(MemoryUiPrefsBackend()), endpoint: 'http://127.0.0.1:${notFound.port}');
    });

    test('the relay survey file matches the survey the app votes on', () {
      final file = File('../workers/survey-relay/surveys/rebrand-godotden.json');
      final parsed = Survey.tryParse(jsonDecode(file.readAsStringSync()))!;
      expect(parsed.id, rebrandVoteSurvey.id);
      expect(parsed.title, rebrandVoteSurvey.title);
      expect(parsed.expires, isNull);
      final question = parsed.questions.single;
      final expected = rebrandVoteSurvey.questions.single;
      expect(question.id, expected.id);
      expect(question.text, expected.text);
      expect(question.required, expected.required);
      expect(question.options.map((o) => o.id), expected.options.map((o) => o.id));
    });

    test('the vote survey has one required like/dislike choice', () {
      final question = rebrandVoteSurvey.questions.single;
      expect(question.id, 'vote');
      expect(question.required, isTrue);
      expect(question.options.map((o) => o.id), ['like', 'dislike']);
    });
  });
}
