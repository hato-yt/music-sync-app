import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import 'common.dart';

/// Shows the two supported add routes for a YouTube URL:
/// - PCに任せる (queue request, processed by the PC helper)
/// - この端末でダウンロード (Android on-device extractor)
Future<void> showAddUrlActions(BuildContext context, String url) async {
  final state = context.read<AppState>();
  final android = Platform.isAndroid;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) {
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Text(
                '曲の追加方法',
                style: Theme.of(sheetContext).textTheme.titleLarge,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                url,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(sheetContext).textTheme.bodySmall,
              ),
            ),
            const SizedBox(height: 8),
            ListTile(
              leading: const Icon(Icons.computer),
              title: const Text('PCに任せる（キュー）'),
              subtitle: const Text('PCヘルパーがダウンロードします'),
              onTap: () async {
                Navigator.of(sheetContext).pop();
                try {
                  final result = await state.enqueueToPc(url);
                  if (!context.mounted) {
                    return;
                  }
                  showMessage(
                    context,
                    result.duplicate
                        ? '同じ曲のリクエストが既にキューにあります: ${result.request.requestId}'
                        : 'キューに追加しました: ${result.request.requestId}',
                  );
                } on Object catch (error) {
                  if (context.mounted) {
                    showError(context, error);
                  }
                }
              },
            ),
            if (android)
              ListTile(
                leading: const Icon(Icons.phone_android),
                title: const Text('この端末でダウンロード'),
                subtitle: const Text('内蔵yt-dlpでDL・m4a化・MusicBrainz照合'),
                enabled: !state.downloading,
                onTap: () async {
                  Navigator.of(sheetContext).pop();
                  try {
                    final outcome = await state.downloadOnDevice(url);
                    if (!context.mounted) {
                      return;
                    }
                    showMessage(context, outcome.message);
                  } on Object catch (error) {
                    if (context.mounted) {
                      showError(context, error);
                    }
                  }
                },
              ),
            if (!android)
              const ListTile(
                leading: Icon(Icons.info_outline),
                title: Text('この端末でのダウンロードはAndroidのみ'),
                subtitle: Text('PCではキュー経由でPCヘルパーに任せてください'),
              ),
            const SizedBox(height: 8),
          ],
        ),
      );
    },
  );
}
