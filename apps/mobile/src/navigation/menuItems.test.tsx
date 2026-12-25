/**
 * 04b step 1: Today's menu. MENU_PAGES lists the pages in menu order; menuItems(pages, open, signOut) returns the
 * AppMenu items: every page in list order, then Sign out, always last.
 */
import { MENU_PAGES, menuItems, type MenuPage } from './menuItems';

const PAGES: MenuPage[] = [
  { key: 'one', label: 'First page', helper: 'Helper one', href: '/one' },
  { key: 'two', label: 'Second page', helper: 'Helper two', href: '/two' },
];
const signOut = { label: 'Sign out', helper: 'Bye', onPress: jest.fn() };

describe('menuItems', () => {
  it('lists the pages in order, then Sign out', () => {
    expect(menuItems(PAGES, jest.fn(), signOut).map((i) => i.label)).toEqual(['First page', 'Second page', 'Sign out']);
    expect(menuItems([], jest.fn(), signOut)).toEqual([signOut]);
  });

  it('a page item opens its own address and keeps its helper', () => {
    const open = jest.fn();
    const items = menuItems(PAGES, open, signOut);
    items[1].onPress();
    expect(open.mock.calls).toEqual([['/two']]);
    expect(items[1].helper).toBe('Helper two');
    expect(signOut.onPress).not.toHaveBeenCalled();
  });

  it('MENU_PAGES has unique keys, labels and addresses', () => {
    for (const field of ['key', 'label', 'href'] as const) {
      const values = MENU_PAGES.map((p) => p[field]);
      expect(new Set(values).size).toBe(values.length);
    }
  });
});
