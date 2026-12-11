// iOS 设计语言组件库（ios 家族 barrel）—— 本家族的唯一入口。
//
// 由来（任务 #34）：日历的弹出菜单与抽屉、远程控制左上角的小圆钮，此前是
// 各模块各写一份的同形态件；本家族把它们收成一套，iOS 化的组件只从这里取，
// 不再在业务模块里另起一套。
//
// 组成：
// - ios_circle_button.dart  IosCircleButton（中性 / 强调圆钮）+ IosBackButton
//                           （左上角圆形返回钮）
// - ios_switch.dart         IosSwitch（胶囊开关）
// - ios_settings_card.dart  IosSettingsCard / IosSettingsRow / IosDisclosureRow
//                           （「正文都是设置」用的分组卡）
// - ios_popover.dart        IosPopoverItem + showIosPopover（贴锚点毛玻璃弹出菜单）
// - ios_sheet.dart          IosSheet + showIosSheet（左 ✕ 右 ✓ 的抽屉）
//
// 依赖方向：ui/global/ios → design_tokens、ui/global/sheet、ui/global/button。
// 颜色只走 Theme.of(context).colorScheme；圆角 / 间距走 AppRadius / AppSpacing；
// 默认文案中文。

export 'ios_circle_button.dart';
export 'ios_popover.dart';
export 'ios_settings_card.dart';
export 'ios_sheet.dart';
export 'ios_switch.dart';
