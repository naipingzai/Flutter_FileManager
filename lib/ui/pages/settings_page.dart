import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../state/app_state.dart';
import '../../core/file_service.dart';
import '../backdrop.dart';
import '../operation_progress.dart';
import '../popups/toast.dart';
import '../theme.dart';
import '../widgets.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _scrollCtrl = ScrollController();

  AppState get _state => AppState.instance;

  @override
  void initState() {
    super.initState();
    _state.addListener(_onStateChanged);
  }

  @override
  void dispose() {
    _state.removeListener(_onStateChanged);
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _onStateChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _pickBgImage() async {
    const group = XTypeGroup(
      label: '图片',
      extensions: ['jpg', 'jpeg', 'png', 'webp', 'bmp', 'gif'],
      uniformTypeIdentifiers: ['public.image'],
    );
    try {
      final file = await openFile(acceptedTypeGroups: [group]);
      if (file == null) return;
      await runWithBusy('正在设置背景', () async {
        final bytes = await file.readAsBytes();
        await _state.setBackgroundImage(bytes);
      });
    } catch (e) {
      if (mounted) showToast(context, '设置背景图失败：$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final s = _state.settings;
    final bgSet = _state.hasBackgroundImage;
    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        extendBodyBehindAppBar: true,
        appBar: GlassAppBar(
          leading: [
            CompactIconButton(
              icon: Icons.arrow_back,
              tooltip: '返回',
              onPressed: () => Navigator.pop(context),
            ),
          ],
        ),
        body: ListView(
          controller: _scrollCtrl,
          padding: EdgeInsets.fromLTRB(
            16,
            glassTopInset(context) + 8,
            16,
            16 + DockSpace.of(context),
          ),
          children: [
            _section(context, '外观', icon: Icons.palette_outlined, [
              SettingTile(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('背景', style: TextStyle(fontSize: 14)),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        for (var i = 0; i < BackgroundPreset.colors.length; i++)
                          Expanded(
                            child: GlassTap(
                              scale: false,
                              onTap: () => _state.setBackground(i),
                              child: Container(
                                margin: EdgeInsets.only(
                                  right: i == BackgroundPreset.colors.length - 1
                                      ? 0
                                      : 6,
                                ),
                                height: 30,
                                decoration: NoGlass.decoration(
                                  color: BackgroundPreset.colors[i],
                                  borderRadius: BorderRadius.circular(
                                    kRadiusMedia,
                                  ),
                                  borderColor: s.background == i
                                      ? scheme.primary
                                      : scheme.outlineVariant,
                                  borderWidth: s.background == i ? 2 : 1,
                                ),
                                alignment: Alignment.center,
                                child: s.background == i
                                    ? Icon(
                                        Icons.check,
                                        size: 16,
                                        color: scheme.onPrimary,
                                      )
                                    : null,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      BackgroundPreset.labels[s.background.clamp(
                        0,
                        BackgroundPreset.colors.length - 1,
                      )],
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        GlassButton(
                          icon: Icons.image_outlined,
                          label: '选择背景图片',
                          compact: true,
                          onPressed: _pickBgImage,
                        ),
                        if (bgSet)
                          GlassButton(
                            label: '清除图片',
                            compact: true,
                            onPressed: () => runWithBusy(
                              '正在清除背景',
                              () => _state.clearBackgroundImage(),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      bgSet
                          ? '已设置背景图片（覆盖背景色，保存在应用数据目录）'
                          : '未设置背景图片；颜色预设与图片都作用于应用背景',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ]),
            const SizedBox(height: 14),
            _section(context, '液态玻璃', icon: Icons.water_drop_outlined, [
              SettingTile(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Text('液态程度', style: TextStyle(fontSize: 14)),
                        const Spacer(),
                        Text(
                          '${s.glassLevel}%',
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 3,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 7,
                        ),
                        overlayShape: const RoundSliderOverlayShape(
                          overlayRadius: 14,
                        ),
                      ),
                      child: Slider(
                        value: s.glassLevel.toDouble(),
                        min: 0,
                        max: 100,
                        divisions: 20,
                        label: '${s.glassLevel}%',
                        onChanged: (v) =>
                            _state.setGlassLevel(v.round()),
                      ),
                    ),
                    Text(
                      '控制玻璃模糊强度：100% 为标准液态效果，调低更通透省电，0% 关闭模糊',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              SettingRow(
                title: '动态取色',
                subtitle: '玻璃从覆盖内容中提取实际颜色进行渲染',
                trailing: GlassSwitch(
                  value: s.glassAdaptiveColor,
                  onChanged: _state.setGlassAdaptiveColor,
                ),
              ),
            ]),
            const SizedBox(height: 14),
            _section(context, '文件列表', icon: Icons.view_list_outlined, [
              SettingRow(
                title: '默认视图',
                subtitle: '列表或网格展示文件',
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    GlassChip(
                      label: '列表',
                      selected: s.viewMode == 'list',
                      onTap: () => _state.setViewMode('list'),
                    ),
                    const SizedBox(width: 8),
                    GlassChip(
                      label: '网格',
                      selected: s.viewMode == 'grid',
                      onTap: () => _state.setViewMode('grid'),
                    ),
                  ],
                ),
              ),
              SettingRow(
                title: '网格列数',
                subtitle: '2 ~ 5 列',
                trailing: NumberStepper(
                  value: s.gridColumns.clamp(2, 5),
                  min: 2,
                  max: 5,
                  onChanged: (v) => _state.setGridColumns(v),
                ),
              ),
              SettingRow(
                title: '无边框显示',
                subtitle: '多列紧排为矩形，单行用分隔线隔开，去掉圆角卡片边框',
                trailing: GlassSwitch(
                  value: s.borderless,
                  onChanged: _state.setBorderless,
                ),
              ),
              SettingRow(
                title: '显示面包屑导航栏',
                subtitle: '浏览页顶部显示可访问根目录以内的路径导航',
                trailing: GlassSwitch(
                  value: s.showBreadcrumb,
                  onChanged: _state.setShowBreadcrumb,
                ),
              ),
              SettingRow(
                title: '默认排序',
                subtitle: '点击按钮切换：名称 / 时间 / 大小',
                trailing: GlassButton(
                  label: s.sortMode == 'name'
                      ? '名称'
                      : s.sortMode == 'time'
                      ? '时间'
                      : '大小',
                  compact: true,
                  framed: false,
                  onPressed: () => _state.setSortMode(
                    s.sortMode == 'name'
                        ? 'time'
                        : s.sortMode == 'time'
                        ? 'size'
                        : 'name',
                  ),
                ),
              ),
              SettingRow(
                title: '反向排序',
                subtitle: '切换升序 / 降序',
                trailing: GlassSwitch(
                  value: s.sortReverse,
                  onChanged: _state.setSortReverse,
                ),
              ),
              SettingRow(
                title: '文件夹优先',
                subtitle: '列表中文件夹排在文件前面',
                trailing: GlassSwitch(
                  value: s.foldersFirst,
                  onChanged: _state.setFoldersFirst,
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  '排序方式：名称按拼音 A-Z，时间最新在前，大小从大到小；'
                  '浏览页右上角排序按钮内可切换排序与文件夹优先',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ]),
            const SizedBox(height: 14),
            _section(context, '媒体查看', icon: Icons.play_circle_outline, [
              SettingRow(
                title: '播放进度显示毫秒',
                subtitle: '时间显示到毫秒，也可点击播放器进度条上的时间切换',
                trailing: GlassSwitch(
                  value: s.showProgressMs,
                  onChanged: _state.setShowProgressMs,
                ),
              ),
              SettingRow(
                title: '全屏底部媒体列表',
                subtitle: '全屏查看图片 / 视频时底部显示前后媒体缩略图',
                trailing: GlassSwitch(
                  value: s.showMediaStrip,
                  onChanged: _state.setShowMediaStrip,
                ),
              ),
            ]),
            const SizedBox(height: 14),
            _section(context, '存储', icon: Icons.folder_outlined, [
              SizedBox(
                width: double.infinity,
                child: SettingTile(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text('应用数据目录', style: TextStyle(fontSize: 14)),
                      const SizedBox(height: 6),
                      SelectableText(
                        FileService.displayPath(
                          _state.appDataRoot,
                          locations: _state.locations,
                        ),
                        style: const TextStyle(
                          fontSize: 12,
                          fontFamily: 'monospace',
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '各平台固定使用应用私有目录保存设置',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ),
            ]),
            const SizedBox(height: 14),
            _section(context, '关于', icon: Icons.info_outline, [
              SizedBox(
                width: double.infinity,
                child: SettingTile(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        '文件管理器',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '基于 Flutter 的跨平台文件管理器：液态玻璃界面，'
                        '支持文件浏览、收藏与回收站、媒体播放、文档与压缩包查看、'
                        '格式转换、多声道 PCM 分析与清理工具（Linux / Android / iOS）',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '版本 1.0.0',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ),
            ]),
          ],
        ),
      ),
    );
  }

  Widget _section(
    BuildContext context,
    String title,
    List<Widget> children, {
    IconData? icon,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 6),
          child: Align(
            alignment: Alignment.centerLeft,
            child: GlassSurface(
              shape: GlassShape.pill,
              padding: const EdgeInsets.symmetric(
                horizontal: kGlassChipPadding,
                vertical: 6,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: 16, color: scheme.primary),
                    const SizedBox(width: 5),
                  ],
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        CardBox(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: children,
          ),
        ),
      ],
    );
  }
}
