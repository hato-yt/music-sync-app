// ignore_for_file: deprecated_member_use

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:ytdlp_flutter/ytdlp_flutter.dart';

import '../core/app_config.dart';
import '../core/app_info.dart';
import '../core/exceptions.dart';
import '../state/app_state.dart';
import 'common.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, this.setupMode = false});

  final bool setupMode;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _folder;
  late final TextEditingController _deviceId;
  late final TextEditingController _deviceName;
  late final TextEditingController _ytdlpPath;
  late final TextEditingController _syncthingApiKey;
  late final TextEditingController _pollInterval;
  bool _saving = false;
  bool _updatingYtdlp = false;

  @override
  void initState() {
    super.initState();
    final config = context.read<AppState>().config;
    _folder = TextEditingController(text: config?.syncFolder ?? '');
    _deviceId = TextEditingController(text: config?.deviceId ?? '');
    _deviceName = TextEditingController(text: config?.deviceName ?? '');
    _ytdlpPath = TextEditingController(text: config?.ytdlpPath ?? '');
    _syncthingApiKey = TextEditingController(
      text: config?.syncthingApiKey ?? '',
    );
    _pollInterval = TextEditingController(
      text: (config?.pollIntervalSec ?? 5).toString(),
    );
  }

  @override
  void dispose() {
    _folder.dispose();
    _deviceId.dispose();
    _deviceName.dispose();
    _ytdlpPath.dispose();
    _syncthingApiKey.dispose();
    _pollInterval.dispose();
    super.dispose();
  }

  Future<void> _pickFolder() async {
    try {
      final selected = await FilePicker.getDirectoryPath(
        dialogTitle: '同期フォルダを選択',
      );
      if (selected != null && selected.isNotEmpty) {
        setState(() => _folder.text = selected);
      }
    } on Object catch (error) {
      if (mounted) {
        showError(context, error);
      }
    }
  }

  Future<void> _requestFolderPermission() async {
    if (!Platform.isAndroid) {
      return;
    }
    final manage = await Permission.manageExternalStorage.request();
    if (manage.isGranted) {
      if (mounted) {
        showMessage(context, 'すべてのファイルへのアクセスが許可されました');
      }
      return;
    }
    final storage = await Permission.storage.request();
    if (mounted) {
      showMessage(
        context,
        storage.isGranted
            ? 'ストレージへのアクセスが許可されました'
            : 'ストレージへのアクセスが拒否されました。設定アプリから許可してください',
      );
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }
    setState(() => _saving = true);
    try {
      final config = AppConfig(
        syncFolder: _folder.text.trim(),
        deviceId: _deviceId.text.trim(),
        deviceName: _deviceName.text.trim(),
        syncthingApiKey: _syncthingApiKey.text.trim(),
        ytdlpPath: _ytdlpPath.text.trim().isEmpty
            ? null
            : _ytdlpPath.text.trim(),
        pollIntervalSec: int.tryParse(_pollInterval.text.trim()) ?? 5,
      );
      await context.read<AppState>().saveConfig(config);
      if (mounted) {
        showMessage(context, '設定を保存しました');
      }
    } on Object catch (error) {
      if (mounted) {
        showError(context, error);
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  Future<void> _updateYtdlp() async {
    setState(() => _updatingYtdlp = true);
    try {
      // Ytdlp.update() は内部でエンジン初期化(ensureInit)を行うため、
      // 先に Ytdlp.init() を呼ぶと GitHub API確認とダウンロードが二重に走る。
      final result = await Ytdlp.update().timeout(
        const Duration(minutes: 5),
        onTimeout: () => throw AppException(
          'yt-dlp更新がタイムアウトしました。通信状況を確認してください',
        ),
      );
      if (mounted) {
        showMessage(context, 'yt-dlp更新: $result');
      }
    } on Object catch (error) {
      if (mounted) {
        showError(context, error);
      }
    } finally {
      if (mounted) {
        setState(() => _updatingYtdlp = false);
      }
    }
  }

  Future<void> _ensureNotificationPermission() async {
    if (!Platform.isAndroid) {
      return;
    }
    final status = await Permission.notification.request();
    if (!mounted) {
      return;
    }
    if (status.isGranted) {
      showMessage(context, '通知が許可されました。再生中にメディアコントロールが表示されます');
      return;
    }
    // サイドロードアプリは権限ダイアログが抑制される(OSの「制限された設定」)場合が
    // あるため、拒否された場合はシステム設定を開いて手動許可へ誘導する。
    showMessage(
      context,
      '通知が許可されていません。開いた設定で MusicSync の通知を許可してください'
      '（Android 13以降はメディアコントロール表示に通知権限が必要です）',
    );
    await openAppSettings();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        if (widget.setupMode) ...[
          Card(
            color: Theme.of(context).colorScheme.primaryContainer,
            child: const Padding(
              padding: EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$kAppName へようこそ',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                  ),
                  SizedBox(height: 8),
                  Text(
                    'Syncthingの同期フォルダと、この端末の表示名・デバイスIDを設定してください。'
                    '設定は同期フォルダの外（アプリのデータ領域）に保存されます。',
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '同期フォルダと端末',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _folder,
                    decoration: InputDecoration(
                      labelText: '同期フォルダのパス',
                      hintText: Platform.isWindows
                          ? r'D:\Syncthing\music-sync'
                          : '/storage/emulated/0/Syncthing/music-sync',
                      border: const OutlineInputBorder(),
                      suffixIcon: Platform.isWindows
                          ? IconButton(
                              tooltip: 'フォルダを選択',
                              onPressed: _pickFolder,
                              icon: const Icon(Icons.folder_open),
                            )
                          : null,
                    ),
                    validator: (value) => (value ?? '').trim().isEmpty
                        ? '同期フォルダを入力してください'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _deviceId,
                    decoration: const InputDecoration(
                      labelText: 'SyncthingデバイスID',
                      hintText: 'KQ7XG2D-RTF7YB2-…',
                      border: OutlineInputBorder(),
                    ),
                    validator: (value) {
                      final text = (value ?? '').trim();
                      if (text.isEmpty) {
                        return 'デバイスIDを入力してください';
                      }
                      if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(text)) {
                        return '英数字とハイフンのみ使用できます';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _deviceName,
                    decoration: const InputDecoration(
                      labelText: 'デバイス表示名（added_by / device_name）',
                      hintText: 'PC-Desktop / Android-Phone',
                      border: OutlineInputBorder(),
                    ),
                    validator: (value) {
                      final text = value ?? '';
                      if (text.isEmpty || text.length > 64) {
                        return '1〜64文字で入力してください';
                      }
                      if (text != text.trim()) {
                        return '前後の空白は使用できません';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _pollInterval,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '自動再読込の間隔（秒）',
                      border: OutlineInputBorder(),
                    ),
                    validator: (value) {
                      final parsed = int.tryParse((value ?? '').trim());
                      if (parsed == null || parsed < 2 || parsed > 300) {
                        return '2〜300秒で入力してください';
                      }
                      return null;
                    },
                  ),
                  if (Platform.isAndroid) ...[
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _syncthingApiKey,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: const InputDecoration(
                        labelText: 'この端末のSyncthing APIキー（任意）',
                        helperText: '未設定の場合、保存を外しても端末に音声を残します',
                        helperMaxLines: 2,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ] else ...[
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _ytdlpPath,
                      decoration: const InputDecoration(
                        labelText: 'yt-dlpのパス（アプリ内検索用・任意）',
                        hintText: r'C:\tools\yt-dlp.exe',
                        helperText: '未指定の場合はPATH上の yt-dlp を使用します',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: _saving ? null : _save,
                    icon: _saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.save),
                    label: const Text('設定を保存'),
                  ),
                  if (Platform.isAndroid) ...[
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _requestFolderPermission,
                      icon: const Icon(Icons.folder_shared),
                      label: const Text('ストレージ権限を確認'),
                    ),
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(
                        'Android 11以降では「すべてのファイルへのアクセス」を許可すると、'
                        'Syncthingフォルダを直接読み書きできます。',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('yt-dlp', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                const Text(
                  'Androidでは内蔵yt-dlpをアプリ内で更新できます。'
                  'PCの検索は設定したyt-dlpを使用し、ダウンロードは行いません。',
                ),
                const SizedBox(height: 12),
                if (Platform.isAndroid)
                  OutlinedButton.icon(
                    onPressed: _updatingYtdlp ? null : _updateYtdlp,
                    icon: _updatingYtdlp
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.system_update),
                    label: const Text('内蔵yt-dlpを更新'),
                  )
                else
                  const Text('PC版では yt-dlp の更新はPCヘルパー側で行ってください。'),
              ],
            ),
          ),
        ),
        if (Platform.isAndroid) ...[
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'メディアコントロール',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Android 13以降は通知権限の許可が必要です。許可すると再生中の曲情報が'
                    '通知・ロック画面・クイック設定のメディアコントロールに表示され、'
                    'ヘッドセットの再生ボタンでも操作できます。',
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: _ensureNotificationPermission,
                    icon: const Icon(Icons.notifications_active_outlined),
                    label: const Text('通知の許可状態を確認'),
                  ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('状態', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                Text('設定ファイル: ${state.configPath}'),
                const SizedBox(height: 4),
                Text(
                  '同期フォルダ: ${state.config?.syncFolder ?? '未設定'}',
                ),
                const SizedBox(height: 4),
                Text('デバイス名: ${state.config?.deviceName ?? '未設定'}'),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: () => state.refresh(),
                  icon: const Icon(Icons.refresh),
                  label: const Text('今すぐ再読込'),
                ),
                if (state.error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    state.error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (state.logs.isNotEmpty) ...[
          const SizedBox(height: 16),
          Card(
            child: ExpansionTile(
              title: const Text('ログ'),
              children: [
                for (final line in state.logs.reversed.take(30))
                  ListTile(
                    dense: true,
                    title: Text(line),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
