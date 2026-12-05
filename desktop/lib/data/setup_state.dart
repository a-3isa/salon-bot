import '../db/app_db.dart';
import 'settings_repo.dart';

/// The steps of the first-run setup, in the order the person sees them.
enum SetupStep {
  name,
  theme,
  hours,
  staff,
  services,
  printer,
  password,
  code,
  backup,
}

/// The settings row that holds where setup is. A step name while it is going,
/// `done` at the end. It lives in the database, so closing the app halfway
/// brings the person back to the same step.
const setupStepKey = 'setupStep';
const setupDoneValue = 'done';

/// Where setup stands.
class SetupState {
  const SetupState(this.step, {this.done = false});

  /// The step to show, when not [done].
  final SetupStep step;
  final bool done;
}

/// Reads where setup stands. Setup counts as done only with the done mark AND
/// an admin password: a database marked done without one (cannot happen
/// through the screens) sends the person back to the password step, so the
/// shell never opens without a password.
Future<SetupState> readSetupState(AppDb db) async {
  final mark = await readSetting(db, setupStepKey);
  final hash = await readSetting(db, 'adminHash');
  final hasPassword = hash != null && hash.isNotEmpty;
  if (mark == setupDoneValue) {
    return hasPassword
        ? const SetupState(SetupStep.backup, done: true)
        : const SetupState(SetupStep.password);
  }
  for (final s in SetupStep.values) {
    if (s.name == mark) return SetupState(s);
  }
  return const SetupState(SetupStep.name);
}

Future<void> writeSetupStep(AppDb db, SetupStep step) =>
    writeSetting(db, setupStepKey, step.name);

Future<void> markSetupDone(AppDb db) =>
    writeSetting(db, setupStepKey, setupDoneValue);
