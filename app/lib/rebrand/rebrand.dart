import '../src/ui_prefs.dart';
import '../survey/survey.dart';

// Plain English on purpose: this announcement is temporary and not translated.

abstract final class Rebrand {
  static const oldName = 'GodotHub';
  static const newName = 'Flint';

  static const pillLabel = 'Say hello to $newName';  static const headline = "We're moving from $oldName to $newName.";
  static const whyTitle = 'Why change it?';
  static const why =
      "Lots of other tools use the $oldName name or something close to it, so it's easy to mix us up with them. "
      "We wanted a name that's properly ours, easy to remember and easy to find. "
      '$newName felt right: a small spark that gets things going, which is what a launcher does.';
  static const sameTitle = 'What it means for you';
  static const same =
      "Not much, honestly. This will happen slowly, and we'll be fully $newName around v2.0. "
      "Your projects, Godot versions and settings stay just as they are, and there's nothing you need to do.";
  static const voteQuestion = 'So, what do you think of the name?';
  static const voteThanks = 'Thanks, that really helps!';

  static const seenKey = 'rebrand_flint_seen';
  static const surveyId = 'rebrand-flint';
  static const likeId = 'like';
  static const dislikeId = 'dislike';
}

const rebrandVoteSurvey = Survey(
  id: Rebrand.surveyId,
  title: 'Rebrand to ${Rebrand.newName}',
  questions: [
    SurveyQuestion(
      id: 'vote',
      type: SurveyQuestionType.choice,
      text: Rebrand.voteQuestion,
      required: true,
      options: [
        SurveyOption(id: Rebrand.likeId, label: 'Like'),
        SurveyOption(id: Rebrand.dislikeId, label: 'Dislike'),
      ],
    ),
  ],
);

bool shouldShowRebrand([UiPrefsStore? prefs]) => (prefs ?? UiPrefsStore.instance).getItem(Rebrand.seenKey) != '1';

void markRebrandSeen([UiPrefsStore? prefs]) => (prefs ?? UiPrefsStore.instance).setItem(Rebrand.seenKey, '1');

void resetRebrandSeen([UiPrefsStore? prefs]) => (prefs ?? UiPrefsStore.instance).removeItem(Rebrand.seenKey);

/// Best effort: the vote is only counted if the survey server has a `rebrand-flint` survey. Never throws.
Future<void> sendRebrandVote(String vote, {required String appVersion, UiPrefsStore? prefs, String endpoint = surveyEndpoint}) async {
  try {
    await sendSurvey(
      surveyPayload(
        survey: rebrandVoteSurvey,
        answers: {'vote': vote},
        appVersion: appVersion.isEmpty ? 'unknown' : appVersion,
        installId: surveyInstallId(prefs),
        platform: surveyPlatform(),
      ),
      endpoint: endpoint,
    );
  } catch (_) {}
}
