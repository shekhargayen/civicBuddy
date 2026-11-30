import 'dart:io';

import 'package:flutter/material.dart';

import '../services/photo_tags.dart';

/// Bottom sheet to tag one photo: garbage types (several), cleanliness (one)
/// and a landmark. Returns the new tags, or null when skipped / closed.
///
/// [readOnly] shows the tags without editing (submitted surveys).
Future<PhotoTags?> showPhotoTagSheet(
  BuildContext context, {
  required String photoPath,
  required PhotoTags initial,
  String defaultLandmark = '',
  String title = 'Tag this photo',
  bool readOnly = false,
}) {
  return showModalBottomSheet<PhotoTags>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _PhotoTagSheet(
      photoPath: photoPath,
      initial: initial,
      defaultLandmark: defaultLandmark,
      title: title,
      readOnly: readOnly,
    ),
  );
}

class _PhotoTagSheet extends StatefulWidget {
  const _PhotoTagSheet({
    required this.photoPath,
    required this.initial,
    required this.defaultLandmark,
    required this.title,
    required this.readOnly,
  });

  final String photoPath;

  final PhotoTags initial;

  final String defaultLandmark;

  final String title;

  final bool readOnly;

  @override
  State<_PhotoTagSheet> createState() => _PhotoTagSheetState();
}

class _PhotoTagSheetState extends State<_PhotoTagSheet> {
  late final Set<String> _types = {...widget.initial.garbageTypes};

  late String? _cleanliness = widget.initial.cleanliness;

  // An untagged photo starts with the point's area as its landmark.
  late final TextEditingController _landmark = TextEditingController(
    text: widget.initial.landmark.isNotEmpty
        ? widget.initial.landmark
        : widget.defaultLandmark,
  );

  @override
  void dispose() {
    _landmark.dispose();
    super.dispose();
  }

  void _save() {
    Navigator.pop(
      context,
      PhotoTags(
        // Keep the options' order, whatever order they were tapped in.
        garbageTypes: [
          for (final t in PhotoTags.garbageTypeOptions)
            if (_types.contains(t)) t,
        ],
        cleanliness: _cleanliness,
        landmark: _landmark.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final ro = widget.readOnly;

    Widget label(String text, [String? hint]) => Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 8),
      child: Text.rich(
        TextSpan(
          text: text,
          style: const TextStyle(fontWeight: FontWeight.w700),
          children: [
            if (hint != null)
              TextSpan(
                text: '  $hint',
                style: TextStyle(
                  fontWeight: FontWeight.w400,
                  color: colors.onSurfaceVariant,
                  fontSize: 12.5,
                ),
              ),
          ],
        ),
      ),
    );

    return Padding(
      // Keep the landmark field above the keyboard.
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.file(
                      File(widget.photoPath),
                      width: 64,
                      height: 64,
                      cacheWidth: 192,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Container(
                        width: 64,
                        height: 64,
                        color: colors.surfaceContainerHighest,
                        child: const Icon(Icons.broken_image_outlined),
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      widget.title,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),

              label('Garbage type', ro ? null : 'select all that apply'),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final t in PhotoTags.garbageTypeOptions)
                    FilterChip(
                      label: Text(t),
                      selected: _types.contains(t),
                      onSelected: ro
                          ? null
                          : (on) => setState(() {
                              if (on) {
                                _types.add(t);
                              } else {
                                _types.remove(t);
                              }
                            }),
                    ),
                ],
              ),

              label('Cleanliness', ro ? null : 'in this photo'),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final c in PhotoTags.cleanlinessOptions)
                    ChoiceChip(
                      label: Text(c),
                      selected: _cleanliness == c,
                      onSelected: ro
                          ? null
                          : (on) =>
                                setState(() => _cleanliness = on ? c : null),
                    ),
                ],
              ),

              label('Landmark'),
              TextField(
                controller: _landmark,
                readOnly: ro,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  hintText: 'e.g. near 8B bus stand',
                  prefixIcon: Icon(Icons.place_outlined),
                  border: OutlineInputBorder(),
                ),
              ),

              const SizedBox(height: 20),
              if (ro)
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Close'),
                  ),
                )
              else
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Skip'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _save,
                        icon: const Icon(Icons.sell_outlined),
                        label: const Text('Save tags'),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}
