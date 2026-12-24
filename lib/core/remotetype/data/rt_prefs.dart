// RemoteType 本地偏好：可编排快捷键（含序列宏）+ 历史输入 + 手柄按钮摆位。

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'rt_constants.dart';

const _kShortcutsKeyV1 = 'rt_shortcuts_v1';
const _kShortcutsKeyV2 = 'rt_shortcuts_v2';
const _kHistoryKey = 'rt_input_history_v1';
const _kBarDisplayKey = 'rt_bar_display_v1';
const _kEnterModeKey = 'rt_enter_mode_v1';
const _kAutoPasteKey = 'rt_auto_paste_v1';
const _kClearLocalOnlyKey = 'rt_clear_local_only_v1';
const _kReplayClearPcKey = 'rt_replay_clear_pc_v1';
const _kTouchpadSensitivityKey = 'rt_touchpad_sensitivity_v1';
const _kCanvasLayoutKey = 'rt_canvas_layout_v1';
const _kCanvasLayoutsKey = 'rt_canvas_layouts_v1';
const _kCanvasBuiltinFactoryRevKey = 'rt_canvas_builtin_factory_rev';
const _kBleMouseDeviceIdKey = 'rt_ble_mouse_device_id_v1';
const _kBleMouseSensitivityKey = 'rt_ble_mouse_sensitivity_v1';

/// 内置预设 id（持久化键，禁止改动——改了等于丢用户当前布局）。
const String kRtCanvasPresetGame = 'game';

/// 轮盘布局（八向 dir8）；与 [kRtCanvasPresetGame] 方向键布局成对拆分。
const String kRtCanvasPresetGameWheel = 'game-wheel';
const String kRtCanvasPresetKeyboard = 'keyboard';
const String kRtCanvasPresetTouchpad = 'touchpad';

/// 内置预设：写字页（kind=writer，固定死不可编辑）。竖屏默认入口——
/// 连接后落到熟悉的打字页，横竖屏共用同一会话。
const String kRtCanvasPresetWriter = 'writer';

/// 已退役内置 id（旧盘可能仍出现；[rtEnsureBuiltinPresets] 会剔除）。
const String kRtCanvasPresetDefault = 'default';
const String kRtCanvasPresetTouchpadN = 'touchpad-n';

/// 已退役内置 id：输入页（连接后落到的打字页曾经做成画布里的满屏模块）。
/// 现在竖屏入口由固定死的「写字」布局接管——见 kRtCanvasPresetWriter。
const String kRtCanvasPresetInputPage = 'input-page';

/// 布局朝向（持久化字段，禁止改动取值）。横竖屏布局是两个隔离的集合：
/// 各有各的列表展示与激活位，互不串台。旧数据缺省按横屏读。
const String kRtCanvasOrientLandscape = 'landscape';
const String kRtCanvasOrientPortrait = 'portrait';

/// 模块 id（布局持久化的键，禁止改动——改了等于丢用户布局）。
const String kRtCanvasModuleTouchpad = 'touchpad';
const String kRtCanvasModuleInput = 'input';

/// 虚拟键盘（键盘布局主体：5 行 QWERTY + Fn 折叠，按键即发 hotkey）。
const String kRtCanvasModuleKb = 'kb';

/// 输入页（连接后落到的打字页整体：工具行 + 快捷键托盘 + composer）。
/// 竖屏默认布局的唯一模块；也可作为模块放进任意布局。
const String kRtCanvasModuleComposer = 'composer';

/// 方向轮盘（游戏布局的左手区：vpad_dpad 四向 + none 回中；可选八向补斜向）。
const String kRtCanvasModuleDpad = 'dpad';

/// 模拟摇杆（左 / 右）——补齐协议已支持（vpad_axis lx/ly/rx/ry）而手机端
/// 此前没有的能力：4 向轮盘只能「先上再右」，斜向走位的动作游戏多数不认。
const String kRtCanvasModuleStickL = 'stick-l';
const String kRtCanvasModuleStickR = 'stick-r';

/// 虚拟手柄键区（ABXY 面键 + LB/RB 肩键 + LT/RT 扳机）。
/// 1.7.0 起退役模块盒形态——不再作为画布模块登记（无锚点/无整搬/无缩放盒），
/// 13 键直接以画布为参考系逐键编排；本常量仅剩持久化兼容职责
/// （旧布局 modules['vpad'] 条目在 fromJson 里翻译成键级显隐后剔除）。
const String kRtCanvasModuleVpad = 'vpad';

/// 手柄键名清单（vpad 持久化键 = 'vpad:<名>'，与键区渲染顺序同源）。
/// 13 键 = 协议面键全量：ABXY + LB/RB + BACK/START/GUIDE + L3/R3，
/// 外加 LT/RT 扳机（trigger 通道）。
const List<String> rtVpadKeyOrder = [
  'lb',
  'lt',
  'rt',
  'rb',
  'back',
  'start',
  'guide',
  'y',
  'x',
  'b',
  'a',
  'l3',
  'r3',
];

/// 文件模块（v0.8.0+：第一个能力 = 实时拍照直进电脑剪贴板；
/// 后续文件类能力——相册图 / 任意文件传输——都挂在这一模块下扩展）。
const String kRtCanvasModuleFiles = 'files';

/// 画布按钮形状：pill = 圆角胶囊（常规快捷键）；circle = 圆形（手柄键）。
enum RtCanvasButtonShape { pill, circle }

/// 布局种类：决定这一条布局由哪套渲染器接管。
///
/// RT 的所有布局都是「可插拔」的——页面按当前激活布局的 kind 选渲染路径，
/// 不再靠页面级布尔态（过去的 _canvasMode）切两套写死的页面：
///   · writer —— 写字页（固定形态，不做模块化编排；竖屏专属）
///   · canvas —— 画布（模块锚点 + 按钮位编排）
enum RtLayoutKind {
  writer,
  canvas;

  /// 持久化取值（禁止改动——改了等于丢用户布局）。
  String get id => switch (this) {
    RtLayoutKind.writer => 'writer',
    RtLayoutKind.canvas => 'canvas',
  };

  /// 读侧兜底：未知/缺省一律按画布（旧数据全是画布布局）。
  static RtLayoutKind fromId(String? raw) =>
      raw == 'writer' ? RtLayoutKind.writer : RtLayoutKind.canvas;
}

/// 比例值钳回 0.05..1.0（宽高/坐标类持久化字段共用；异常/缺型回 null）。
double? _clampFraction(dynamic v) =>
    v is num ? v.toDouble().clamp(0.05, 1.0).toDouble() : null;

/// 模块「未指定宽高时」的兜底规格（内置预设 / 画布渲染 / sheet 缩略图
/// 三处共用的单一事实源；与原画布默认值一致）。
const double kRtCanvasPadDefW = 0.54, kRtCanvasPadDefH = 0.84;
const double kRtCanvasInputDefW = 0.46, kRtCanvasInputDefH = 0.18;
const _kMaxHistory = 40;

/// 快捷键托盘的显示配置（与快捷键数据分离——只是外观，不影响发送内容）。
class RtBarDisplay {
  const RtBarDisplay({required this.showDetail, required this.rows});

  /// true：序列 chip 显示 ×N·ms 与逐条 chord 预览；false：只显示名字。
  final bool showDetail;

  /// 托盘行数：1 = 单行横向滑动；2 = 双行（各占一半，仍横向滑动）。
  /// 更多行会让托盘吃掉半个输入页——不做。
  final int rows;

  static const RtBarDisplay defaults = RtBarDisplay(showDetail: false, rows: 1);

  RtBarDisplay copyWith({bool? showDetail, int? rows}) => RtBarDisplay(
    showDetail: showDetail ?? this.showDetail,
    rows: rows ?? this.rows,
  );

  Map<String, dynamic> toJson() => {'showDetail': showDetail, 'rows': rows};

  factory RtBarDisplay.fromJson(Map<String, dynamic> j) => RtBarDisplay(
    showDetail: j['showDetail'] == true,
    rows: j['rows'] == 2 ? 2 : 1,
  );
}

/// 一组按键（末位主键、其余修饰键）。与原协议层 `hotkey` 字段形状一一对应。
class RtChord {
  const RtChord({required this.keys});
  final List<String> keys;

  /// 与原 RtShortcutItem.keys 兼容。
  RtChord.fromLegacy(List<String> legacy) : keys = List<String>.of(legacy);

  Map<String, dynamic> toJson() => {'keys': keys};

  factory RtChord.fromJson(Map<String, dynamic> j) {
    final raw = j['keys'];
    return RtChord(
      keys: raw is List ? raw.map((e) => e.toString()).toList() : const [],
    );
  }
}

/// 一条序列宏（1..N 个 chord + 共同的毫秒间隔）。
///
/// v2 模型；兼容读 v1（每条 RtShortcutItem = 单 chord + intervalMs=0）。写入
/// 全部走 v2 键，原 v1 键保留只读（不擦，避免突然清空用户数据，但也不再向
/// v1 回写）。
class RtShortcutItem {
  const RtShortcutItem({
    required this.id,
    required this.label,
    required this.chords,
    required this.intervalMs,
  });

  final String id;
  final String label;
  final List<RtChord> chords;
  final int intervalMs;

  /// v1 兼容构造：单 chord、无间隔。
  factory RtShortcutItem.single({
    required String id,
    required String label,
    required List<String> keys,
  }) {
    return RtShortcutItem(
      id: id,
      label: label,
      chords: [RtChord(keys: List<String>.of(keys))],
      intervalMs: 0,
    );
  }

  /// 序列长度为 0 是非法（防御性，正常流程不会构造出来）。
  bool get isValid => chords.isNotEmpty;

  Map<String, dynamic> toJson() => {
    'id': id,
    'label': label,
    'chords': [for (final c in chords) c.toJson()],
    'intervalMs': intervalMs,
  };

  factory RtShortcutItem.fromJson(Map<String, dynamic> j) {
    final id = j['id']?.toString() ?? '';
    final label = j['label']?.toString() ?? '';
    final intervalMs = (j['intervalMs'] as num?)?.toInt() ?? 0;
    // v2 形状
    final rawChords = j['chords'];
    if (rawChords is List && rawChords.isNotEmpty) {
      final chords = <RtChord>[];
      for (final c in rawChords.whereType<Map>()) {
        final chord = RtChord.fromJson(c.cast<String, dynamic>());
        if (chord.keys.isNotEmpty) chords.add(chord);
      }
      if (chords.isNotEmpty) {
        return RtShortcutItem(
          id: id,
          label: label,
          chords: chords,
          intervalMs: intervalMs,
        );
      }
    }
    // v1 形状：单 keys 数组 → 包成 1 个 chord
    final rawKeys = j['keys'];
    if (rawKeys is List && rawKeys.isNotEmpty) {
      final keys = rawKeys.map((e) => e.toString()).toList();
      return RtShortcutItem.single(id: id, label: label, keys: keys);
    }
    return RtShortcutItem(
      id: id,
      label: label,
      chords: const [],
      intervalMs: 0,
    );
  }
}

/// 默认快捷键（与 [kShortcutPresets] / [kShortcutLabels] 对齐）。
List<RtShortcutItem> kDefaultRtShortcuts() {
  final n = kShortcutPresets.length;
  return [
    for (var i = 0; i < n; i++)
      RtShortcutItem.single(
        id: 'default_$i',
        label: kShortcutLabels[i],
        keys: List<String>.of(kShortcutPresets[i]),
      ),
  ];
}

/// 横屏画布模块锚点：显隐 + 归一化中心（0..1）+ 归一化宽高。
class RtCanvasAnchor {
  const RtCanvasAnchor({
    required this.visible,
    required this.x,
    required this.y,
    this.w,
    this.h,
    this.dir8 = false,
    this.hit = 1.0,
  });

  final bool visible;
  final double x;
  final double y;

  /// 归一化宽高（相对画布，0..1）；null = 用模块内置默认（旧数据兼容）。
  final double? w;
  final double? h;

  /// 方向模式（仅轮盘模块有意义）：false = 四向（默认）；true = 八向补斜向。
  /// 稀疏持久化——四向不落字段，旧数据读入按缺省兜底。
  final bool dir8;

  /// 四向判定区域倍率（仅轮盘模块四向模式有意义）：1.0 = 与视觉十字同形。
  /// 稀疏持久化——默认不落字段，旧数据读入按 1.0 兜底；读写都钳在
  /// [kRtCanvasDpadHitMin, kRtCanvasDpadHitMax]。
  final double hit;

  RtCanvasAnchor copyWith({
    bool? visible,
    double? x,
    double? y,
    double? w,
    double? h,
    bool? dir8,
    double? hit,
  }) => RtCanvasAnchor(
    visible: visible ?? this.visible,
    x: x ?? this.x,
    y: y ?? this.y,
    w: w ?? this.w,
    h: h ?? this.h,
    dir8: dir8 ?? this.dir8,
    hit: hit ?? this.hit,
  );

  Map<String, dynamic> toJson() => {
    'v': visible,
    'x': x,
    'y': y,
    if (w != null) 'w': w,
    if (h != null) 'h': h,
    if (dir8) 'd8': true,
    if (hit != 1.0) 'hit': hit,
  };

  factory RtCanvasAnchor.fromJson(Map<String, dynamic> j) => RtCanvasAnchor(
    // 坐标异常一律钳回画布内（拖动越界的旧数据自愈），不丢整条。
    visible: j['v'] == true,
    x: (j['x'] is num ? (j['x'] as num).toDouble() : 0.5)
        .clamp(0.0, 1.0)
        .toDouble(),
    y: (j['y'] is num ? (j['y'] as num).toDouble() : 0.5)
        .clamp(0.0, 1.0)
        .toDouble(),
    w: _clampFraction(j['w']),
    h: _clampFraction(j['h']),
    dir8: j['d8'] == true,
    hit: (j['hit'] is num ? (j['hit'] as num).toDouble() : 1.0).clamp(
      kRtCanvasDpadHitMin,
      kRtCanvasDpadHitMax,
    ),
  );
}

/// 画布按钮尺寸倍率上下限（编辑拖动与持久化读入同一处钳制——单一事实源）。
const double kRtCanvasBtnScaleMin = 0.6;
const double kRtCanvasBtnScaleMax = 2.2;

/// 方向模块四向判定区域倍率上下限（1.0 = 与视觉十字同形；编辑面板滑杆与
/// 持久化读入同一处钳制——单一事实源）。
const double kRtCanvasDpadHitMin = 0.6;
const double kRtCanvasDpadHitMax = 1.6;

/// 画布按钮位：归一化中心 + 尺寸倍率 + 画布内可见性 + 形状。
/// （快捷键的「有哪些」归打字页编辑器，「显示哪些」归这里的 v。）
class RtCanvasButtonPos {
  const RtCanvasButtonPos({
    required this.x,
    required this.y,
    this.s = 1.0,
    this.v = true,
    this.shape = RtCanvasButtonShape.pill,
  });

  final double x;
  final double y;

  /// 尺寸倍率（乘在按钮基准规格上）。
  final double s;

  /// 画布内可见性。仅当 id 已写入布局 buttons 时才参与渲染：
  /// v=true 使用态显示；v=false 编辑态幽灵可点回；未收录 = 任何形态都
  /// 不出现（编辑态也不出幽灵，收录入口在编辑工具面板「快捷键按钮」区）。
  final bool v;

  /// 形状：圆形（手柄键，短键名居中）/ 胶囊（默认，完整标签）。
  final RtCanvasButtonShape shape;

  RtCanvasButtonPos copyWith({
    double? x,
    double? y,
    double? s,
    bool? v,
    RtCanvasButtonShape? shape,
  }) => RtCanvasButtonPos(
    x: x ?? this.x,
    y: y ?? this.y,
    s: s ?? this.s,
    v: v ?? this.v,
    shape: shape ?? this.shape,
  );

  Map<String, dynamic> toJson() => {
    'x': x,
    'y': y,
    's': s,
    'v': v,
    // 旧形状（胶囊）不写——旧版本读到未知 shape 字段也能按缺省兜底。
    if (shape == RtCanvasButtonShape.circle) 'shape': 'circle',
  };

  factory RtCanvasButtonPos.fromJson(Map<String, dynamic> j) =>
      RtCanvasButtonPos(
        x: (j['x'] is num ? (j['x'] as num).toDouble() : 0.5)
            .clamp(0.0, 1.0)
            .toDouble(),
        y: (j['y'] is num ? (j['y'] as num).toDouble() : 0.5)
            .clamp(0.0, 1.0)
            .toDouble(),
        // 旧形状（只有 x/y）兼容读：s/v 缺省即默认；倍率钳到编辑限位
        // （与拖动缩放同一对常量，存的和调的不会是两套范围）。
        s: (j['s'] is num ? (j['s'] as num).toDouble() : 1.0)
            .clamp(kRtCanvasBtnScaleMin, kRtCanvasBtnScaleMax)
            .toDouble(),
        v: j['v'] != false,
        shape: j['shape'] == 'circle'
            ? RtCanvasButtonShape.circle
            : RtCanvasButtonShape.pill,
      );
}

/// 手柄键编排态（键级直编排，1.7.0 起——不再有「手柄」模块盒）。
///
/// v = 键显隐（缺省 true）。x/y/s 全可空：null = 出厂几何（像素级按画布
/// 尺寸实时重算，菱形间距不随宽高比变形）；键被拖动/缩放落定后写画布
/// 归一化比例（此后位置恒定，不再随尺寸重排）。序列化稀疏——全缺省落 {}，
/// 旧版本读到未知 'vk' 字段会忽略（降级丢键级编排，可接受）。
class RtVpadKeyState {
  const RtVpadKeyState({this.v = true, this.x, this.y, this.s});

  /// 键显隐。false = 使用态不渲染、编辑态幽灵轮廓（点击开）。
  final bool v;

  /// 键中心画布归一化坐标（0..1）；null = 出厂位。
  final double? x;
  final double? y;

  /// 尺寸倍率（乘在出厂尺寸上）；null = 1.0。
  final double? s;

  bool get hasPosition => x != null && y != null;

  RtVpadKeyState copyWith({
    bool? v,
    Object? x = _kSentinel,
    Object? y = _kSentinel,
    double? s,
  }) => RtVpadKeyState(
    v: v ?? this.v,
    // x/y 三态：不给 = 保留原值；给 null = 清回出厂位（拖回不出厂，仅迁移用）。
    x: identical(x, _kSentinel) ? this.x : x as double?,
    y: identical(y, _kSentinel) ? this.y : y as double?,
    s: s ?? this.s,
  );

  Map<String, dynamic> toJson() => {
    if (!v) 'v': false,
    if (x != null) 'x': x,
    if (y != null) 'y': y,
    if (s != null) 's': s,
  };

  factory RtVpadKeyState.fromJson(Map<String, dynamic> j) => RtVpadKeyState(
    v: j['v'] != false,
    x: _clampFraction(j['x']),
    y: _clampFraction(j['y']),
    s: (j['s'] is num ? (j['s'] as num).toDouble() : null)?.clamp(
      kRtCanvasBtnScaleMin,
      kRtCanvasBtnScaleMax,
    ),
  );

  static const Object _kSentinel = Object();
}

/// 横屏画布命名布局。[orientation] 把布局钉在某一朝向：横竖屏是两个隔离
/// 的集合（各自展示、各自激活），自定义创建时二选一。
class RtCanvasNamedLayout {
  const RtCanvasNamedLayout({
    required this.id,
    required this.name,
    required this.builtIn,
    required this.data,
    this.orientation = kRtCanvasOrientLandscape,
    this.kind = RtLayoutKind.canvas,
    this.editable = true,
  });
  final String id;
  final String name;
  final bool builtIn;

  /// 横屏 / 竖屏（kRtCanvasOrient*）。旧数据缺省横屏。
  final String orientation;

  /// 这一条布局的渲染形态（画布 / 写字页）。
  final RtLayoutKind kind;

  /// 是否允许编排编辑。false = 固定死的默认布局（出厂代码即最终形态，
  /// 持久化里的改动一律忽略，用户也不能重命名/删除/改摆放）。
  final bool editable;

  final RtCanvasLayout data;
  RtCanvasNamedLayout copyWith({
    String? name,
    bool? builtIn,
    RtCanvasLayout? data,
    String? orientation,
    RtLayoutKind? kind,
    bool? editable,
  }) => RtCanvasNamedLayout(
    id: id,
    name: name ?? this.name,
    builtIn: builtIn ?? this.builtIn,
    data: data ?? this.data,
    orientation: orientation ?? this.orientation,
    kind: kind ?? this.kind,
    editable: editable ?? this.editable,
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'builtIn': builtIn,
    // 横屏不落字段（旧版本读到未知 orientation 也能按缺省兜底）。
    if (orientation != kRtCanvasOrientLandscape) 'or': orientation,
    // 非画布布局才落 kind（画布是缺省值，省字段保兼容）。
    if (kind != RtLayoutKind.canvas) 'k': kind.id,
    // 可编辑是缺省值；只有固定死的布局才落 false。
    if (!editable) 'ed': false,
    'data': data.toJson(),
  };
  factory RtCanvasNamedLayout.fromJson(Map<String, dynamic> j) =>
      RtCanvasNamedLayout(
        id: j['id']?.toString() ?? '',
        name: j['name']?.toString() ?? '',
        builtIn: j['builtIn'] == true,
        orientation: j['or'] == kRtCanvasOrientPortrait
            ? kRtCanvasOrientPortrait
            : kRtCanvasOrientLandscape,
        kind: RtLayoutKind.fromId(j['k']?.toString()),
        editable: j['ed'] != false,
        data: RtCanvasLayout.fromJson(
          j['data'] is Map
              ? (j['data'] as Map).cast<String, dynamic>()
              : const <String, dynamic>{},
        ),
      );
}

/// 画布布局集：列表 + 分朝向激活 id。横竖屏各自记激活（隔离）；空表 =
/// 首跑由页面铺内置。
class RtCanvasLayouts {
  const RtCanvasLayouts({
    this.list = const [],
    this.activeId = kRtCanvasPresetTouchpad,
    this.activeIdPortrait = '',
  });
  final List<RtCanvasNamedLayout> list;

  /// 横屏激活布局 id。
  final String activeId;

  /// 竖屏激活布局 id。空 = 由 [activeFor] 兜底（真竖屏自定义 → 双朝向触控屏）。
  final String activeIdPortrait;

  /// 指定朝向的激活布局：横屏看 [activeId]，竖屏看 [activeIdPortrait]。
  /// 竖屏兜底顺序：真竖屏布局（内置输入页）→ 双朝向横屏布局（不锁横屏，
  /// 如触控屏）→ null；横屏兜底优先横屏条目（不落到竖屏布局）。
  RtCanvasNamedLayout? activeFor(String orientation) {
    final wantPortrait = orientation == kRtCanvasOrientPortrait;
    final id = wantPortrait ? activeIdPortrait : activeId;
    if (id.isNotEmpty) {
      for (final p in list) {
        if (p.id == id && rtCanvasLayoutUsableIn(orientation, p)) return p;
      }
    }
    if (wantPortrait) {
      for (final p in list) {
        if (p.orientation == kRtCanvasOrientPortrait) return p;
      }
      for (final p in list) {
        if (rtCanvasLayoutUsableIn(kRtCanvasOrientPortrait, p)) return p;
      }
      return null;
    }
    for (final p in list) {
      if (p.orientation == kRtCanvasOrientLandscape &&
          p.kind != RtLayoutKind.writer) {
        return p;
      }
    }
    // 兜底也跳过写字页（横屏无写字形态）——否则横屏会落到一张写字页。
    for (final p in list) {
      if (p.kind != RtLayoutKind.writer) return p;
    }
    return null;
  }

  RtCanvasNamedLayout? get active => activeFor(kRtCanvasOrientLandscape);
  RtCanvasLayout get activeData => active?.data ?? const RtCanvasLayout();

  /// 该 id 对应布局所属朝向（查不到回横屏）。
  String orientationOf(String id) {
    for (final p in list) {
      if (p.id == id) return p.orientation;
    }
    return kRtCanvasOrientLandscape;
  }

  RtCanvasLayouts withActive(String id) => withActiveFor(orientationOf(id), id);

  /// 切换指定朝向的激活布局（id 须在该朝向可用——含双朝向触控屏）。
  RtCanvasLayouts withActiveFor(String orientation, String id) {
    final hit = list.any(
      (p) => p.id == id && rtCanvasLayoutUsableIn(orientation, p),
    );
    if (!hit) return this;
    if (orientation == kRtCanvasOrientPortrait) {
      if (activeIdPortrait == id) return this;
      return RtCanvasLayouts(
        list: list,
        activeId: activeId,
        activeIdPortrait: id,
      );
    }
    if (activeId == id) return this;
    return RtCanvasLayouts(
      list: list,
      activeId: id,
      activeIdPortrait: activeIdPortrait,
    );
  }

  RtCanvasLayouts withList(List<RtCanvasNamedLayout> list) => RtCanvasLayouts(
    list: list,
    activeId: activeId,
    activeIdPortrait: activeIdPortrait,
  );

  /// 更新指定朝向当前激活布局的数据。
  RtCanvasLayouts withUpdatedActiveFor(
    String orientation,
    RtCanvasLayout data,
  ) {
    final cur = activeFor(orientation);
    if (cur == null) return this;
    final next = <RtCanvasNamedLayout>[];
    var replaced = false;
    for (final p in list) {
      if (!replaced && p.id == cur.id) {
        next.add(p.copyWith(data: data));
        replaced = true;
      } else {
        next.add(p);
      }
    }
    return RtCanvasLayouts(
      list: next,
      activeId: activeId,
      activeIdPortrait: activeIdPortrait,
    );
  }

  RtCanvasLayouts withUpdatedActive(RtCanvasLayout data) =>
      withUpdatedActiveFor(kRtCanvasOrientLandscape, data);

  /// 重命名指定布局（不可变更新；id 不存在时原样返回）。
  RtCanvasLayouts withRenamed(String id, String name) {
    final next = <RtCanvasNamedLayout>[];
    var hit = false;
    for (final p in list) {
      if (p.id == id) {
        next.add(p.copyWith(name: name));
        hit = true;
      } else {
        next.add(p);
      }
    }
    return hit
        ? RtCanvasLayouts(
            list: next,
            activeId: activeId,
            activeIdPortrait: activeIdPortrait,
          )
        : this;
  }

  String nextCustomId() {
    var n = 1;
    final ids = list.map((p) => p.id).toSet();
    while (ids.contains('custom-$n')) {
      n += 1;
    }
    return 'custom-$n';
  }

  Map<String, dynamic> toJson() => {
    'list': [for (final p in list) p.toJson()],
    'activeId': activeId,
    if (activeIdPortrait.isNotEmpty) 'activeN': activeIdPortrait,
  };
  factory RtCanvasLayouts.fromJson(Map<String, dynamic> j) {
    final rawList = j['list'];
    final list = <RtCanvasNamedLayout>[];
    if (rawList is List) {
      for (final e in rawList.whereType<Map>()) {
        final entry = RtCanvasNamedLayout.fromJson(e.cast<String, dynamic>());
        if (entry.id.isEmpty || entry.name.isEmpty) continue;
        list.add(entry);
      }
    }
    final rawActive = j['activeId']?.toString() ?? '';
    final activeId = list.any((p) => p.id == rawActive)
        ? rawActive
        : kRtCanvasPresetTouchpad;
    // 竖屏激活：存盘值在竖屏可用（真竖屏或双朝向触控屏）才用；否则
    // 兜底第一条竖屏可用（再没有就留空，读侧 activeFor 继续兜）。
    final rawActiveN = j['activeN']?.toString() ?? '';
    var activeIdPortrait = '';
    if (rawActiveN.isNotEmpty) {
      for (final p in list) {
        if (p.id == rawActiveN &&
            rtCanvasLayoutUsableIn(kRtCanvasOrientPortrait, p)) {
          activeIdPortrait = rawActiveN;
          break;
        }
      }
    }
    if (activeIdPortrait.isEmpty) {
      // 优先真竖屏条目，再退到双朝向（触控屏）——与 activeFor 兜底顺序一致。
      for (final p in list) {
        if (p.orientation == kRtCanvasOrientPortrait) {
          activeIdPortrait = p.id;
          break;
        }
      }
    }
    if (activeIdPortrait.isEmpty) {
      for (final p in list) {
        if (rtCanvasLayoutUsableIn(kRtCanvasOrientPortrait, p)) {
          activeIdPortrait = p.id;
          break;
        }
      }
    }
    return RtCanvasLayouts(
      list: list,
      activeId: activeId,
      activeIdPortrait: activeIdPortrait,
    );
  }
}

/// 横屏画布布局：模块（触摸板 / 输入框 / 键盘 / 轮盘）锚点 + 按钮位 +
/// 手柄键区键级编排（vpad）。空表 = 首跑，画布用内置默认布局。
/// 删掉的按钮残位无害（同 id 回归原位）。
class RtCanvasLayout {
  const RtCanvasLayout({
    this.modules = const {},
    this.buttons = const {},
    this.vpad = const {},
    this.vpadOn = false,
    this.hideShortcuts = false,
  });

  final Map<String, RtCanvasAnchor> modules;
  final Map<String, RtCanvasButtonPos> buttons;

  /// 手柄键区键级编排（键名 → 态；缺条目 = 出厂几何 + 可见）。
  /// 1.7.0 起接替退役的 vpad 模块盒（旧 buttons 'vpad:' 前缀条目与
  /// modules['vpad'] 锚点在 [fromJson] 自动翻译到这里）。
  final Map<String, RtVpadKeyState> vpad;

  /// 手柄键区区块开关（「这个布局带不带手柄」的显式边界）。false = 整区
  /// 不渲染、不参与锁横屏判定（触控屏/键盘布局没有手柄）；true = 键区
  /// 在场，各键按 vpad 的 v 渲染（缺条目 = 出厂几何 + 可见）。
  /// 与键级 v 分两层：vpadOn 管区块在不在，v 管单键显隐（组开关批量翻 v）。
  final bool vpadOn;

  /// true = 此布局不渲染快捷键按钮（游戏布局 = 纯手柄，按钮区归手柄键区）。
  final bool hideShortcuts;

  RtCanvasLayout withModule(String id, RtCanvasAnchor anchor) => RtCanvasLayout(
    modules: Map.of(modules)..[id] = anchor,
    buttons: buttons,
    vpad: vpad,
    vpadOn: vpadOn,
    hideShortcuts: hideShortcuts,
  );

  RtCanvasLayout withButton(String id, RtCanvasButtonPos pos) => RtCanvasLayout(
    modules: modules,
    buttons: Map.of(buttons)..[id] = pos,
    vpad: vpad,
    vpadOn: vpadOn,
    hideShortcuts: hideShortcuts,
  );

  /// 手柄单键编排回写（整条替换该键的态，调用方带全量字段）。
  /// 写键即视为手柄区在场（vpadOn = true）——面板键行/画布幽灵点开等
  /// 入口不必各自记得开区块。
  RtCanvasLayout withVpadKey(String key, RtVpadKeyState state) =>
      RtCanvasLayout(
        modules: modules,
        buttons: buttons,
        vpad: Map.of(vpad)..[key] = state,
        vpadOn: true,
        hideShortcuts: hideShortcuts,
      );

  /// 手柄键区区块开关回写（只翻开关，不动键级 v——重开区块恢复各键原显隐）。
  RtCanvasLayout withVpadOn(bool on) => RtCanvasLayout(
    modules: modules,
    buttons: buttons,
    vpad: vpad,
    vpadOn: on,
    hideShortcuts: hideShortcuts,
  );

  Map<String, dynamic> toJson() => {
    'modules': {for (final e in modules.entries) e.key: e.value.toJson()},
    'buttons': {for (final e in buttons.entries) e.key: e.value.toJson()},
    if (vpad.isNotEmpty)
      'vk': {for (final e in vpad.entries) e.key: e.value.toJson()},
    // vk 在场时 vo 必须显式落盘（含 false）：读侧对「vk 有、vo 缺」按旧
    // 语义兜底为开，off 不落盘就活不过重进（整区每次重进都会重新显示）。
    // vk 空时不写——无手柄布局维持旧形状（缺字段 = 缺省关）。
    if (vpadOn || vpad.isNotEmpty) 'vo': vpadOn,
    if (hideShortcuts) 'hs': true,
  };

  factory RtCanvasLayout.fromJson(Map<String, dynamic> j) {
    // 坏条目只丢自己（is 判型而非 as 强转——强转抛错会把整表兜底掉）。
    final modules = <String, RtCanvasAnchor>{};
    final rawModules = j['modules'];
    if (rawModules is Map) {
      for (final e in rawModules.entries) {
        if (e.value is! Map) continue;
        final jm = (e.value as Map).cast<String, dynamic>();
        // 坐标坏形（类型不对）整条丢弃——缺省可兜底，坏形兜底会凭空挪模块。
        if (jm['x'] is! num || jm['y'] is! num) continue;
        modules[e.key.toString()] = RtCanvasAnchor.fromJson(jm);
      }
    }
    final buttons = <String, RtCanvasButtonPos>{};
    final rawButtons = j['buttons'];
    if (rawButtons is Map) {
      for (final e in rawButtons.entries) {
        if (e.value is! Map) continue;
        final jb = (e.value as Map).cast<String, dynamic>();
        if (jb['x'] is! num || jb['y'] is! num) continue; // 同上：坏形整条丢弃
        buttons[e.key.toString()] = RtCanvasButtonPos.fromJson(jb);
      }
    }
    // ---- 手柄键区迁移（模块盒 → 键级直编排，一次性读侧翻译）----
    // ① 旧 buttons 的 'vpad:<key>' 条目（盒内比例位，盒≈全画布，比例
    //    直接当画布比例解释，视觉偏差 2~8%）搬进 vpad map。
    final vpad = <String, RtVpadKeyState>{};
    var vpadOn = j['vo'] == true;
    final rawVk = j['vk'];
    if (rawVk is Map) {
      // 「vk 有、vo 缺」= 键级编排旧数据（旧版本写键即置开、从不落「关」
      // 态）→ 区块兜底为开；显式 vo:false 是区块开关语义，信任它不强制翻
      // （否则「编辑过键再收起整区」活不过重进——收起每次重进都被翻回）。
      if (!j.containsKey('vo')) vpadOn = true;
      for (final e in rawVk.entries) {
        if (e.value is! Map) continue;
        vpad[e.key.toString()] = RtVpadKeyState.fromJson(
          (e.value as Map).cast<String, dynamic>(),
        );
      }
    }
    final staleButtons = <String>[];
    for (final e in buttons.entries) {
      if (!e.key.startsWith('vpad:')) continue;
      final key = e.key.substring('vpad:'.length);
      if (!rtVpadKeyOrder.contains(key)) continue;
      final pos = e.value;
      vpad[key] = RtVpadKeyState(v: pos.v, x: pos.x, y: pos.y, s: pos.s);
      staleButtons.add(e.key);
      vpadOn = true;
    }
    for (final k in staleButtons) {
      buttons.remove(k);
    }
    // ② 旧 modules['vpad'] 锚点：带过手柄模块的布局区块置开；visible=false
    //    = 用户关过手柄区 → 13 键全部翻 v=false。锚点条目一律剔除
    //    （模块盒已退役，渲染不再认它）。
    final legacyVpad = modules.remove(kRtCanvasModuleVpad);
    if (legacyVpad != null) {
      vpadOn = true;
      if (!legacyVpad.visible) {
        for (final key in rtVpadKeyOrder) {
          vpad[key] = (vpad[key] ?? const RtVpadKeyState()).copyWith(v: false);
        }
      }
    }
    return RtCanvasLayout(
      modules: modules,
      buttons: buttons,
      vpad: vpad,
      vpadOn: vpadOn,
      hideShortcuts: j['hs'] == true,
    );
  }
}

/// 该布局是否「锁定横屏」（竖屏下不可用，旋转过去要弹提示层而不是静默
/// 切换）：判定 = 含任何可见的横屏专用操作模块（轮盘 / 虚拟键盘——这些
/// 模块的键位排布以横屏双手拇指位为前提），或手柄键区区块在场且有任一键
/// 处于渲染可见态。触摸板 / 输入框 / 快捷按钮布局旋转时静默切对侧激活。
/// 纯函数，规则改动须同步单测。
bool rtCanvasLayoutLocksLandscape(RtCanvasLayout data) {
  const lockedModules = {kRtCanvasModuleDpad, kRtCanvasModuleKb};
  for (final e in data.modules.entries) {
    if (lockedModules.contains(e.key) && e.value.visible) return true;
  }
  // 手柄键区（键级直编排，无模块盒）：区块在场且任一键渲染可见即锁横屏。
  // 缺条目 = 缺省可见（出厂几何渲染）；只有显式 v=false（组开关关掉）才
  // 算无键。vpadOn=false 的布局（触控屏/键盘）整区不在场，不锁。
  if (!data.vpadOn) return false;
  for (final key in rtVpadKeyOrder) {
    if ((data.vpad[key] ?? const RtVpadKeyState()).v) return true;
  }
  return false;
}

/// 布局在指定朝向是否可用：同朝向条目；或竖屏下「不锁横屏」的横屏条目
/// （原型触控屏双朝向）。写字页（kind=writer）只属竖屏——横屏下不可用。
/// 纯函数，规则改动须同步单测。
bool rtCanvasLayoutUsableIn(String orientation, RtCanvasNamedLayout entry) {
  // 写字页固定竖屏：横屏没有写字页形态（横屏只有画布）。
  if (entry.kind == RtLayoutKind.writer) {
    return orientation == kRtCanvasOrientPortrait;
  }
  if (entry.orientation == orientation) return true;
  return orientation == kRtCanvasOrientPortrait &&
      entry.orientation == kRtCanvasOrientLandscape &&
      !rtCanvasLayoutLocksLandscape(entry.data);
}

class RtPrefs {
  RtPrefs._();

  static Future<List<RtShortcutItem>> loadShortcuts() async {
    final p = await SharedPreferences.getInstance();
    // 优先读 v2；落空再读 v1（升上来的数据不强行回写，让用户改一次再落 v2）。
    final v2 = p.getString(_kShortcutsKeyV2);
    if (v2 != null && v2.isNotEmpty) {
      final parsed = _decodeShortcuts(v2);
      if (parsed.isNotEmpty) return parsed;
    }
    final v1 = p.getString(_kShortcutsKeyV1);
    if (v1 != null && v1.isNotEmpty) {
      final parsed = _decodeShortcuts(v1);
      if (parsed.isNotEmpty) return parsed;
    }
    return kDefaultRtShortcuts();
  }

  static List<RtShortcutItem> _decodeShortcuts(String raw) {
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map>()
          .map((e) => RtShortcutItem.fromJson(e.cast<String, dynamic>()))
          .where((e) => e.isValid)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<void> saveShortcuts(List<RtShortcutItem> items) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(
      _kShortcutsKeyV2,
      jsonEncode(items.map((e) => e.toJson()).toList()),
    );
  }

  static Future<RtBarDisplay> loadBarDisplay() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_kBarDisplayKey);
    if (raw == null || raw.isEmpty) return RtBarDisplay.defaults;
    try {
      return RtBarDisplay.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return RtBarDisplay.defaults;
    }
  }

  static Future<void> saveBarDisplay(RtBarDisplay d) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_kBarDisplayKey, jsonEncode(d.toJson()));
  }

  /// 回车注入方式：'enter' = 发送 / 'shift_enter' = 换行。
  ///
  /// 这对开关原是写字页工具行上的两颗小按钮（页面级内存态，切走即丢）。
  /// 现在归到 RT 设置里持久化——换行/发送是「我在哪个 App 里打字」的偏好，
  /// 不该每次进页面重选。
  static Future<String> loadEnterMode() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_kEnterModeKey);
    return raw == 'shift_enter' ? 'shift_enter' : 'enter';
  }

  static Future<void> saveEnterMode(String mode) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(
      _kEnterModeKey,
      mode == 'shift_enter' ? 'shift_enter' : 'enter',
    );
  }

  /// 文件模块发送成功后是否**自动 Ctrl+V**（v1.5.0+）。
  ///
  /// 开启后图片/文件送达电脑剪贴板，fr 等 [kRtAutoPasteDelayMs] 再发一条
  /// ctrl+v hotkey——内容直接贴进 PC 当前焦点窗口，省一次手动粘贴。
  /// 默认关：自动粘贴打进「此刻聚焦的窗口」，不是所有场景都合意。
  static Future<bool> loadAutoPaste() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_kAutoPasteKey) ?? false;
  }

  static Future<void> saveAutoPaste(bool value) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_kAutoPasteKey, value);
  }

  /// 「清空」是否只影响本地输入框（默认 true）。
  ///
  /// true：清空只清手机端输入，不发空快照——不碰电脑端已经输入的内容
  /// （常见于清掉没送达 / 残留的本地文字）。
  /// false：清空时同步把电脑端 mirror 里相同长度内容一并回删。
  static Future<bool> loadClearLocalOnly() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_kClearLocalOnlyKey) ?? true;
  }

  static Future<void> saveClearLocalOnly(bool value) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_kClearLocalOnlyKey, value);
  }

  /// 「重放」前是否先清空电脑端相同长度字符串（默认 false）。
  ///
  /// false（默认）：只把当前全文作为一次新输入重放，不先发空快照。
  /// true：先发空快照把电脑端 mirror 清零（回删相同长度），再重发全文。
  static Future<bool> loadReplayClearPc() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_kReplayClearPcKey) ?? false;
  }

  static Future<void> saveReplayClearPc(bool value) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_kReplayClearPcKey, value);
  }

  static Future<List<String>> loadHistory() async {
    final p = await SharedPreferences.getInstance();
    return p.getStringList(_kHistoryKey) ?? const [];
  }

  /// 新记录插到最前；去重（同文提到最前）；上限 [_kMaxHistory]。
  static Future<List<String>> pushHistory(String text) async {
    final t = text.trim();
    if (t.isEmpty) return loadHistory();
    final p = await SharedPreferences.getInstance();
    final cur = p.getStringList(_kHistoryKey) ?? <String>[];
    cur.remove(t);
    cur.insert(0, t);
    if (cur.length > _kMaxHistory) {
      cur.removeRange(_kMaxHistory, cur.length);
    }
    await p.setStringList(_kHistoryKey, cur);
    return cur;
  }

  static Future<void> clearHistory() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_kHistoryKey);
  }

  /// 触摸板灵敏度（乘在加速度系数上）。落盘值异常一律回缺省，不抛错。
  static Future<double> loadTouchpadSensitivity() async {
    final p = await SharedPreferences.getInstance();
    final v = p.getDouble(_kTouchpadSensitivityKey);
    if (v == null) return kRtPadSensitivityDefault;
    return v.clamp(kRtPadSensitivityMin, kRtPadSensitivityMax).toDouble();
  }

  static Future<void> saveTouchpadSensitivity(double value) async {
    final p = await SharedPreferences.getInstance();
    final v = value
        .clamp(kRtPadSensitivityMin, kRtPadSensitivityMax)
        .toDouble();
    await p.setDouble(_kTouchpadSensitivityKey, v);
  }

  /// 横屏画布布局集（多套 + 当前激活）。坏 JSON 整表兜底为空；旧版
  /// `rt_canvas_layout_v1` 数据自动迁为「导入布局」并激活（旧 key 保留
  /// 只读，便于万一回退）。
  static Future<RtCanvasLayouts> loadCanvasLayouts() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_kCanvasLayoutsKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        return RtCanvasLayouts.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
      } catch (_) {
        // 坏形落入迁移分支（旧 key 可能仍有效）。
      }
    }
    final oldRaw = p.getString(_kCanvasLayoutKey);
    if (oldRaw != null && oldRaw.isNotEmpty) {
      try {
        final old = RtCanvasLayout.fromJson(
          jsonDecode(oldRaw) as Map<String, dynamic>,
        );
        final migrated = RtCanvasLayouts(
          list: [
            RtCanvasNamedLayout(
              id: 'imported',
              name: '导入布局',
              builtIn: false,
              data: old,
            ),
          ],
          activeId: 'imported',
        );
        await p.setString(_kCanvasLayoutsKey, jsonEncode(migrated.toJson()));
        return migrated;
      } catch (_) {}
    }
    return const RtCanvasLayouts();
  }

  static Future<void> saveCanvasLayouts(RtCanvasLayouts layouts) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_kCanvasLayoutsKey, jsonEncode(layouts.toJson()));
  }

  /// 内置出厂锚点修订号（缺省 0 = 从未对齐过原型 LAYOUTS）。
  static Future<int> loadCanvasBuiltinFactoryRev() async {
    final p = await SharedPreferences.getInstance();
    return p.getInt(_kCanvasBuiltinFactoryRevKey) ?? 0;
  }

  static Future<void> saveCanvasBuiltinFactoryRev(int rev) async {
    final p = await SharedPreferences.getInstance();
    await p.setInt(_kCanvasBuiltinFactoryRevKey, rev);
  }

  /// 上次选定的 BLE 鼠标设备 id（Android 上是 MAC）。
  ///
  /// 只是「上次用哪只」的提示，**不是连接状态** —— 蓝牙鼠标是临时用，
  /// 关掉页面就断开，不留任何后台连接。
  static Future<String> loadBleMouseDeviceId() async {
    final p = await SharedPreferences.getInstance();
    return p.getString(_kBleMouseDeviceIdKey) ?? '';
  }

  static Future<void> saveBleMouseDeviceId(String? value) async {
    final p = await SharedPreferences.getInstance();
    if (value == null || value.isEmpty) {
      await p.remove(_kBleMouseDeviceIdKey);
    } else {
      await p.setString(_kBleMouseDeviceIdKey, value);
    }
  }

  /// 蓝牙鼠标灵敏度（线性系数）。落盘值异常一律回缺省。
  static Future<double> loadBleMouseSensitivity() async {
    final p = await SharedPreferences.getInstance();
    final v = p.getDouble(_kBleMouseSensitivityKey);
    if (v == null) return kRtBleMouseSensitivityDefault;
    return v
        .clamp(kRtBleMouseSensitivityMin, kRtBleMouseSensitivityMax)
        .toDouble();
  }

  static Future<void> saveBleMouseSensitivity(double value) async {
    final p = await SharedPreferences.getInstance();
    final v = value
        .clamp(kRtBleMouseSensitivityMin, kRtBleMouseSensitivityMax)
        .toDouble();
    await p.setDouble(_kBleMouseSensitivityKey, v);
  }
}
