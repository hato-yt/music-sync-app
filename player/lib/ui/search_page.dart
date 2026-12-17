import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/search_result.dart';
import '../state/app_state.dart';
import 'add_url_actions.dart';
import 'common.dart';

class SearchPage extends StatefulWidget {
  const SearchPage({super.key});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _query = TextEditingController();
  final _url = TextEditingController();
  List<SearchResult> _results = const [];
  bool _searching = false;
  bool _enginePrepared = false;
  String? _error;

  @override
  void dispose() {
    _query.dispose();
    _url.dispose();
    super.dispose();
  }

  Future<void> _runSearch() async {
    final query = _query.text.trim();
    if (query.isEmpty) {
      return;
    }
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      final results = await context.read<AppState>().search(query);
      if (!mounted) {
        return;
      }
      setState(() => _results = results);
    } on Object catch (error) {
      if (mounted) {
        setState(() => _error = error.toString());
      }
    } finally {
      if (mounted) {
        setState(() {
          _searching = false;
          _enginePrepared = true;
        });
      }
    }
  }

  Future<void> _addUrl() async {
    final url = _url.text.trim();
    if (url.isEmpty) {
      return;
    }
    await showAddUrlActions(context, url);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 120),
      children: [
        Text('YouTube検索', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _query,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _runSearch(),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: '曲名・アーティストで検索（APIキー不要）',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: _searching ? null : _runSearch,
              child: _searching
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('検索'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _url,
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.link),
                      hintText: 'YouTube URLを直接追加',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: _addUrl,
                  child: const Text('追加'),
                ),
              ],
            ),
          ),
        ),
        if (_searching) ...[
          const SizedBox(height: 12),
          Card(
            color: Theme.of(context).colorScheme.secondaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                Platform.isAndroid && !_enginePrepared
                    ? '内蔵エンジンを準備しています。初回のみ数分かかる場合があります…'
                    : '検索中…',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          ),
        ],
        if (state.downloading) ...[
          const SizedBox(height: 12),
          Card(
            color: Theme.of(context).colorScheme.secondaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    state.downloadProgress?.message ?? 'ダウンロード中',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: state.downloadProgress?.fraction,
                  ),
                ],
              ),
            ),
          ),
        ],
        if (_error != null) ...[
          const SizedBox(height: 12),
          Card(
            color: Theme.of(context).colorScheme.errorContainer,
            child: ListTile(
              leading: const Icon(Icons.error_outline),
              title: const Text('検索できませんでした'),
              subtitle: Text(_error!),
            ),
          ),
        ],
        const SizedBox(height: 12),
        if (_results.isEmpty && !_searching && _error == null)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(
              child: Text('検索結果がここに表示されます。共有メニューからも追加できます。'),
            ),
          )
        else
          for (final result in _results)
            Card(
              child: ListTile(
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SizedBox(
                    width: 64,
                    height: 48,
                    child: result.thumbnailUrl == null
                        ? const Icon(Icons.music_note)
                        : Image.network(
                            result.thumbnailUrl!,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) =>
                                const Icon(Icons.music_note),
                          ),
                  ),
                ),
                title: Text(
                  result.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${result.uploader ?? 'チャンネル不明'} ・ ${formatDuration(result.durationSec)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: IconButton(
                  tooltip: '追加',
                  onPressed: () => showAddUrlActions(context, result.url),
                  icon: const Icon(Icons.add_circle_outline),
                ),
                onTap: () => showAddUrlActions(context, result.url),
              ),
            ),
      ],
    );
  }
}
