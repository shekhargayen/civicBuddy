import 'dart:io';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../services/location_service.dart';
import '../services/photo_tags.dart';
import 'location_prompt.dart';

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

  bool _locating = false;

  @override
  void dispose() {
    _landmark.dispose();
    super.dispose();
  }

  /// Fills the landmark with the area name of where the phone is now.
  Future<void> _useCurrentArea() async {
    if (_locating) return;
    setState(() => _locating = true);
    final messenger = ScaffoldMessenger.of(context);

    try {
      if (!await ensureLocationReady(context)) return;

      Position position;
      try {
        // A quick fix is enough for an area name.
        position = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 15),
          ),
        );
      } catch (_) {
        final last = await Geolocator.getLastKnownPosition();
        if (last == null) rethrow;
        position = last;
      }

      final area = await LocationService().getAreaName(
        latitude: position.latitude,
        longitude: position.longitude,
      );
      if (!mounted) return;

      if (area == unknownArea) {
        messenger.showSnackBar(
          const SnackBar(
            content: Text(
              'Could not find the area name. Try again in a moment.',
            ),
          ),
        );
        return;
      }
      _landmark.text = area;
      _landmark.selection = TextSelection.collapsed(offset: area.length);
    } catch (_) {
      if (mounted) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Could not get your current location.')),
        );
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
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

  /// A garbage-type chip in that type's colour: a coloured dot, and a
  /// tinted chip with a coloured border when selected.
  Widget _garbageChip(
    String type, {
    required bool selected,
    required ValueChanged<bool>? onSelected,
  }) {
    final color = garbageTypeColor(type);
    return FilterChip(
      avatar: selected ? null : CircleAvatar(radius: 6, backgroundColor: color),
      label: Text(type),
      selected: selected,
      showCheckmark: true,
      checkmarkColor: color,
      selectedColor: color.withValues(alpha: 0.22),
      side: BorderSide(
        color: selected ? color : color.withValues(alpha: 0.45),
        width: selected ? 1.6 : 1,
      ),
      labelStyle: selected
          ? TextStyle(fontWeight: FontWeight.w700, color: color)
          : null,
      onSelected: onSelected,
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
                    _garbageChip(
                      t,
                      selected: _types.contains(t),
                      onSelected: ro
                          ? null
                          : (on) => setState(() {
                              if (!on) {
                                _types.remove(t);
                              } else if (t == PhotoTags.clean) {
                                // Clean = no garbage: clears the other types.
                                _types
                                  ..clear()
                                  ..add(t);
                              } else {
                                _types
                                  ..remove(PhotoTags.clean)
                                  ..add(t);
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
                decoration: InputDecoration(
                  hintText: 'e.g. near 8B bus stand',
                  prefixIcon: const Icon(Icons.place_outlined),
                  border: const OutlineInputBorder(),
                  // Fill in the area name of the current location.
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
                          tooltip: 'Use current area',
                          icon: const Icon(Icons.my_location),
                          onPressed: _useCurrentArea,
                        ),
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
