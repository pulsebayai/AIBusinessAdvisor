import AsyncStorage from '@react-native-async-storage/async-storage';

/**
 * Last business shown per user (plan Decisions C4). Lets a later 0-row or not-matching
 * `today_header` be told apart from "never had a business" (E7 vs S8). Cleared on sign-out.
 * Storage: AsyncStorage (localStorage on web). Holds only the business id.
 */
const PREFIX = 'aiba.lastBusinessId.';

export function lastBusinessKey(userId: string): string {
  return `${PREFIX}${userId}`;
}

export const lastBusiness = {
  async get(userId: string): Promise<string | null> {
    return AsyncStorage.getItem(lastBusinessKey(userId));
  },
  async set(userId: string, businessId: string): Promise<void> {
    await AsyncStorage.setItem(lastBusinessKey(userId), businessId);
  },
  async clear(userId: string): Promise<void> {
    await AsyncStorage.removeItem(lastBusinessKey(userId));
  },
};
