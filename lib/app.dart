import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'core/files.dart';
import 'core/services.dart';
import 'features/document/document_page.dart';
import 'features/library/library_page.dart';
import 'ui/tokens.dart';

class PaddlefishApp extends StatefulWidget {
  const PaddlefishApp({super.key, required this.services});
  final Services services;

  @override
  State<PaddlefishApp> createState() => _PaddlefishAppState();
}

class _PaddlefishAppState extends State<PaddlefishApp> {
  final _navigator = GlobalKey<NavigatorState>();
  late final AppLifecycleListener _lifecycle;
  late final StreamSubscription<List<DocumentSource>> _incoming;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async => await widget.services.mayLeave() ? AppExitResponse.exit : AppExitResponse.cancel,
    );
    _incoming = widget.services.files.incoming.listen(_open);
    WidgetsBinding.instance.addPostFrameCallback((_) async => _open(await widget.services.files.launchedWith()));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _incoming.cancel();
    super.dispose();
  }

  /// Shows the first of [sources]. A document that is already open gets a chance to save first.
  Future<void> _open(List<DocumentSource> sources) async {
    if (sources.isEmpty || !await widget.services.mayLeave()) return;
    final navigator = _navigator.currentState;
    if (navigator == null) return;
    unawaited(navigator.pushAndRemoveUntil(DocumentPage.route(sources.first), (r) => r.isFirst));
  }

  void _back() => _navigator.currentState?.maybePop();

  @override
  Widget build(BuildContext context) => ServicesScope(
    services: widget.services,
    child: ListenableBuilder(
      listenable: widget.services.settings,
      builder: (context, _) => MaterialApp(
        title: 'Paddlefish',
        navigatorKey: _navigator,
        debugShowCheckedModeBanner: false,
        theme: lightTheme,
        darkTheme: darkTheme,
        themeMode: widget.services.settings.theme,
        builder: (context, child) => AnnotatedRegion(
          value: (context.isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: Colors.transparent,
            systemNavigationBarContrastEnforced: false,
          ),
          // Pages that have better uses for these keys take them first.
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): _back,
              const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): _back,
            },
            child: child!,
          ),
        ),
        home: const LibraryPage(),
      ),
    ),
  );
}
