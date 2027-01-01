import type { Href } from 'expo-router';

import { copy } from '../copy';
import type { AppMenuItem } from '../ui';

export type MenuPage = { key: string; label: string; helper: string; href: Href };

/** Pages in Today's menu, in menu order. A page is listed only once it exists. */
export const MENU_PAGES: MenuPage[] = [
  { key: 'dashboard', label: copy.dashboard.title, helper: copy.dashboard.menuHelper, href: '/dashboard' },
  { key: 'insights', label: copy.insights.title, helper: copy.insights.menuHelper, href: '/insights' },
  { key: 'tasks', label: copy.tasks.title, helper: copy.tasks.menuHelper, href: '/tasks' },
  {
    key: 'data-connection',
    label: copy.connection.title,
    helper: copy.connection.menuHelper,
    href: '/data-connection',
  },
];

/** 10: listed for the owner and delegates only. */
export const PEOPLE_PAGE: MenuPage = {
  key: 'people',
  label: copy.people.title,
  helper: copy.people.menuHelper,
  href: '/people',
};

/** 09: listed after the others, for a platform admin only. */
export const PLATFORM_PAGE: MenuPage = {
  key: 'platform',
  label: copy.platform.title,
  helper: copy.platform.menuHelper,
  href: '/platform',
};

/** Today's menu: every page in list order, then the account items (Sign out last). */
export function menuItems(
  pages: MenuPage[],
  open: (href: Href) => void,
  ...account: AppMenuItem[]
): AppMenuItem[] {
  return [
    ...pages.map(({ label, helper, href }) => ({ label, helper, onPress: () => open(href) })),
    ...account,
  ];
}
