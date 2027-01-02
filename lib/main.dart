import 'dart:io';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import 'state/app_state.dart';
import 'platform/platform_paths.dart';
import 'ui/operation_progress.dart';
import 'ui/pages/main_page.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  String? error;
  try {
    await AppState.init();
  } catch (e) {
    error = e.toString();
  }
  if (error != null) {
    runApp(_BootstrapErrorApp(message: error));
    return;
  }
  if (Platform.isAndroid) {
    await PlatformPaths.ensureStorageAccess();
    // 授权后重扫位置列表，纳入真实文件系统目录
    await AppState.instance.refreshLocations();
  }
  runApp(const FileManagerApp());
}

class FileManagerApp extends StatelessWidget {
  const FileManagerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '文件管理器',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.build(),
      scrollBehavior: const MaterialScrollBehavior().copyWith(
        overscroll: false,
      ),
      builder: (context, child) => Stack(
        children: [
          if (child != null) child,
          const Positioned.fill(child: OperationProgressOverlay()),
        ],
      ),
      home: const MainPage(),
    );
  }
}

class _BootstrapErrorApp extends StatelessWidget {
  const _BootstrapErrorApp({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.build(),
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline, size: 42),
                const SizedBox(height: 12),
                const Text('初始化失败',
                    style: TextStyle(fontSize: 15)),
                const SizedBox(height: 6),
                Text(message,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
