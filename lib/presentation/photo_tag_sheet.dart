import 'dart:io';

import 'package:flutter/material.dart';

import '../services/photo_tags.dart';
import '../theme/app_theme.dart';

/// Bottom sheet to tag one photo: garbage types (several) and cleanliness
/// (one). Returns the new tags, or null when skipped / closed. Landmarks
/// have their own photos and sheet (landmark_sheet.dart).
///
/// [readOnly] shows the tags without editing (submitted surveys).
Future<PhotoTags?> showPhotoTagSheet(
  BuildContext context, {
  required String photoPath,
  required PhotoTags initial,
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
      title: title,
      readOnly: readOnly,
    ),
  );
}

class _PhotoTagSheet extends StatefulWidget {
  const _PhotoTagSheet({
    required this.photoPath,
    required this.initial,
    required this.title,
    required this.readOnly,
  });

  final String photoPath;

  final PhotoTags initial;

  final String title;

  final bool readOnly;

  @override
  State<_PhotoTagSheet> createState() => _PhotoTagSheetState();
}

class _PhotoTagSheetState extends State<_PhotoTagSheet> {
  late final Set<String> _types = {...widget.initial.garbageTypes};

  late String? _cleanliness = widget.initial.cleanliness;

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
        // Landmark text from v1.8.25-1.8.26 is kept as it was.
        landmark: widget.initial.landmark,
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
                    borderRadius: BorderRadius.circular(16),
                    child: Image.file(
                      File(widget.photoPath),
                      width: 72,
                      height: 72,
                      cacheWidth: 216,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Container(
                        width: 72,
                        height: 72,
                        color: colors.surfaceContainerHighest,
                        child: const Icon(Icons.broken_image_outlined),
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(widget.title, style: theme.textTheme.titleLarge),
                        if (!ro)
                          Text(
                            'Optional · Skip to tag it later',
                            style: TextStyle(
                              color: colors.onSurfaceVariant,
                              fontSize: 13,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),

              label('Garbage type', ro ? null : 'select all that apply'),
              GarbageTypeChips(
                selected: _types,
                onChanged: ro ? null : (types) => setState(() {}),
              ),

              label('Cleanliness', ro ? null : 'in this photo'),
              CleanlinessChips(
                selected: _cleanliness,
                onChanged: ro ? null : (c) => setState(() => _cleanliness = c),
              ),

              // Landmark text saved by v1.8.25-1.8.26 (read-only now).
              if (widget.initial.landmark.trim().isNotEmpty) ...[
                label('Landmark'),
                Row(
                  children: [
                    Icon(Icons.place_outlined, color: colors.onSurfaceVariant),
                    const SizedBox(width: 8),
                    Expanded(child: Text(widget.initial.landmark.trim())),
                  ],
                ),
              ],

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

/// Colour of each garbage-type tag (also usable elsewhere in the app).
Color garbageTypeColor(String type) => switch (type) {
  PhotoTags.clean => const Color(0xFF2E9E50), // green
  'Plastic' => const Color(0xFF2F6FDB), // blue
  'Paper' => const Color(0xFFC28A00), // amber
  'Glass' => const Color(0xFF00897B), // teal
  'Metal' => const Color(0xFF607D8B), // steel grey
  'Organic/Food' => const Color(0xFF8D6E63), // brown
  'Construction/Debris' => const Color(0xFFE67E22), // orange
  'E-waste' => const Color(0xFF8E44AD), // purple
  'Cloth' => const Color(0xFFC2185B), // pink
  _ => const Color(0xFF757575), // Other: grey
};

/// Garbage-type chips (several can be selected), each in its type's colour.
/// "Clean" excludes the other types. Changes [selected] in place, then calls
/// [onChanged]; null [onChanged] makes them read-only.
class GarbageTypeChips extends StatelessWidget {
  const GarbageTypeChips({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  final Set<String> selected;

  final ValueChanged<Set<String>>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final type in PhotoTags.garbageTypeOptions)
          _chip(type, selected.contains(type)),
      ],
    );
  }

  Widget _chip(String type, bool isSelected) {
    final color = garbageTypeColor(type);
    return FilterChip(
      // A coloured dot, or a tinted chip with a coloured border when selected.
      avatar: isSelected
          ? null
          : CircleAvatar(radius: 6, backgroundColor: color),
      label: Text(type),
      selected: isSelected,
      showCheckmark: true,
      checkmarkColor: color,
      selectedColor: color.withValues(alpha: 0.22),
      side: BorderSide(
        color: isSelected ? color : color.withValues(alpha: 0.45),
        width: isSelected ? 1.6 : 1,
      ),
      labelStyle: isSelected
          ? TextStyle(fontWeight: FontWeight.w700, color: color)
          : null,
      onSelected: onChanged == null
          ? null
          : (on) {
              if (!on) {
                selected.remove(type);
              } else if (type == PhotoTags.clean) {
                // Clean = no garbage: clears the other types.
                selected
                  ..clear()
                  ..add(type);
              } else {
                selected
                  ..remove(PhotoTags.clean)
                  ..add(type);
              }
              onChanged!(selected);
            },
    );
  }
}

/// Cleanliness choice (one of [PhotoTags.cleanlinessOptions], or none);
/// null [onChanged] makes it read-only.
class CleanlinessChips extends StatelessWidget {
  const CleanlinessChips({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  final String? selected;

  final ValueChanged<String?>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final c in PhotoTags.cleanlinessOptions)
          Builder(
            builder: (context) {
              // Same green / amber / red as the map and the dashboard.
              final color = AppTheme.cleanliness(c);
              final on = selected == c;
              return ChoiceChip(
                avatar: on
                    ? null
                    : CircleAvatar(radius: 6, backgroundColor: color),
                label: Text(c),
                selected: on,
                showCheckmark: true,
                checkmarkColor: Colors.white,
                selectedColor: color,
                side: BorderSide(
                  color: on ? color : color.withValues(alpha: 0.45),
                ),
                labelStyle: on
                    ? const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      )
                    : null,
                onSelected: onChanged == null
                    ? null
                    : (v) => onChanged!(v ? c : null),
              );
            },
          ),
      ],
    );
  }
}
