/**
 * 04b step 1: useBackToToday() → goToday(). Always `router.replace('/')`, so it works on a page opened by its
 * address with no history. Android back does the same while the page is open, and is handled (returns true).
 */
import { act, renderHook } from '@testing-library/react-native';
import { router } from 'expo-router';
import { BackHandler } from 'react-native';

import { useBackToToday } from './useBackToToday';

jest.mock('expo-router', () => ({ router: { replace: jest.fn(), push: jest.fn(), back: jest.fn() } }));

const nav = router as unknown as { replace: jest.Mock; push: jest.Mock; back: jest.Mock };
type Handler = Parameters<typeof BackHandler.addEventListener>[1];
let handlers: Handler[];

beforeEach(() => {
  jest.clearAllMocks();
  handlers = [];
  jest.spyOn(BackHandler, 'addEventListener').mockImplementation((_event, handler) => {
    handlers.push(handler);
    return { remove: () => void (handlers = handlers.filter((h) => h !== handler)) };
  });
});

afterEach(() => jest.restoreAllMocks());

describe('useBackToToday', () => {
  it('goes to Today by replace, never by history', async () => {
    const { result } = await renderHook(() => useBackToToday());
    result.current();
    expect(nav.replace.mock.calls).toEqual([['/']]);
    expect(nav.back).not.toHaveBeenCalled();
    expect(nav.push).not.toHaveBeenCalled();
  });

  it('Android back goes to Today and is handled; the listener goes with the page', async () => {
    const { unmount } = await renderHook(() => useBackToToday());
    expect(handlers).toHaveLength(1);
    expect((handlers[0] as () => unknown)()).toBe(true);
    expect(nav.replace.mock.calls).toEqual([['/']]);
    await act(async () => {
      await unmount();
    });
    expect(handlers).toHaveLength(0);
  });
});
