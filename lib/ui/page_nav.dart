import 'package:flutter/material.dart';

enum Dest { home, browse, favorites, trash }

class PageTopNotifier extends ChangeNotifier {
  Dest? page;

  void request(Dest target) {
    page = target;
    notifyListeners();
  }
}

final pageTopNotifier = PageTopNotifier();

void scrollControllerToTop(ScrollController controller) {
  if (!controller.hasClients) return;
  controller.animateTo(
    0,
    duration: const Duration(milliseconds: 250),
    curve: Curves.easeOut,
  );
}

final ValueNotifier<String?> browseOpenLocationRequest = ValueNotifier(null);

/// 删除 / 清空后自增，回收站页监听自动刷新
final ValueNotifier<int> trashChangedRequest = ValueNotifier(0);

final ValueNotifier<bool> browseCanGoBack = ValueNotifier(false);

final ValueNotifier<int> browseBackRequest = ValueNotifier(0);
