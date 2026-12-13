import 'package:flutter/material.dart';

import '../../services/update_service.dart';
import 'ui_kit.dart';

/// A release's version, date and change list, as plain text with bullets.
class ReleaseNotesView extends StatelessWidget {
  const ReleaseNotesView(this.note, {super.key});

  final ReleaseNote note;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            StatusPill(
              'Version ${note.version}',
              color: colors.primary,
              icon: Icons.new_releases_outlined,
            ),
            if (note.publishedAt != null)
              Text(
                'Released ${friendlyDate(note.publishedAt, withTime: false)}',
                style: TextStyle(
                  fontSize: 12.5,
                  color: colors.onSurfaceVariant,
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (note.changes.isEmpty)
          Text(
            'Bug fixes and improvements.',
            style: TextStyle(color: colors.onSurfaceVariant),
          )
        else
          for (final line in note.changes)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 7, right: 10),
                    child: Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: colors.primary,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(line, style: const TextStyle(height: 1.4)),
                  ),
                ],
              ),
            ),
      ],
    );
  }
}
