import { useEffect, type ReactNode, type RefObject } from 'react';
import {
  AccessibilityInfo,
  KeyboardAvoidingView,
  Platform,
  ScrollView,
  StyleSheet,
  type TextInstance,
} from 'react-native';
import { SafeAreaView } from 'react-native-safe-area-context';

import { colors, space } from './tokens';

export type ScreenContainerProps = {
  children: ReactNode;
  /** The screen title; it gets focus when the screen opens (A11Y-2). */
  titleRef?: RefObject<TextInstance | null>;
};

/** Safe area + scroll + 16 padding; single column; the keyboard never hides the field. */
export function ScreenContainer({ children, titleRef }: ScreenContainerProps) {
  useEffect(() => {
    const title = titleRef?.current;
    if (!title) return;
    if (Platform.OS === 'web') {
      (title as unknown as { focus?: () => void }).focus?.();
    } else {
      AccessibilityInfo.sendAccessibilityEvent(title, 'focus');
    }
  }, [titleRef]);

  return (
    <SafeAreaView style={styles.safe}>
      <KeyboardAvoidingView
        style={styles.flex}
        behavior={Platform.OS === 'ios' ? 'padding' : undefined}
      >
        <ScrollView
          contentContainerStyle={styles.content}
          keyboardShouldPersistTaps="handled"
        >
          {children}
        </ScrollView>
      </KeyboardAvoidingView>
    </SafeAreaView>
  );
}

const styles = StyleSheet.create({
  safe: { flex: 1, backgroundColor: colors.bg },
  flex: { flex: 1 },
  content: { flexGrow: 1, padding: space.lg, gap: space.lg, width: '100%', maxWidth: 560, alignSelf: 'center' },
});
