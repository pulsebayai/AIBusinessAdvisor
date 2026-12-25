/**
 * Web channel, fix 2: a browser sign-in ends after 7 days unused or 30 days in total. Pure rules, plus the
 * stored "last used" time. Tokens are synthetic (unsigned) and built here.
 */
import { DAY_MS, createWebSessionLimits, signedInAt } from './webSession';

const NOW = Date.UTC(2026, 11, 25, 6, 0, 0);
const b64 = (v: object) => btoa(JSON.stringify(v)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const token = (claims: object) => `${b64({ alg: 'none' })}.${b64(claims)}.x`;
const signedInDaysAgo = (days: number) => token({ amr: [{ method: 'otp', timestamp: (NOW - days * DAY_MS) / 1000 }] });

function memory(initial: Record<string, string> = {}) {
  const data = { ...initial };
  return {
    data,
    getItem: (k: string) => data[k] ?? null,
    setItem: (k: string, v: string) => {
      data[k] = v;
    },
  };
}

describe('signedInAt', () => {
  it('reads the earliest sign-in time from the token', () => {
    expect(signedInAt(token({ amr: [{ method: 'totp', timestamp: 200 }, { method: 'otp', timestamp: 100 }] }))).toBe(100_000);
  });

  it.each(['', 'a.b.c', 'one-part', token({}), token({ amr: 'x' }), token({ amr: [{ method: 'otp' }] })])('%p → null, never throws', (t) => {
    expect(signedInAt(t)).toBeNull();
  });
});

describe('createWebSessionLimits', () => {
  it('30 days in total: 29 days is fine, 30 days has ended, however recently it was used', () => {
    const store = memory();
    const limits = createWebSessionLimits(store);
    limits.touch(NOW);
    expect(limits.ended(signedInDaysAgo(29), NOW)).toBe(false);
    expect(limits.ended(signedInDaysAgo(30), NOW)).toBe(true);
  });

  it('7 days unused: 6 days is fine, 7 days has ended', () => {
    const used = (days: number) => {
      const limits = createWebSessionLimits(memory());
      limits.touch(NOW - days * DAY_MS);
      return limits.ended(signedInDaysAgo(20), NOW);
    };
    expect(used(6)).toBe(false);
    expect(used(7)).toBe(true);
  });

  it('a new sign-in is not ended by an old "last used" time', () => {
    const limits = createWebSessionLimits(memory());
    limits.touch(NOW - 40 * DAY_MS);
    expect(limits.ended(signedInDaysAgo(0), NOW)).toBe(false);
  });

  it('with no "last used" time, the sign-in time counts', () => {
    expect(createWebSessionLimits(memory()).ended(signedInDaysAgo(8), NOW)).toBe(true);
    expect(createWebSessionLimits(memory()).ended(signedInDaysAgo(2), NOW)).toBe(false);
  });

  it('a token without a sign-in time still has the 7-day limit', () => {
    const limits = createWebSessionLimits(memory());
    expect(limits.ended(token({}), NOW)).toBe(false); // first seen now
    expect(limits.ended(token({}), NOW + 7 * DAY_MS)).toBe(true);
  });

  it('writes at most once a minute, and broken storage neither throws nor signs anyone out', () => {
    const store = memory();
    const set = jest.spyOn(store, 'setItem');
    const limits = createWebSessionLimits(store);
    limits.touch(NOW);
    limits.touch(NOW + 59_000);
    expect(set).toHaveBeenCalledTimes(1);
    limits.touch(NOW + 60_000);
    expect(set).toHaveBeenCalledTimes(2);

    const broken = {
      getItem: () => {
        throw new Error('blocked');
      },
      setItem: () => {
        throw new Error('blocked');
      },
    };
    const b = createWebSessionLimits(broken);
    expect(() => b.touch(NOW)).not.toThrow();
    expect(b.ended(signedInDaysAgo(1), NOW)).toBe(false);
  });
});
