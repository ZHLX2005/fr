// 轮播图 Banner Demo —— 原「个人」页（ProfilePage）顶部的可拉伸 banner
// 区整块迁入（#143 profile 页退役）。保留原 uiux：
//   - SliverAppBar(stretch) + BoundedBouncingScrollPhysics 的 iOS 风格
//     下拉拉伸/回弹手感
//   - FlexibleSpaceBar.background + 外层 Stack 圆角盖（mask 下探 12px）+
//     列表上探 12px 的接缝抗锯齿修复
//   - SpringyBanner 图片/默认占位、点击弹底部菜单（裁剪/移除）、
//     BannerCropPage 选图裁剪、SharedPreferences 持久化 + HomeBannerCache
//
// 迁移是搬内容不是重写：布局与接缝细节原样保留，仅把「功能菜单卡片列表」
// 替换为说明文案，banner 缩放为 demo 页画布内的 320 高横幅。

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../lab_container.dart';
import '../../../core/ui/global/renderers/main.dart';
import '../../../core/ui/global/notification/main.dart';
import 'banner_crop_page.dart';

/// App 级 banner 路径缓存。
///
/// 为何需要：Banner demo 页切换入口会让 State 销毁重建，新 State 的
/// `_bannerPath` 要异步读 SharedPreferences，期间露出占位渐变 = 切换闪屏。
/// 这里在进入 demo 时预热一次，State 建立时同步可取，消除占位帧。
class HomeBannerCache {
  HomeBannerCache._();

  static const String key = 'home_banner_path';

  static String? path;
  static bool ready = false;

  /// 启动时调一次（幂等）。从 SharedPreferences 读 banner 路径填入 [path]。
  static Future<void> warmUp() async {
    if (ready) return;
    final prefs = await SharedPreferences.getInstance();
    path = prefs.getString(key);
    ready = true;
  }

  /// 用户设置/更换 banner 后调，同步更新缓存。
  static void refresh(String? newPath) {
    path = newPath;
    ready = true;
  }

  /// 测试专用：重置缓存。
  @visibleForTesting
  static void resetForTest() {
    path = null;
    ready = false;
  }
}

class BannerDemo extends DemoPage {
  @override
  String get title => '轮播图 Banner';

  @override
  String get slug => 'banner';

  @override
  String get iconAsset => '60-banner';

  @override
  String get description => '可拉伸 Banner：iOS 下拉回弹 + 圆角 mask 无缝衔接';

  @override
  bool get preferFullScreen => false;

  @override
  Widget buildPage(BuildContext context) {
    return const _BannerDemoPage();
  }
}

class _BannerDemoPage extends StatefulWidget {
  const _BannerDemoPage();

  @override
  State<_BannerDemoPage> createState() => _BannerDemoPageState();
}

class _BannerDemoPageState extends State<_BannerDemoPage> {
  String? _bannerPath;
  static const String _bannerKey = 'home_banner_path';

  Future<void> _saveBanner(String path) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_bannerKey, path);
    HomeBannerCache.refresh(path);
  }

  Future<void> _openCropPage() async {
    final result = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (context) => const BannerCropPage()),
    );
    if (result != null) {
      setState(() {
        _bannerPath = result;
      });
      await _saveBanner(result);
    }
  }

  Future<void> _removeBanner() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_bannerKey);
    HomeBannerCache.refresh(null);
    setState(() {
      _bannerPath = null;
    });
    if (mounted) {
      AppNotification.show(context, 'Banner已移除', type: AppNotificationType.success);
    }
  }

  void _showBannerOptions() {
    showModalBottomSheet(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.crop),
              title: const Text('选择并裁剪图片'),
              onTap: () {
                Navigator.pop(context);
                _openCropPage();
              },
            ),
            if (_bannerPath != null)
              ListTile(
                leading: Icon(Icons.delete, color: Theme.of(context).colorScheme.error),
                title: Text(
                  '移除Banner',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                onTap: () {
                  Navigator.pop(context);
                  _removeBanner();
                },
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 同步取预热值（消除 State 重建的占位帧）；预热未完成则等其完成再刷新。
    // （原 ProfilePage 在 initState 里做，这里 demo 页面每次进入重建，
    // 放 build 前的一次性初始化同样成立。）
    _bannerPath ??= HomeBannerCache.ready ? HomeBannerCache.path : null;
    if (!HomeBannerCache.ready) {
      HomeBannerCache.warmUp().then((_) {
        if (mounted) setState(() => _bannerPath = HomeBannerCache.path);
      });
    }
    return Scaffold(
      // 显式设 surface —— 防止下拉 overscroll 时 mask 与 SliverToBoxAdapter 之间
      // 的亚像素缝隙背后露出与 surface 不同色的 Scaffold 默认背景。
      // M3 默认 scaffoldBackgroundColor 与 colorScheme.surface 略不同，
      // 即使 0.5px 的缝隙也会因色差可见；统一为 surface 后亚像素缝不可见。
      backgroundColor: Theme.of(context).colorScheme.surface,
      body: SafeArea(
        top: false, // 让 SliverAppBar 处理顶部安全区域
        child: CustomScrollView(
          // iOS 风格下拉橡皮筋 + BoundedBouncingScrollPhysics 限幅
          //（maxOverscroll: 80 是衰减目标，不是硬限幅）。
          physics: const BoundedBouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
            maxOverscroll: 80,
          ),
          slivers: [
            // Banner 区域 — SliverAppBar 保留 stretch 下拉拉伸。
            // 圆角面板移出 FlexibleSpaceBar.background，作为 flexibleSpace Stack
            // 的兄弟节点，用 Positioned(bottom:0, height:24) 钉在 SliverAppBar
            // 真实底边——mask 不受 zoomBackground 的 height enlargement 影响。
            SliverAppBar(
              expandedHeight: 200,
              toolbarHeight: 48,
              pinned: true,
              floating: false,
              snap: false,
              stretch: true,
              flexibleSpace: Stack(
                fit: StackFit.expand,
                clipBehavior: Clip.none,  // 允许圆角盖探出 AppBar 底边
                children: [
                  // 只把 banner 进 FlexibleSpaceBar.background —— 保留 iOS 放大手感
                  FlexibleSpaceBar(
                    title: _bannerPath == null ? const Text('轮播图 Banner') : null,
                    titlePadding: const EdgeInsets.only(left: 16, bottom: 40),
                    background: SpringyBanner(
                      imagePath: _bannerPath,
                      fallback: _buildDefaultBanner(context),
                      onTap: _showBannerOptions,
                    ),
                  ),
                  // 圆角盖：bottom:-12 + height:36 向下探 12px 到 AppBar 底边以下，
                  // 压实下拉 stretch 时上层 banner 漏出的亚像素缝。
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: -12,
                    height: 36,  // 24 + 12，覆盖原 24 高弧 + 下探 12px
                    child: Container(
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surface,
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(24),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // 说明列表：接缝抗锯齿修复同源——surface 底色上探 12px 钻进 AppBar，
            // 盖住上滑静态缝；下拉动态缝由上层圆角盖兜底。
            SliverToBoxAdapter(
              child: Transform.translate(
                offset: const Offset(0, -12),
                child: Container(
                  color: Theme.of(context).colorScheme.surface,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 16),
                          Text(
                            'iOS 风格可拉伸 Banner',
                            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '下拉 Banner 有 iOS 橡皮筋拉伸回弹（衰减目标 80px）；'
                            '点击 Banner 弹出「选择并裁剪 / 移除」菜单，'
                            '图片经 BannerCropPage 自由裁剪后持久化。'
                            'Banner 与下方列表之间是无可见接缝的圆角过渡：'
                            '圆角盖下探 12px 修下拉动态缝，列表底色上探 12px 修上滑静态缝。',
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurface
                                      .withValues(alpha: 0.6),
                                  height: 1.6,
                                ),
                          ),
                          const SizedBox(height: 24),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDefaultBanner(BuildContext context) {
    return Container(
      color: Theme.of(context).colorScheme.primary,
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.add_photo_alternate,
              size: 48,
              color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.7),
            ),
            const SizedBox(height: 8),
            Text(
              '点击设置Banner',
              style: TextStyle(
                color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.7),
                fontSize: 14,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

void registerBannerDemo() {
  demoRegistry.register(BannerDemo());
}
