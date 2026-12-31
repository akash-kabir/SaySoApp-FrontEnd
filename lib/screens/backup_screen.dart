import 'dart:io';
import 'package:flutter/cupertino.dart';
import 'package:sayso_app/core/theme/app_colors.dart' show BuildContextColors;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import '../services/backup/backup_models.dart';
import '../services/backup/backup_service.dart';
import '../services/backup/device_backup_store.dart';
import '../services/storage/storage_service.dart';
import '../features/chat/presentation/providers/conversations_provider.dart';
import '../features/chat/presentation/providers/groups_provider.dart';

bool shouldOfferRestore() {
  final owner = StorageService.historyOwner;
  if (!Platform.isAndroid ||
      owner.isEmpty ||
      StorageService.userPrefsBox.get('skip_initial_restore_gate') == true ||
      StorageService.userPrefsBox.get('restore_offered_$owner') == true) {
    return false;
  }
  final repo = StorageService.historyRepository;
  return ['direct', 'group'].every(
    (kind) =>
        !repo.threads(owner, kind).any((id) => repo.count(owner, kind, id) > 0),
  );
}

/// Covers returning users whose login skips the permission wizard.
class RestoreGate extends StatefulWidget {
  const RestoreGate({super.key, required this.home});
  final Widget home;
  @override
  State<RestoreGate> createState() => _GateState();
}

class _GateState extends State<RestoreGate> {
  late bool offer = shouldOfferRestore();
  @override
  Widget build(BuildContext context) => offer
      ? BackupScreen(
          onFinish: () {
            if (mounted) setState(() => offer = false);
          },
        )
      : widget.home;
}

class BackupScreen extends ConsumerStatefulWidget {
  const BackupScreen({super.key, this.onFinish});
  final VoidCallback? onFinish;
  @override
  ConsumerState<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends ConsumerState<BackupScreen> {
  static const channel = MethodChannel('sayso/archives');
  late final String owner = StorageService.historyOwner;
  bool photos = true, videos = false, voice = true, failed = false;
  bool documents = true;
  String? progress, notice;
  bool get setup => widget.onFinish != null;
  bool get busy => progress != null;
  void _check() {
    if (!mounted || owner.isEmpty || StorageService.historyOwner != owner) {
      throw BackupException(
        'session',
        'Your account changed. Open backup again.',
      );
    }
  }

  void _step(String text) {
    _check();
    setState(() => progress = text);
  }

  Future<void> _run(Future<void> Function() work) async {
    if (busy) return;
    setState(() {
      failed = false;
      notice = null;
      progress = 'Preparing…';
    });
    try {
      await work();
    } catch (e) {
      failed = true;
      assert(() {
        debugPrint('Backup failed at $progress (${e.runtimeType})');
        return true;
      }());
      notice = e is BackupException
          ? switch (e.code) {
              'account_mismatch' =>
                'This backup belongs to another Sayso account.',
              'identity' ||
              'changed' ||
              'busy' ||
              'empty' ||
              'space' => e.message,
              _ =>
                'Sayso couldn’t verify the backup. Check the password or recovery key and file.',
            }
          : e is PlatformException
          ? 'File transfer was interrupted. Check available storage and try again.'
          : e is FileSystemException
          ? 'Couldn’t finish the backup operation. Check file access and free space.'
          : 'Couldn’t finish the backup operation. Please try again.';
      if (StorageService.restoreJournal?.containsKey('decision') == true) {
        notice =
            'Restore is pending. Keep your app data and restart Sayso to resume.';
      }
    } finally {
      if (mounted) setState(() => progress = null);
    }
  }

  Future<void> _finish() async {
    _check();
    await StorageService.userPrefsBox.put('restore_offered_$owner', true);
    if (mounted) widget.onFinish?.call();
  }

  Future<File> _temp() async {
    final dir = Directory(
      '${(await getTemporaryDirectory()).path}/sayso_archives',
    );
    await dir.create(recursive: true);
    return File(
      '${dir.path}/Sayso-${DateTime.now().microsecondsSinceEpoch}.sayso',
    );
  }

  Future<void> _space(int size) async {
    final available = await channel.invokeMethod<int>('available');
    if (available != null && available < size * 3 + 32 * 1024 * 1024) {
      throw BackupException(
        'space',
        'Free up some space before restoring this backup.',
      );
    }
  }

  Future<(String, bool)?> _password(bool create) {
    return showDialog<(String, bool)>(
      context: context,
      builder: (_) => _Credentials(create: create),
    );
  }

  Future<void> _create() async {
    final entered = await _password(true);
    if (entered == null) return;
    _check();
    if (ref.read(conversationsProvider.exists)) {
      await ref.read(conversationsProvider.notifier).flushPreviews();
      _check();
    }
    final store = await DeviceBackupStore.open();
    if (!['direct', 'group'].any(
      (k) => store.history
          .threads(owner, k)
          .any((id) => store.history.count(owner, k, id) > 0),
    )) {
      throw BackupException('empty', 'There are no messages to back up yet.');
    }
    final file = await _temp();
    try {
      _step('Encrypting and verifying your backup…');
      final service = await BackupService.createDefault(store);
      final result = await service.createBackup(
        accountId: owner,
        password: entered.$1,
        outputPath: file.path,
        options: BackupOptions(
          includePhotos: photos,
          includeVideos: videos,
          includeVoiceNotes: voice,
          includeDocuments: documents,
          messageBatchSize: 40,
        ),
      );
      _check();
      if (result.messageCount == 0) {
        throw BackupException('empty', 'Empty backup cancelled.');
      }
      if(!mounted)return;
      final confirmed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialog) => AlertDialog(
          title: const Text('Save your recovery key'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'This key works for this backup only. Keep it somewhere safe outside Sayso. Either the key or your password can restore your chats. If you lose both, we can’t recover them.',
                ),
                const SizedBox(height: 16),
                SelectableText(
                  result.recoveryKey,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 16),
                ),
                const SizedBox(height: 14),
                Text(
                  '${result.messageCount} messages · ${result.mediaCount} files',
                ),
                if (result.missingMediaPaths.isNotEmpty)
                  Text(
                    '${result.missingMediaPaths.length} files aren’t on this phone and will be left out.',
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('I saved it'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      _step('Choose where to save your file…');
      if (await channel.invokeMethod<bool>('export', {'path': file.path}) != true) {
        return;
      }
      notice =
          'Backup saved · ${result.messageCount} messages · ${result.mediaCount} files';
    } finally {
      if (await file.exists()) await file.delete();
    }
  }

  Future<void> _restore() async {
    final file = await _temp();
    try {
      _step('Choose your .sayso backup…');
      if (await channel.invokeMethod<bool>('import', {'path': file.path}) != true) {
        return;
      }
      _check();
      await _space(await file.length());
      _check();
      final entered = await _password(false);
      if (entered == null) return;
      _step('Verifying and restoring chats…');
      final service = await BackupService.createDefault(
        await DeviceBackupStore.open(),
      );
      final result = await service.restoreBackup(
        archivePath: file.path,
        expectedAccountId: owner,
        password: entered.$2 ? null : entered.$1,
        recoveryKey: entered.$2 ? entered.$1 : null,
      );
      _check();
      ref.invalidate(conversationsProvider);
      if (!setup) await GroupsService.syncGroups();
      _check();
      final summary =
          '${result.restoredMessages} messages and ${result.restoredMediaFiles} files restored. '
          '${result.skippedDuplicates} messages already present or deleted. '
          '${result.missingMediaPaths.length} files unavailable.'
          '${result.preservedExistingIdentity ? ' This phone kept its existing messaging identity.' : ''}';
      notice = summary;
      if(!mounted)return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (d) => AlertDialog(
          title: const Text('Chats restored'),
          content: Text(summary),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(d),
              child: const Text('Done'),
            ),
          ],
        ),
      );
      if (setup && mounted) await _finish();
    } finally {
      if (await file.exists()) await file.delete();
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !setup && !busy,
      child: Scaffold(
        backgroundColor: context.colors.scaffoldBackground,
        appBar: AppBar(
          backgroundColor: context.colors.scaffoldBackground,
          automaticallyImplyLeading: !setup,
          foregroundColor: context.colors.textPrimary,
          actions: setup
              ? [
                  TextButton(
                    onPressed: busy ? null : _finish,
                    child: const Text('Skip'),
                  ),
                ]
              : null,
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
            children: [
              Text(
                setup
                    ? 'Restore chats'
                    : 'Chat backup',
                style: TextStyle(
                  color: context.colors.textPrimary,
                  fontSize: 32,
                  fontWeight: FontWeight.bold,
                  letterSpacing: -.7,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                setup
                    ? 'Choose a .sayso file. You can also restore later in Storage & backup.'
                    : 'Your chats are encrypted on this phone before export. Restoring merges messages and keeps newer chats.',
                style: TextStyle(
                  color: context.colors.textSecondary,
                  fontSize: 15,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 24),
              if (progress != null) ...[
                const LinearProgressIndicator(),
                const SizedBox(height: 10),
                Text(progress!, style: TextStyle(color: context.colors.textPrimary)),
                const SizedBox(height: 18),
              ],
              if (notice != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 18),
                  child: Text(
                    notice!,
                    style: TextStyle(
                      color: failed ? Colors.orangeAccent : context.colors.textSecondary,
                    ),
                  ),
                ),
              IgnorePointer(
                ignoring: busy,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!setup) ...[
                      _card([
                        for (final item in [
                          ('Photos', photos),
                          ('Videos', videos),
                          ('Voice notes', voice),
                          ('Documents', documents),
                        ])
                          SwitchListTile.adaptive(
                            title: Text(
                              item.$1,
                              style: TextStyle(color: context.colors.textPrimary),
                            ),
                            value: item.$2,
                            onChanged: (v) => setState(() {
                              switch (item.$1) {
                                case 'Photos':
                                  photos = v;
                                case 'Videos':
                                  videos = v;
                                case 'Voice notes':
                                  voice = v;
                                case 'Documents':
                                  documents = v;
                              }
                            }),
                          ),
                      ]),
                      const SizedBox(height: 8),
                      Text(
                        'Only files already on this phone are included.',
                        style: TextStyle(color: context.colors.textSecondary, fontSize: 13),
                      ),
                      const SizedBox(height: 24),
                    ],
                    _card([
                      if (!setup)
                        _row(
                          CupertinoIcons.share,
                          'Export backup',
                          'Save an encrypted .sayso file',
                          () => _run(_create),
                        ),
                      _row(
                        CupertinoIcons.folder,
                        'Import backup',
                        'Choose a .sayso file',
                        () => _run(_restore),
                      ),
                    ]),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _card(List<Widget> children) => Material(
    color: context.colors.surface,
    borderRadius: BorderRadius.circular(16),
    clipBehavior: Clip.antiAlias,
    child: Column(children: children),
  );
  Widget _row(
    IconData icon,
    String title,
    String subtitle,
    VoidCallback action,
  ) => ListTile(
    leading: Icon(icon, color: CupertinoColors.activeBlue),
    title: Text(title, style: TextStyle(color: context.colors.textPrimary)),
    subtitle: Text(subtitle, style: TextStyle(color: context.colors.textSecondary)),
    trailing: Icon(
      CupertinoIcons.chevron_forward,
      size: 17,
      color: context.colors.textTertiary,
    ),
    onTap: action,
  );
}

class _Credentials extends StatefulWidget {
  const _Credentials({required this.create});
  final bool create;
  @override
  State<_Credentials> createState() => _CredentialState();
}

class _CredentialState extends State<_Credentials> {
  final first = TextEditingController(), second = TextEditingController();
  bool keyMode = false;
  String? error;
  @override
  void dispose() {
    first.dispose();
    second.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.create ? 'Set backup password' : 'Unlock backup'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!widget.create)
            const Text('Your existing messages will be kept.'),
          TextField(
            controller: first,
            autofocus: true,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: keyMode ? 'Recovery key' : 'Backup password',
              errorText: error,
              errorMaxLines: 3,
            ),
          ),
          if (widget.create)
            TextField(
              controller: second,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              decoration: const InputDecoration(labelText: 'Confirm password'),
            ),
          if (!widget.create)
            TextButton(
              onPressed: () => setState(() {
                keyMode = !keyMode;
                first.clear();
                error = null;
              }),
              child: Text(keyMode ? 'Use password' : 'Use recovery key'),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          if (first.text.trim().isEmpty ||
              widget.create && first.text.trim().length < 10) {
            setState(
              () => error = widget.create
                  ? 'Use at least 10 characters.'
                  : 'Enter your password or key.',
            );
            return;
          }
          if (widget.create && first.text != second.text) {
            setState(() => error = 'Passwords don’t match.');
            return;
          }
          Navigator.pop(context, (first.text, keyMode));
        },
        child: Text(widget.create ? 'Continue' : 'Restore'),
      ),
    ],
  );
}
