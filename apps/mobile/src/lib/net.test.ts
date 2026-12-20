/**
 * AC-8 (UX-AC-8) — timer part: every auth/RPC call goes through `withTimeout`, which gives
 * up after 10 s with a `NetworkError` so the screen can show E2 and keep the input.
 * Fake timers only; no real waits.
 */
import { NetworkError, withTimeout } from './net';

function deferred<T>() {
  let resolve!: (v: T) => void;
  let reject!: (e: unknown) => void;
  const promise = new Promise<T>((res, rej) => {
    resolve = res;
    reject = rej;
  });
  return { promise, resolve, reject };
}

/** Settles the outcome of `p` without letting an unhandled rejection escape. */
function track<T>(p: Promise<T>) {
  const state: { status: 'pending' | 'resolved' | 'rejected'; value?: T; error?: unknown } = {
    status: 'pending',
  };
  p.then(
    (value) => Object.assign(state, { status: 'resolved', value }),
    (error) => Object.assign(state, { status: 'rejected', error }),
  );
  return state;
}

describe('AC-8 withTimeout', () => {
  beforeEach(() => jest.useFakeTimers());
  afterEach(() => {
    jest.clearAllTimers();
    jest.useRealTimers();
  });

  it('resolves with the value when the promise settles before 10 000 ms', async () => {
    const d = deferred<string>();
    const s = track(withTimeout(d.promise));
    await jest.advanceTimersByTimeAsync(9_000);
    d.resolve('ok');
    await jest.advanceTimersByTimeAsync(0);
    expect(s).toEqual({ status: 'resolved', value: 'ok' });
    // Settling late does not turn the result into a timeout afterwards.
    await jest.advanceTimersByTimeAsync(5_000);
    expect(s.status).toBe('resolved');
  });

  it('passes the original rejection through when it comes before the timeout', async () => {
    const d = deferred<string>();
    const s = track(withTimeout(d.promise));
    const original = new Error('boom');
    d.reject(original);
    await jest.advanceTimersByTimeAsync(0);
    expect(s.status).toBe('rejected');
    expect(s.error).toBe(original);
    expect(s.error).not.toBeInstanceOf(NetworkError);
  });

  it('is still pending at 9 999 ms and rejects with NetworkError at 10 000 ms', async () => {
    const d = deferred<string>();
    const s = track(withTimeout(d.promise));
    await jest.advanceTimersByTimeAsync(9_999);
    expect(s.status).toBe('pending');
    await jest.advanceTimersByTimeAsync(1);
    expect(s.status).toBe('rejected');
    expect(s.error).toBeInstanceOf(NetworkError);
    expect(s.error).toBeInstanceOf(Error);
    expect((s.error as Error).name).toBe('NetworkError');
  });

  it('honours a custom ms', async () => {
    const d = deferred<number>();
    const s = track(withTimeout(d.promise, 2_000));
    await jest.advanceTimersByTimeAsync(1_999);
    expect(s.status).toBe('pending');
    await jest.advanceTimersByTimeAsync(1);
    expect(s.status).toBe('rejected');
    expect(s.error).toBeInstanceOf(NetworkError);
  });

  it('leaves no timer running once the promise has settled', async () => {
    const d = deferred<string>();
    const s = track(withTimeout(d.promise));
    d.resolve('ok');
    await jest.advanceTimersByTimeAsync(0);
    expect(s.status).toBe('resolved');
    expect(jest.getTimerCount()).toBe(0);
  });
});
