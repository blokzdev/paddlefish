import 'dart:async';
import 'dart:ui' show AppExitResponse, PlatformDispatcher;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'core/files.dart';
import 'core/services.dart';
import 'features/document/document_page.dart';
import 'features/library/library_page.dart';
import 'l10n/l10n.dart';
import 'ui/feedback.dart';
import 'ui/tokens.dart';

class PaddlefishApp extends StatefulWidget {
  const PaddlefishApp({super.key, required this.services});
  final Services services;

  @override
  State<PaddlefishApp> createState() => _PaddlefishAppState();
}

class _PaddlefishAppState extends State<PaddlefishApp> with WidgetsBindingObserver {
  final _navigator = GlobalKey<NavigatorState>();
  late final AppLifecycleListener _lifecycle;
  final _sweeper = MessageSweeper();
  late final StreamSubscription<List<DocumentSource>> _incoming;

  @override
  void initState() {
    super.initState();
    speak(_wanted);
    widget.services.settings.addListener(_listen);
    WidgetsBinding.instance.addObserver(this);
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async => await widget.services.mayLeave() ? AppExitResponse.exit : AppExitResponse.cancel,
      onResume: widget.services.library.refresh,
    );
    _incoming = widget.services.files.incoming.listen(_open, onError: _refuse);
    // Work that nobody waits for, such as keeping changes safe, can fail as well. What is only of use to us is logged.
    PlatformDispatcher.instance.onError = (error, _) {
      if (reasonFor(error) != null) _refuse(error);
      return false;
    };
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => widget.services.files.launchedWith().then(_open, onError: _refuse),
    );
  }

  @override
  void dispose() {
    PlatformDispatcher.instance.onError = null;
    widget.services.settings.removeListener(_listen);
    WidgetsBinding.instance.removeObserver(this);
    _lifecycle.dispose();
    _incoming.cancel();
    super.dispose();
  }

  Locale get _wanted => localeFor(widget.services.settings.language, PlatformDispatcher.instance.locales);

  @override
  void didChangeLocales(List<Locale>? locales) => _listen();

  /// Speaks the reader's language from now on. What is open stays open, and is only written anew.
  void _listen() {
    if (_wanted == locale) return;
    speak(_wanted);
    void rewrite(Element element) {
      element.markNeedsBuild();
      element.visitChildren(rewrite);
    }

    (context as Element).visitChildren(rewrite);
    setState(() {});
  }

  /// Shows the first of [sources]. A document that is already open gets a chance to save first.
  Future<void> _open(List<DocumentSource> sources) async {
    if (sources.isEmpty || !await widget.services.mayLeave()) return;
    final navigator = _navigator.currentState;
    if (navigator == null) return;
    unawaited(navigator.pushAndRemoveUntil(DocumentPage.route(sources.first), (r) => r.isFirst));
  }

  /// Says what went wrong, such as with a document that another app handed over.
  void _refuse(Object error) {
    debugPrint('$error');
    if (_navigator.currentState?.overlay?.context case final pages? when pages.mounted) say(pages, explain(error));
  }

  void _back() => _navigator.currentState?.maybePop();

  @override
  Widget build(BuildContext context) => ServicesScope(
    services: widget.services,
    child: ListenableBuilder(
      listenable: widget.services.settings,
      builder: (context, _) => MaterialApp(
        title: 'Paddlefish',
        locale: locale,
        supportedLocales: [locale],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        navigatorKey: _navigator,
        navigatorObservers: [_sweeper],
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
            child: MessageRoom(child: child!),
          ),
        ),
        home: const LibraryPage(),
      ),
    ),
  );
}
