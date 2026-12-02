import '../src/ui_prefs.dart';

// Plain English on purpose: this announcement is temporary and not translated.

abstract final class Rebrand {
  static const oldName = 'GodotHub';
  static const newName = 'GOLEM';
  static const tagline = 'Godot Organizer, Launcher & Engine Manager';

  static const pillLabel = 'Say hello to $newName';
  static const headline = 'What this means';
  static const whyTitle = 'Why change it?';
  static const why =
      "Lots of other tools use the $oldName name or something close to it, so it's easy to mix us up with them. "
      "We wanted a name that's properly ours, easy to remember and easy to find. "
      "$newName stands for $tagline, which is exactly what it does. "
      "And a golem is a helper you build to do the heavy lifting, so you can get on with making your game.";
  static const sameTitle = 'What stays the same';
  static const same =
      "Your projects, Godot versions and settings stay just as they are. "
      "This will happen slowly, and we'll be fully $newName around v2.0, so there's nothing you need to do.";

  static const seenKey = 'rebrand_golem_seen';
}

bool shouldShowRebrand([UiPrefsStore? prefs]) => (prefs ?? UiPrefsStore.instance).getItem(Rebrand.seenKey) != '1';

void markRebrandSeen([UiPrefsStore? prefs]) => (prefs ?? UiPrefsStore.instance).setItem(Rebrand.seenKey, '1');

void resetRebrandSeen([UiPrefsStore? prefs]) => (prefs ?? UiPrefsStore.instance).removeItem(Rebrand.seenKey);

