// Unbound Muzik — teleport transitions, v3 (Daniel, 2026-11-25).
//
// v2 (2026-11-24) was four effects, picked at random, never the same
// twice in a row, on every screen change. Daniel's verdict after
// testing it on the phone: the transitions are still not being taken
// seriously — too fast, too cheap-feeling. His direction: slow them
// down and give them more of an elite feeling. Remember what we're
// doing — this is a premium player, not a toy.
//
// v3 keeps the four effects and the never-twice picker, and changes
// HOW they move:
// - Slower: 700ms instead of 400ms. A deliberate, cinematic glide,
//   not a jump. The tab still swaps at the midpoint; the out-half
//   and in-half each get 350ms to breathe.
// - Heavier easing: easeInOutCubic instead of easeInOut (tabs) and
//   instead of linear (pushed routes, which had no curve at all).
//   The motion starts gently, gathers, and settles gently —
//   weight, not a snap.
// - More present: the twist no longer shrinks to half size and
//   fades to 0.4 at the midpoint (at 700ms the screen vanished too
//   long). It now holds at 0.65 size / 0.55 opacity, so the content
//   is always there, just turning. Same for the swoop's fade floor.
//
// The Now Playing sheet is deliberately NOT twisted: it is the
// persistent player, and music keeps playing while the content
// behind it teleports.

import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The four teleport effects. A screen change picks one at random,
/// never the same as the last change.
enum TeleportEffect { twist, portal, flip, swoop }

/// Picks the next effect. Remembers the last one and never returns
/// it twice in a row. Shared by tab switches and pushed routes, so
/// consecutive screen changes are always different visuals.
class TeleportEffectPicker {
  static final _random = math.Random();
  static TeleportEffect _last = TeleportEffect.twist;

  static TeleportEffect next() {
    final values = TeleportEffect.values;
    var pick = values[_random.nextInt(values.length)];
    if (pick == _last) {
      // Step to a different one (random offset, so the sequence
      // does not just cycle in order).
      pick = values[
          (_last.index + 1 + _random.nextInt(values.length - 1)) %
              values.length];
    }
    _last = pick;
    return pick;
  }
}

/// The full teleport, out and back in. 700ms (v3) — a slow,
/// deliberate, cinematic glide, not a jump. The tab swaps at the
/// midpoint, so each half gets 350ms to breathe.
const Duration teleportDuration = Duration(milliseconds: 700);

/// The transform for an effect at a twist value [t] in 0..1.
/// 0..0.5 is the old screen leaving, 0.5..1 is the new screen
/// arriving from the other direction. [rotation] is in turns,
/// [flipY] in radians (a Y-axis card flip), [offset] is a fraction
/// of the screen size, [scale] and [opacity] are multipliers.
({double rotation, double scale, double opacity, Offset offset, double flipY})
    teleportEffectAt(TeleportEffect effect, double t) {
  final out = t < 0.5;
  // u runs 0..1 within the current half.
  final u = out ? t / 0.5 : (t - 0.5) / 0.5;
  switch (effect) {
    case TeleportEffect.twist:
      // Half a turn out, half a turn back in from the other side.
      // v3: the midpoint holds at 0.65 size / 0.55 opacity instead
      // of 0.5 / 0.4 — at 700ms the old shrink made the screen
      // vanish too long. The content stays present, just turning.
      if (out) {
        return (
          rotation: u * 0.5,
          scale: 1 - u * 0.35,
          opacity: 1 - u * 0.45,
          offset: Offset.zero,
          flipY: 0,
        );
      }
      return (
        rotation: -(1 - u) * 0.5,
        scale: 0.65 + u * 0.35,
        opacity: 0.55 + u * 0.45,
        offset: Offset.zero,
        flipY: 0,
      );
    case TeleportEffect.portal:
      // Zoom INTO the screen, through the vortex, and back out the
      // other side. The scale blows past the edges so the screen
      // feels like it swallowed the view.
      if (out) {
        return (
          rotation: 0,
          scale: 1 + u * 0.8,
          opacity: 1 - u,
          offset: Offset.zero,
          flipY: 0,
        );
      }
      return (
        rotation: 0,
        scale: 1.8 - u * 0.8,
        opacity: u,
        offset: Offset.zero,
        flipY: 0,
      );
    case TeleportEffect.flip:
      // A card flip around the vertical axis. Edge-on (90 degrees)
      // at the midpoint, which is exactly where the tab swaps, so
      // the swap is invisible — the new screen is simply the other
      // side of the card.
      if (out) {
        return (
          rotation: 0,
          scale: 1,
          opacity: 1,
          offset: Offset.zero,
          flipY: u * (math.pi / 2),
        );
      }
      return (
        rotation: 0,
        scale: 1,
        opacity: 1,
        offset: Offset.zero,
        flipY: -(1 - u) * (math.pi / 2),
      );
    case TeleportEffect.swoop:
      // The old screen sweeps off diagonally up-right with a
      // quarter-turn lean; the new one sweeps in from down-left.
      // v3: the fade floor is 0.4 instead of 0.3, so the screen
      // stays more present through the sweep.
      if (out) {
        return (
          rotation: u * 0.15,
          scale: 1 - u * 0.2,
          opacity: 1 - u * 0.6,
          offset: Offset(u * 0.6, -u * 0.6),
          flipY: 0,
        );
      }
      return (
        rotation: -(1 - u) * 0.15,
        scale: 0.8 + u * 0.2,
        opacity: 0.4 + u * 0.6,
        offset: Offset(-(1 - u) * 0.6, (1 - u) * 0.6),
        flipY: 0,
      );
  }
}

/// Applies one teleport effect at twist value [t] to [child].
/// A pure function of (effect, t): the same inputs always give
/// the same frame, so the animation is deterministic.
class TeleportEffectView extends StatelessWidget {
  const TeleportEffectView({
    super.key,
    required this.effect,
    required this.t,
    required this.child,
  });

  final TeleportEffect effect;
  final double t;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final v = teleportEffectAt(effect, t);
    Widget w = child;
    if (v.offset != Offset.zero) {
      w = FractionalTranslation(translation: v.offset, child: w);
    }
    if (v.flipY != 0) {
      w = Transform(
        transform: Matrix4.identity()
          ..setEntry(3, 2, 0.001)
          ..rotateY(v.flipY),
        alignment: Alignment.center,
        child: w,
      );
    }
    if (v.rotation != 0) {
      w = Transform.rotate(angle: v.rotation * math.pi * 2, child: w);
    }
    if (v.scale != 1) {
      w = Transform.scale(scale: v.scale, child: w);
    }
    if (v.opacity != 1) {
      w = Opacity(opacity: v.opacity.clamp(0, 1), child: w);
    }
    return w;
  }
}

/// A route that teleports the pushed page in with one of the four
/// effects. The effect is picked when the route is created
/// (TeleportEffectPicker.next()), so every push is a different
/// visual from the last screen change. Only the in-half of the
/// effect plays here (the new page arriving); on pop the animation
/// reverses and the page teleports back out the way it came in.
class TeleportPageRoute<T> extends PageRouteBuilder<T> {
  TeleportPageRoute({
    required this.effect,
    required Widget Function(BuildContext context) builder,
  }) : super(
          transitionDuration: teleportDuration,
          reverseTransitionDuration: teleportDuration,
          pageBuilder: (context, animation, secondaryAnimation) =>
              builder(context),
          transitionsBuilder:
              (context, animation, secondaryAnimation, child) {
            // Map the route animation (0..1 on push) onto the
            // in-half of the effect (0.5..1). v3: the route eases
            // with easeInOutCubic, the same weighted curve as tab
            // switches — pushed routes used to run linear, which
            // read as mechanical next to the eased tabs.
            final eased = Curves.easeInOutCubic.transform(
              animation.value,
            );
            final t = 0.5 + eased * 0.5;
            return TeleportEffectView(effect: effect, t: t, child: child);
          },
        );

  final TeleportEffect effect;
}
