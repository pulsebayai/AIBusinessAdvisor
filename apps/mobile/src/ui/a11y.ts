import { useEffect, useState } from 'react';
import { AccessibilityInfo, Platform } from 'react-native';

/**
 * Spread on a screen title so script can focus it (A11Y-2, spec A4) without making it a
 * Tab stop: web `tabIndex={-1}`. Native moves accessibility focus instead (ScreenContainer).
 */
export const titleFocusProps: object = Platform.OS === 'web' ? { tabIndex: -1 } : {};

function initialReduceMotion(): boolean {
  if (Platform.OS !== 'web' || typeof window === 'undefined' || !window.matchMedia) return false;
  return window.matchMedia('(prefers-reduced-motion: reduce)').matches;
}

/** OS "reduce motion" setting (A11Y-8): spinners become static text while it is on. */
export function useReducedMotion(): boolean {
  const [reduced, setReduced] = useState(initialReduceMotion);
  useEffect(() => {
    let alive = true;
    AccessibilityInfo.isReduceMotionEnabled?.().then(
      (on) => {
        if (alive) setReduced(on);
      },
      () => undefined,
    );
    const sub = AccessibilityInfo.addEventListener?.('reduceMotionChanged', (on: boolean) => {
      if (alive) setReduced(on);
    });
    return () => {
      alive = false;
      sub?.remove();
    };
  }, []);
  return reduced;
}
