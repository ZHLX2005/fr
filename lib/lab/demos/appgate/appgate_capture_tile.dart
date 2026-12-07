import 'package:flutter/material.dart';

import '../../../core/theme/context/colors.dart';
import '../../../design_tokens/radius.dart';
import 'appgate_models.dart';

/// 抓包列表行（公共组件）：「抓包 Tab」与「应用入口 → 该应用抓包」共用，
/// 保持明文 / 密文的区分逻辑单一来源（反馈第 3 轮）。
///
/// 区分编码（三重，扫一眼即可分辨）：
/// - 已解密明文记录：绿色系协议芯片 + 「明文」徽章 + 行底色微着色；
/// - 原始记录（密文）：维持各协议本色（TCP accent / UDP teal / HTTPS indigo…）；
/// - TLS 握手失败说明记录：deepPurple（既有约定，解密卡片同色系）。
class AppGateCaptureTile extends StatelessWidget {
  final CaptureRecord record;
  final VoidCallback? onTap;

  const AppGateCaptureTile({super.key, required this.record, this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final r = record;
    final isPlain = r.hasPlaintext;
    final protoColor = isPlain
        ? Colors.green
        : switch (r.protocol) {
            'TCP' => c.accent,
            'UDP' => Colors.teal,
            'ICMP' => Colors.orange,
            // MITM 握手失败记录：与解密卡片同色系，一眼区分「回退说明」与普通流量
            'TLS' => Colors.deepPurple,
            'HTTPS' => Colors.indigo,
            _ => c.textMuted,
          };
    return Container(
      // 明文行整体微着色：与密文行拉开底色差（alpha 压到 .05 避免喧宾夺主）
      color: isPlain ? Colors.green.withValues(alpha: .05) : null,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              Container(
                width: 44,
                padding: const EdgeInsets.symmetric(vertical: 3),
                decoration: BoxDecoration(
                  color: protoColor.withValues(alpha: .14),
                  borderRadius: BorderRadius.circular(AppRadius.xs),
                ),
                child: Text(
                  r.protocol,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: protoColor,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (r.blocked)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: Icon(Icons.block, size: 14, color: c.danger),
                          ),
                        Expanded(
                          child: Text(
                            r.appName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: c.text,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (isPlain) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.green.withValues(alpha: .15),
                              borderRadius: BorderRadius.circular(AppRadius.xs),
                            ),
                                            child: Text(
                              '明文',
                              style: TextStyle(
                                // 沿用本模块原生色约定（同 teal/indigo），明暗主题都可读
                                color: Colors.green,
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(width: 6),
                        Text(
                          r.timeLabel,
                          style: TextStyle(color: c.textMuted, fontSize: 11),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      r.summary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: c.textMuted, fontSize: 12),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${r.endpoint} · ${r.bytes}B',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.textMuted.withValues(alpha: .75),
                        fontSize: 10,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, size: 18),
            ],
          ),
        ),
      ),
    );
  }
}
