import { router } from 'expo-router';
import { useEffect } from 'react';
import { BackHandler } from 'react-native';

function goToday(): void {
  router.replace('/');
}

/**
 * For every page opened from Today: returns the back action, and gives Android back the same
 * meaning while the page is open. Always Today, never history, so it also works on a page
 * opened by its address.
 */
export function useBackToToday(): () => void {
  useEffect(() => {
    const sub = BackHandler.addEventListener('hardwareBackPress', () => {
      goToday();
      return true;
    });
    return () => sub.remove();
  }, []);
  return goToday;
}
