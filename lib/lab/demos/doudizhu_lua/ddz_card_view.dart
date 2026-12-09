// lib/lab/demos/doudizhu_lua/ddz_card_view.dart
//
// 斗地主卡牌渲染 —— 卡面（角标 + 中央牌面）与牌背。
//
// 视觉与 docs/prototypes/doudizhu-cards.html 对齐：象牙卡面 / 角标点数 + 花色 /
// 中央大花色 / 牌背金线豆荚徽记。配色全部来自 DdzCardStyle 皮肤预设。

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'ddz_constants.dart';

/// 单张牌（正面 / 背面）。
class DdzCardView extends StatelessWidget {
  const DdzCardView({
    super.key,
    required this.cardId,
    required this.style,
    required this.width,
    this.height,
    this.selected = false,
    this.faceDown = false,
  });

  final int cardId;
  final DdzCardStyle style;
  final double width;
  final double? height;
  final bool selected;
  final bool faceDown;

  @override
  Widget build(BuildContext context) {
    final h = height ?? width * 1.42;
    final radius = BorderRadius.circular(width * 0.1);

    return Container(
      width: width,
      height: h,
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: faceDown
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [style.backA, style.backB],
              )
            : null,
        color: faceDown ? null : style.face,
        border: Border.all(
          color: selected ? style.gold : style.faceEdge,
          width: selected ? 2.0 : 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.22),
            blurRadius: selected ? 10 : 4,
            offset: Offset(0, selected ? 4 : 2),
          ),
        ],
      ),
      child: faceDown ? _buildBack(width, h) : _buildFace(width, h),
    );
  }

  Widget _buildBack(double w, double h) {
    return Center(
      child: Container(
        width: w * 0.68,
        height: h * 0.78,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(w * 0.08),
          border: Border.all(
            color: style.gold.withValues(alpha: 0.55),
            width: 1,
          ),
        ),
        child: Center(
          child: Container(
            width: w * 0.34,
            height: w * 0.34,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: style.gold.withValues(alpha: 0.8),
                width: 1.2,
              ),
            ),
            alignment: Alignment.center,
            child: Text(
              '斗',
              style: TextStyle(
                color: style.gold,
                fontSize: w * 0.2,
                fontWeight: FontWeight.w800,
                height: 1,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFace(double w, double h) {
    final red = DdzCardIds.isRed(cardId);
    final joker = DdzCardIds.isJoker(cardId);
    final color = joker ? style.gold : (red ? style.red : style.ink);
    final rv = DdzCardIds.rankValue(cardId);

    return Stack(
      children: [
        Positioned(
          left: w * 0.07,
          top: w * 0.05,
          child: _corner(w, color),
        ),
        Positioned(
          right: w * 0.07,
          bottom: w * 0.05,
          child: Transform.rotate(angle: math.pi, child: _corner(w, color)),
        ),
        Positioned.fill(
          child: Center(child: _centerFace(w, color, rv, joker)),
        ),
      ],
    );
  }

  Widget _corner(double w, Color color) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          DdzCardIds.label(cardId),
          style: TextStyle(
            color: color,
            fontSize: w * 0.28,
            fontWeight: FontWeight.w800,
            height: 1.0,
            letterSpacing: -0.5,
          ),
        ),
        Text(
          DdzCardIds.suitGlyph(cardId),
          style: TextStyle(
            color: color,
            fontSize: w * 0.22,
            height: 1.05,
          ),
        ),
      ],
    );
  }

  Widget _centerFace(double w, Color color, int rv, bool joker) {
    if (joker) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.auto_awesome_rounded, size: w * 0.36, color: style.gold),
          SizedBox(height: w * 0.04),
          Text(
            'JOKER',
            style: TextStyle(
              color: style.gold,
              fontSize: w * 0.13,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
              height: 1,
            ),
          ),
        ],
      );
    }

    final isCourt = rv >= 11 && rv <= 13; // J Q K
    if (isCourt) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: EdgeInsets.symmetric(
              horizontal: w * 0.1,
              vertical: w * 0.05,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(w * 0.06),
              border: Border.all(
                color: color.withValues(alpha: 0.35),
                width: 1,
              ),
            ),
            child: Text(
              DdzCardIds.label(cardId),
              style: TextStyle(
                color: color,
                fontSize: w * 0.32,
                fontWeight: FontWeight.w800,
                height: 1,
              ),
            ),
          ),
          SizedBox(height: w * 0.06),
          Text(
            DdzCardIds.suitGlyph(cardId),
            style: TextStyle(color: color, fontSize: w * 0.26, height: 1),
          ),
        ],
      );
    }

    return Text(
      DdzCardIds.suitGlyph(cardId),
      style: TextStyle(
        color: color.withValues(alpha: 0.9),
        fontSize: w * 0.52,
        height: 1,
      ),
    );
  }
}