import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'services/live_transcription_controller.dart';
import 'ui/screens/home_shell.dart';
import 'ui/theme/app_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);
  runApp(const AmeanoApp());
}

class AmeanoApp extends StatefulWidget {
  const AmeanoApp({super.key, this.controller});

  final AppController? controller;

  @override
  State<AmeanoApp> createState() => _AmeanoAppState();
}

class _AmeanoAppState extends State<AmeanoApp> {
  late final AppController _controller;
  late final bool _ownsController;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? AppController();
    _controller.initialize();
  }

  @override
  void dispose() {
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        return MaterialApp(
          title: 'Ameano',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          themeMode: _controller.settings.themeMode,
          home: HomeShell(controller: _controller),
        );
      },
    );
  }
}
