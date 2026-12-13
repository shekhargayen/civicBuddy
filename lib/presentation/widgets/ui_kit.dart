import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/auth_service.dart';
import '../../theme/app_theme.dart';

/// Shared building blocks of the CivicBuddy UI.

// ---------------------------------------------------------------------------
// Motion
// ---------------------------------------------------------------------------

/// Fades and slides its child up a little when it first appears. [index]
/// staggers items of a list so they arrive one after another.
class FadeSlideIn extends StatefulWidget {
  const FadeSlideIn({
    super.key,
    required this.child,
    this.index = 0,
    this.offset = 18,
  });

  final Widget child;

  final int index;

  /// Start position, in logical pixels below the final one.
  final double offset;

  @override
  State<FadeSlideIn> createState() => _FadeSlideInState();
}

class _FadeSlideInState extends State<FadeSlideIn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );

  late final Animation<double> _curve = CurvedAnimation(
    parent: _controller,
    curve: AppTheme.curve,
  );

  Timer? _delay;

  @override
  void initState() {
    super.initState();
    // At most ~0.3 s of stagger, however long the list is.
    final steps = widget.index.clamp(0, 7);
    if (steps == 0) {
      _controller.forward();
    } else {
      _delay = Timer(
        Duration(milliseconds: 45 * steps),
        () => _controller.forward(),
      );
    }
  }

  @override
  void dispose() {
    // Cancelled so a closed screen leaves nothing running.
    _delay?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // No motion when the user asked the system to reduce animations.
    if (MediaQuery.of(context).disableAnimations) return widget.child;

    return AnimatedBuilder(
      animation: _curve,
      builder: (context, child) => Opacity(
        opacity: _curve.value,
        child: Transform.translate(
          offset: Offset(0, widget.offset * (1 - _curve.value)),
          child: child,
        ),
      ),
      child: widget.child,
    );
  }
}

/// Shrinks slightly while pressed, for a tactile feel on cards and tiles.
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.child,
    required this.onTap,
    this.borderRadius = 20,
  });

  final Widget child;

  final VoidCallback? onTap;

  final double borderRadius;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  void _set(bool down) {
    if (widget.onTap != null && down != _down) setState(() => _down = down);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedScale(
      scale: _down ? 0.97 : 1,
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOut,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(widget.borderRadius),
          onTap: widget.onTap,
          onTapDown: (_) => _set(true),
          onTapUp: (_) => _set(false),
          onTapCancel: () => _set(false),
          child: widget.child,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Layout
// ---------------------------------------------------------------------------

/// Widest a phone-style column of content gets. On big phones, foldables
/// and tablets the content stays centred at this width instead of
/// stretching edge to edge.
const double kMaxContentWidth = 640;

/// Centres [child] and limits it to [kMaxContentWidth].
class ResponsiveCenter extends StatelessWidget {
  const ResponsiveCenter({
    super.key,
    required this.child,
    this.maxWidth = kMaxContentWidth,
  });

  final Widget child;

  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    );
  }
}

/// Horizontal padding that keeps a list at most [kMaxContentWidth] wide and
/// centred, so a full-width scroll view still scrolls from the screen edge.
EdgeInsets responsivePadding(
  BuildContext context, {
  double horizontal = 16,
  double top = 16,
  double bottom = 24,
}) {
  final width = MediaQuery.sizeOf(context).width;
  final side = width > kMaxContentWidth + horizontal * 2
      ? (width - kMaxContentWidth) / 2
      : horizontal;
  return EdgeInsets.fromLTRB(side, top, side, bottom);
}

// ---------------------------------------------------------------------------
// Small pieces
// ---------------------------------------------------------------------------

/// Upper-case section heading ("YOUR WORKSPACE").
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key, this.trailing});

  final String text;

  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 10, top: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text.toUpperCase(),
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.1,
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// Rounded square with an icon, used at the start of rows and tiles.
class IconBadge extends StatelessWidget {
  const IconBadge(
    this.icon, {
    super.key,
    this.color,
    this.background,
    this.size = 44,
  });

  final IconData icon;

  final Color? color;

  final Color? background;

  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: background ?? colors.primaryContainer,
        borderRadius: BorderRadius.circular(size * 0.32),
      ),
      child: Icon(icon, color: color ?? colors.primary, size: size * 0.5),
    );
  }
}

/// Small coloured label ("Very Dirty", "Queued", "GPS ✓").
class StatusPill extends StatelessWidget {
  const StatusPill(this.label, {super.key, required this.color, this.icon});

  final String label;

  final Color color;

  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: dark ? 0.22 : 0.13),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              color: dark ? Color.lerp(color, Colors.white, 0.35) : color,
            ),
          ),
        ],
      ),
    );
  }
}

/// Icon in a soft circle, a title, a line of text and an optional button:
/// for empty lists and errors.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.actionIcon,
    this.onAction,
  });

  final IconData icon;

  final String title;

  final String message;

  final String? actionLabel;

  final IconData? actionIcon;

  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: FadeSlideIn(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 96,
                height: 96,
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 44, color: colors.primary),
              ),
              const SizedBox(height: 20),
              Text(
                title,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: TextStyle(color: colors.onSurfaceVariant, height: 1.45),
              ),
              if (actionLabel != null && onAction != null) ...[
                const SizedBox(height: 22),
                FilledButton.icon(
                  onPressed: onAction,
                  icon: Icon(actionIcon ?? Icons.arrow_forward_rounded),
                  label: Text(actionLabel!),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Bar for the bottom of a screen with its main button(s), above the
/// system navigation bar.
class BottomActionBar extends StatelessWidget {
  const BottomActionBar({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.outlineVariant)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(mainAxisSize: MainAxisSize.min, children: children),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Dialogs
// ---------------------------------------------------------------------------

/// "Are you sure?" dialog. Returns true when confirmed.
Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  IconData icon = Icons.help_outline_rounded,
  bool destructive = false,
  String cancelLabel = 'Cancel',
  Widget? extra,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      final colors = Theme.of(ctx).colorScheme;
      final accent = destructive ? colors.error : colors.primary;
      return AlertDialog(
        icon: Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            color: destructive
                ? colors.errorContainer
                : colors.primaryContainer,
            shape: BoxShape.circle,
          ),
          child: Icon(icon, color: accent, size: 30),
        ),
        title: Text(title, textAlign: TextAlign.center),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ?extra,
            if (extra != null) const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(color: colors.onSurfaceVariant, height: 1.45),
            ),
          ],
        ),
        actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        actions: [
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(cancelLabel),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  style: destructive
                      ? FilledButton.styleFrom(
                          backgroundColor: colors.error,
                          foregroundColor: colors.onError,
                        )
                      : null,
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(confirmLabel),
                ),
              ),
            ],
          ),
        ],
      );
    },
  );
  return result ?? false;
}

// ---------------------------------------------------------------------------
// Signed-in user
// ---------------------------------------------------------------------------

/// Name, email and Google photo of the signed-in user.
class CurrentUser {
  CurrentUser._(this.name, this.email, this.photoUrl);

  factory CurrentUser.load() {
    final user = AuthService.getCurrentUser();
    final metadata = user?.userMetadata ?? const <String, dynamic>{};
    final email = user?.email?.trim() ?? '';
    final name =
        (metadata['name'] ??
                metadata['full_name'] ??
                metadata['display_name'] ??
                '')
            .toString()
            .trim();
    final photo = (metadata['avatar_url'] ?? metadata['picture'] ?? '')
        .toString()
        .trim();
    return CurrentUser._(
      name.isNotEmpty
          ? name
          : (email.isNotEmpty ? email.split('@').first : 'Surveyor'),
      email,
      photo.isEmpty ? null : photo,
    );
  }

  final String name;

  final String email;

  final String? photoUrl;

  String get firstName => name.split(RegExp(r'\s+')).first;

  String get initials {
    final parts = name
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return 'U';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }
}

/// Google photo of [user], with their initials underneath while it loads
/// or if it fails.
class UserAvatar extends StatelessWidget {
  const UserAvatar({super.key, required this.user, this.radius = 20});

  final CurrentUser user;

  final double radius;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final photo = user.photoUrl;
    return CircleAvatar(
      radius: radius,
      backgroundColor: colors.primary,
      foregroundImage: photo == null ? null : NetworkImage(photo),
      onForegroundImageError: photo == null ? null : (_, _) {},
      child: Text(
        user.initials,
        style: TextStyle(
          color: colors.onPrimary,
          fontWeight: FontWeight.w800,
          fontSize: radius * 0.75,
        ),
      ),
    );
  }
}

/// The CivicBuddy logo with rounded corners.
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.size = 40, this.shadow = false});

  final double size;

  final bool shadow;

  @override
  Widget build(BuildContext context) {
    // Always a square of [size], centred: a parent that stretches its child
    // (e.g. AlertDialog's icon slot) would otherwise widen the logo and crop
    // it to a strip. The 1.0 factors keep it from growing anywhere else.
    return Center(widthFactor: 1, heightFactor: 1, child: _logo());
  }

  Widget _logo() {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.28),
        boxShadow: shadow
            ? const [
                BoxShadow(
                  color: Color(0x33000000),
                  blurRadius: 18,
                  offset: Offset(0, 8),
                ),
              ]
            : null,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.28),
        child: Image.asset(
          'assets/icon/app_icon.png',
          width: size,
          height: size,
          fit: BoxFit.cover,
          cacheWidth: (size * 3).round(),
        ),
      ),
    );
  }
}

/// Relative date text: "Today 09:41", "Yesterday 17:10", "3 Dec 2026".
String friendlyDate(Object? value, {bool withTime = true}) {
  final date = value is DateTime
      ? value.toLocal()
      : DateTime.tryParse(value?.toString() ?? '')?.toLocal();
  if (date == null) return '—';

  String two(int n) => n.toString().padLeft(2, '0');
  final time = '${two(date.hour)}:${two(date.minute)}';
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(date.year, date.month, date.day);
  final diff = today.difference(day).inDays;

  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  final String label;
  if (diff == 0) {
    label = 'Today';
  } else if (diff == 1) {
    label = 'Yesterday';
  } else {
    label =
        '${date.day} ${months[date.month - 1]}'
        '${date.year == now.year ? '' : ' ${date.year}'}';
  }
  return withTime ? '$label · $time' : label;
}

String plural(int count, String word) => '$count $word${count == 1 ? '' : 's'}';
