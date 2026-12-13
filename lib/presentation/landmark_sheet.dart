import 'dart:io';

import 'package:flutter/material.dart';

import '../services/landmark_tags.dart';
import '../services/photo_tags.dart';
import 'location_prompt.dart';
import 'photo_tag_sheet.dart';

/// Bottom sheet to tag a landmark photo: its name (with a button that fills
/// in the current area) and its type. Returns the tags, or null when
/// skipped / closed. [readOnly] only shows them (submitted surveys).
Future<LandmarkTags?> showLandmarkSheet(
  BuildContext context, {
  required String photoPath,
  required LandmarkTags initial,
  String title = 'Landmark',
  bool readOnly = false,
}) {
  return showModalBottomSheet<LandmarkTags>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _LandmarkSheet(
      photoPath: photoPath,
      initial: initial,
      title: title,
      readOnly: readOnly,
    ),
  );
}

class _LandmarkSheet extends StatefulWidget {
  const _LandmarkSheet({
    required this.photoPath,
    required this.initial,
    required this.title,
    required this.readOnly,
  });

  final String photoPath;

  final LandmarkTags initial;

  final String title;

  final bool readOnly;

  @override
  State<_LandmarkSheet> createState() => _LandmarkSheetState();
}

class _LandmarkSheetState extends State<_LandmarkSheet> {
  late final TextEditingController _name = TextEditingController(
    text: widget.initial.name,
  );

  late String? _type = widget.initial.type;

  late final Set<String> _garbageTypes = {...widget.initial.garbageTypes};

  late String? _cleanliness = widget.initial.cleanliness;

  bool _locating = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _useCurrentArea() async {
    if (_locating) return;
    setState(() => _locating = true);
    final area = await currentAreaName(context);
    if (!mounted) return;
    setState(() => _locating = false);
    if (area == null) return;
    // Keep what was typed, e.g. "8B bus stand, Jadavpur".
    final typed = _name.text.trim();
    _name.text = typed.isEmpty ? area : '$typed, $area';
    _name.selection = TextSelection.collapsed(offset: _name.text.length);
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
      // Keep the name field above the keyboard.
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
                            'Optional · name, type and cleanliness',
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

              label('Landmark name'),
              TextField(
                controller: _name,
                readOnly: ro,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  hintText: 'e.g. 8B bus stand',
                  prefixIcon: const Icon(Icons.place_outlined),
                  suffixIcon: ro
                      ? null
                      : _locating
                      ? const Padding(
                          padding: EdgeInsets.all(14),
                          child: SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : IconButton(
                          tooltip: 'Add current area',
                          icon: const Icon(Icons.my_location),
                          onPressed: _useCurrentArea,
                        ),
                ),
              ),

              label('Landmark type'),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final t in LandmarkTags.typeOptions)
                    ChoiceChip(
                      label: Text(t),
                      selected: _type == t,
                      onSelected: ro
                          ? null
                          : (on) => setState(() => _type = on ? t : null),
                    ),
                ],
              ),

              label('Garbage type', ro ? null : 'select all that apply'),
              GarbageTypeChips(
                selected: _garbageTypes,
                onChanged: ro ? null : (_) => setState(() {}),
              ),

              label('Cleanliness', ro ? null : 'around the landmark'),
              CleanlinessChips(
                selected: _cleanliness,
                onChanged: ro ? null : (c) => setState(() => _cleanliness = c),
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
                        onPressed: () => Navigator.pop(
                          context,
                          LandmarkTags(
                            name: _name.text.trim(),
                            type: _type,
                            // Keep the options' order.
                            garbageTypes: [
                              for (final t in PhotoTags.garbageTypeOptions)
                                if (_garbageTypes.contains(t)) t,
                            ],
                            cleanliness: _cleanliness,
                          ),
                        ),
                        icon: const Icon(Icons.save_outlined),
                        label: const Text('Save landmark'),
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
