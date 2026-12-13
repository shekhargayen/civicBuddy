import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';

import '../services/update_service.dart';
import 'widgets/ui_kit.dart';

/// Checks GitHub for a newer release and, if there is one, offers to
/// download and install it.
///
/// The automatic check at startup stays silent otherwise; with [manual]
/// (the About screen's button) the user is also told when they are up to
/// date or the check failed.
Future<void> checkForAppUpdate(
  BuildContext context, {
  bool manual = false,
}) async {
  final updateInfo = await UpdateService.checkForUpdate();

  if (!context.mounted) return;

  if (updateInfo == null || !updateInfo.updateAvailable) {
    if (manual) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            updateInfo == null
                ? (UpdateService.isSupported
                      ? 'Could not check for updates. Check your internet '
                            'connection and try again.'
                      : 'Updates are only available in the Android app.')
                : 'You are on the latest version '
                      '(v${updateInfo.currentVersion}).',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
    return;
  }

  final shouldUpdate = await showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    // Like the old dialog: answer with Later or Update now.
    isDismissible: false,
    enableDrag: false,
    builder: (_) => UpdateOfferSheet(info: updateInfo),
  );

  if (shouldUpdate == true && context.mounted) {
    await _downloadAndInstallUpdate(context, updateInfo);
  }
}

/// "What’s new": the changes of every version the user skipped, newest
/// first, in a scrollable box. Updating once installs all of them. Falls
/// back to the latest release's notes when the list could not be read.
List<Widget> _whatsNew(UpdateInfo info, ColorScheme colors) {
  final versions = info.skipped.where((v) => v.changes.isNotEmpty).toList();
  if (versions.isEmpty && info.releaseNotes.isEmpty) return const [];

  final behind = info.skipped.length;
  final lineStyle = TextStyle(fontSize: 13, color: colors.onSurfaceVariant);

  final Widget body = versions.isEmpty
      ? Text(_plainReleaseNotes(info.releaseNotes), style: lineStyle)
      : Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final v in versions) ...[
              if (behind > 1)
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 2),
                  child: Text(
                    'v${v.version}',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: colors.primary,
                    ),
                  ),
                ),
              for (final change in v.changes)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text('• $change', style: lineStyle),
                ),
            ],
          ],
        );

  return [
    const SizedBox(height: 20),
    Align(
      alignment: Alignment.centerLeft,
      child: Text(
        behind > 1
            ? 'What’s new since v${info.currentVersion} ($behind versions)'
            : 'What’s new',
        style: TextStyle(fontWeight: FontWeight.bold, color: colors.onSurface),
      ),
    ),
    if (behind > 1)
      Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(
            'One update installs all of them.',
            style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
          ),
        ),
      ),
    const SizedBox(height: 8),
    Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 220),
        child: SingleChildScrollView(
          child: Align(alignment: Alignment.centerLeft, child: body),
        ),
      ),
    ),
  ];
}

/// GitHub release notes are Markdown; show them as plain text, skipping
/// headings (the dialog already has its own title).
String _plainReleaseNotes(String markdown) {
  return markdown
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty && !line.startsWith('#'))
      .map(
        (line) => line
            .replaceFirst(RegExp(r'^[-*]\s+'), '• ')
            .replaceAll(RegExp(r'\*\*|__|`'), ''),
      )
      .join('\n');
}

Future<void> _downloadAndInstallUpdate(
  BuildContext context,
  UpdateInfo updateInfo,
) async {
  final progress = ValueNotifier<double>(0);
  final navigator = Navigator.of(context, rootNavigator: true);
  final messenger = ScaffoldMessenger.of(context);

  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) {
      return PopScope(
        canPop: false,
        child: UpdateDownloadDialog(
          version: updateInfo.latestVersion,
          progress: progress,
        ),
      );
    },
  );

  try {
    final apkFile = await UpdateService.downloadApk(
      updateInfo.downloadUrl,
      onProgress: (received, total) {
        if (total > 0) {
          progress.value = received / total;
        }
      },
    );

    // Close download dialog.
    navigator.pop();

    // Open Android APK installer.
    final result = await OpenFilex.open(
      apkFile.path,
      type: 'application/vnd.android.package-archive',
    );

    if (result.type != ResultType.done) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('Could not open installer: ${result.message}'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  } catch (e) {
    // Close download dialog.
    navigator.pop();

    messenger.showSnackBar(
      SnackBar(
        content: Text(
          'Update failed: ${e.toString().replaceFirst('Exception: ', '')}',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}

/// The "Update available" sheet: versions, what's new, Later / Update now
/// (pops false / true).
class UpdateOfferSheet extends StatelessWidget {
  const UpdateOfferSheet({super.key, required this.info});

  final UpdateInfo info;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
          maxWidth: 640,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const AppLogo(size: 56, shadow: true),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Update available',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 4),
                        Text.rich(
                          TextSpan(
                            style: TextStyle(
                              color: colorScheme.onSurfaceVariant,
                              fontWeight: FontWeight.w600,
                            ),
                            children: [
                              TextSpan(text: 'v${info.currentVersion}  →  '),
                              TextSpan(
                                text: 'v${info.latestVersion}',
                                style: TextStyle(
                                  color: colorScheme.primary,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              ..._whatsNew(info, colorScheme),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Later'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: FilledButton.icon(
                      onPressed: () => Navigator.pop(context, true),
                      icon: const Icon(Icons.download_rounded),
                      label: const Text('Update now'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Center(
                child: Text(
                  'Your surveys, drafts and login are kept.',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Downloading Update" with the progress bar (0 = not started yet).
class UpdateDownloadDialog extends StatelessWidget {
  const UpdateDownloadDialog({
    super.key,
    required this.version,
    required this.progress,
  });

  final String version;

  final ValueListenable<double> progress;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      icon: const AppLogo(size: 56),
      title: const Text(
        'Downloading Update',
        textAlign: TextAlign.center,
        style: TextStyle(fontWeight: FontWeight.bold),
      ),
      content: ValueListenableBuilder<double>(
        valueListenable: progress,
        builder: (context, value, _) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Downloading v$version...', textAlign: TextAlign.center),
              const SizedBox(height: 20),
              LinearProgressIndicator(
                value: value > 0 ? value : null,
                minHeight: 10,
                borderRadius: BorderRadius.circular(5),
              ),
              const SizedBox(height: 12),
              Text(
                value > 0
                    ? '${(value * 100).toStringAsFixed(0)}%'
                    : 'Starting download...',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ],
          );
        },
      ),
    );
  }
}
