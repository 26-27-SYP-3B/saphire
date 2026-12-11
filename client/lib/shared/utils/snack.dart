import 'package:flutter/material.dart';

/// A short confirmation for an action that changed something, shown above the player bar.
///
/// Errors stay on the page they belong to: a message that has to be read and maybe retried
/// should not disappear after three seconds. Successes are different — the bar already shows
/// the new state, and a toast is enough to say that the tap worked.
void showAppSnack(
  BuildContext context,
  String message, {
  SnackBarAction? action,
}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;

  // The player bar and the phone's navigation are inside the page's Scaffold, not its
  // bottomNavigationBar, so the floating snack would sit on top of them without this gap.
  final phone = MediaQuery.sizeOf(context).width < 800;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        action: action,
        duration: const Duration(seconds: 3),
        // A test that pumps a screen without the app theme would otherwise get the fixed
        // behaviour, and a margin is only valid with the floating one.
        behavior: SnackBarBehavior.floating,
        margin: EdgeInsets.fromLTRB(16, 0, 16, phone ? 132 : 92),
      ),
    );
}
