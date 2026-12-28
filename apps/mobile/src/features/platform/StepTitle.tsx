import { useEffect, useRef, type RefObject } from 'react';
import { AccessibilityInfo, Platform, type TextInstance } from 'react-native';

import { Text, titleFocusProps } from '../../ui';

/** Takes a screen reader to a title that appeared while the page was open. */
export function focusTitle(ref: RefObject<TextInstance | null>): void {
  if (!ref.current) return;
  if (Platform.OS === 'web') ref.current.focus?.();
  else AccessibilityInfo.sendAccessibilityEvent(ref.current, 'focus');
}

/** A heading inside a page. With `focus`, a screen reader is taken to it when it appears. */
export function StepTitle({ children, focus = false }: { children: string; focus?: boolean }) {
  const ref = useRef<TextInstance>(null);
  useEffect(() => {
    if (focus) focusTitle(ref);
  }, [focus]);
  return (
    <Text ref={ref} variant="cardTitle" accessibilityRole="header" {...titleFocusProps}>
      {children}
    </Text>
  );
}
