import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../backup/backup_service.dart' show appVersion;
import '../../strings.dart';
import '../money/money_widgets.dart';
import '../providers.dart';
import '../theme.dart';

/// A small "about" box at the bottom of the settings: the product name, the
/// version, and the owner's contact lines as plain selectable text. The
/// contact label and lines are left out when the program was built with none.
class AboutSection extends ConsumerWidget {
  const AboutSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.sign;
    final contact = ref.watch(ownerContactProvider);
    return Container(
      key: const ValueKey('about-section'),
      color: t.pa,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(S.aboutTitle, style: displayStyle(t.ink, 28)),
          const SizedBox(height: 4),
          Text(
            S.aboutVersion(S.appName, appVersion),
            key: const ValueKey('about-version'),
            style: boldStyle(t.ink, 17),
          ),
          if (contact.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              S.aboutContact,
              key: const ValueKey('about-contact-label'),
              style: boldStyle(t.ink, 17),
            ),
            for (var i = 0; i < contact.length; i++)
              SelectableText(
                contact[i],
                key: ValueKey('about-contact-$i'),
                style: boldStyle(t.ink, 18),
              ),
          ],
        ],
      ),
    );
  }
}
