/**
 * Step 9 — last-business memory (AC-14 support, C4).
 * The client remembers the last business it showed per user, so a later 0-row (or
 * not-matching) `today_header` can be told apart from "never had a business" (E7 vs S8).
 *
 * Contract (plan step 9 + Decisions C4):
 *   export const lastBusiness = {
 *     get(userId: string): Promise<string | null>,
 *     set(userId: string, businessId: string): Promise<void>,
 *     clear(userId: string): Promise<void>,
 *   }
 *   export function lastBusinessKey(userId: string): string  // 'aiba.lastBusinessId.<userId>'
 * Storage: @react-native-async-storage/async-storage (localStorage on web).
 */
import AsyncStorage from '@react-native-async-storage/async-storage';

import { lastBusiness, lastBusinessKey } from './lastBusiness';

jest.mock('@react-native-async-storage/async-storage', () =>
  // eslint-disable-next-line @typescript-eslint/no-require-imports -- jest.mock factories cannot use import
  require('@react-native-async-storage/async-storage/jest/async-storage-mock'),
);

// Fixed, readable synthetic ids (same style as fixtures/nexa/seed.sql); no real data.
const OWNER = '00000000-0000-4000-a000-000000000001';
const MULTI = '00000000-0000-4000-a000-000000000004';
const NEXA = '10000000-0000-4000-a000-000000000001';
const OTHER = '10000000-0000-4000-a000-000000000002';

beforeEach(async () => {
  await AsyncStorage.clear();
  jest.clearAllMocks();
});

describe('lastBusinessKey', () => {
  it("is 'aiba.lastBusinessId.<userId>'", () => {
    expect(lastBusinessKey(OWNER)).toBe(`aiba.lastBusinessId.${OWNER}`);
  });
});

describe('lastBusiness get/set/clear (AC-14 support)', () => {
  it('get returns null when nothing is stored for the user', async () => {
    await expect(lastBusiness.get(OWNER)).resolves.toBeNull();
  });

  it('set then get returns the stored business id', async () => {
    await lastBusiness.set(OWNER, NEXA);
    await expect(lastBusiness.get(OWNER)).resolves.toBe(NEXA);
  });

  it("stores the id under the key 'aiba.lastBusinessId.<userId>' as the plain id", async () => {
    await lastBusiness.set(OWNER, NEXA);
    expect(AsyncStorage.setItem).toHaveBeenCalledWith(`aiba.lastBusinessId.${OWNER}`, NEXA);
    await expect(AsyncStorage.getItem(`aiba.lastBusinessId.${OWNER}`)).resolves.toBe(NEXA);
  });

  it('set overwrites the previous id for the same user', async () => {
    await lastBusiness.set(MULTI, NEXA);
    await lastBusiness.set(MULTI, OTHER);
    await expect(lastBusiness.get(MULTI)).resolves.toBe(OTHER);
  });

  it('clear removes the stored id', async () => {
    await lastBusiness.set(OWNER, NEXA);
    await lastBusiness.clear(OWNER);
    await expect(lastBusiness.get(OWNER)).resolves.toBeNull();
    await expect(AsyncStorage.getItem(`aiba.lastBusinessId.${OWNER}`)).resolves.toBeNull();
  });

  it('clear on a user with nothing stored resolves without error', async () => {
    await expect(lastBusiness.clear(OWNER)).resolves.toBeUndefined();
  });

  it('users are isolated: one user never reads or clears another user’s id', async () => {
    await lastBusiness.set(OWNER, NEXA);
    await lastBusiness.set(MULTI, OTHER);

    await expect(lastBusiness.get(OWNER)).resolves.toBe(NEXA);
    await expect(lastBusiness.get(MULTI)).resolves.toBe(OTHER);

    await lastBusiness.clear(OWNER);
    await expect(lastBusiness.get(OWNER)).resolves.toBeNull();
    await expect(lastBusiness.get(MULTI)).resolves.toBe(OTHER);
  });

  it('touches no keys outside its own prefix', async () => {
    await AsyncStorage.setItem('sb-127-auth-token', 'session-blob');
    await lastBusiness.set(OWNER, NEXA);
    await lastBusiness.clear(OWNER);
    await expect(AsyncStorage.getItem('sb-127-auth-token')).resolves.toBe('session-blob');
    const keys = await AsyncStorage.getAllKeys();
    expect(keys).toEqual(['sb-127-auth-token']);
  });
});
