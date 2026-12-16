import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'core/app_info.dart';
import 'state/app_state.dart';
import 'ui/add_url_actions.dart';
import 'ui/library_page.dart';
import 'ui/now_playing_bar.dart';
import 'ui/playlists_page.dart';
import 'ui/search_page.dart';
import 'ui/settings_page.dart';

class MusicSyncApp extends StatelessWidget {
  const MusicSyncApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: kAppName,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1E3C6E)),
      ),
      home: const _RootPage(),
    );
  }
}

class _RootPage extends StatelessWidget {
  const _RootPage();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    if (state.loading && state.config == null) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    final config = state.config;
    if (config == null || !config.isComplete) {
      return Scaffold(
        appBar: AppBar(title: const Text('$kAppName の初期設定')),
        body: const SettingsPage(setupMode: true),
      );
    }
    return const HomeShell();
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  AppState? _state;
  bool _showingShared = false;

  static const _pages = <Widget>[
    LibraryPage(),
    PlaylistsPage(),
    SearchPage(),
    SettingsPage(),
  ];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = context.read<AppState>();
    if (!identical(_state, state)) {
      _state?.removeListener(_onStateChanged);
      _state = state;
      state.addListener(_onStateChanged);
      WidgetsBinding.instance.addPostFrameCallback((_) => _handleShared());
    }
  }

  void _onStateChanged() {
    if (!mounted) {
      return;
    }
    if (_state?.pendingSharedUrl != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _handleShared());
    }
  }

  Future<void> _handleShared() async {
    final state = _state;
    if (_showingShared || state == null || !mounted) {
      return;
    }
    final url = state.pendingSharedUrl;
    if (url == null) {
      return;
    }
    _showingShared = true;
    final consumed = state.consumeSharedUrl();
    setState(() => _index = 2);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    if (mounted && consumed != null) {
      await showAddUrlActions(context, consumed);
    }
    _showingShared = false;
  }

  @override
  void dispose() {
    _state?.removeListener(_onStateChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            const Icon(Icons.graphic_eq),
            const SizedBox(width: 8),
            Text(kAppName),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '再読込',
            onPressed: () => context.read<AppState>().refresh(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: IndexedStack(index: _index, children: _pages),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const NowPlayingBar(),
          NavigationBar(
            selectedIndex: _index,
            onDestinationSelected: (value) => setState(() => _index = value),
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.library_music_outlined),
                selectedIcon: Icon(Icons.library_music),
                label: 'ライブラリ',
              ),
              NavigationDestination(
                icon: Icon(Icons.queue_music_outlined),
                selectedIcon: Icon(Icons.queue_music),
                label: 'プレイリスト',
              ),
              NavigationDestination(
                icon: Icon(Icons.search),
                label: '検索',
              ),
              NavigationDestination(
                icon: Icon(Icons.settings_outlined),
                selectedIcon: Icon(Icons.settings),
                label: '設定',
              ),
            ],
          ),
        ],
      ),
    );
  }
}
