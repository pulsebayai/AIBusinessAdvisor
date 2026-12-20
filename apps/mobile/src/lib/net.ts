/** Raised when a request gets no answer in time (or the device is offline). UI shows E2. */
export class NetworkError extends Error {
  constructor(message = 'No response from the server in time') {
    super(message);
    this.name = 'NetworkError';
    Object.setPrototypeOf(this, NetworkError.prototype);
  }
}

/** Default request timeout (UX-AC-8). */
export const REQUEST_TIMEOUT_MS = 10_000;

/**
 * Settles like `p`, or rejects with `NetworkError` once `ms` pass without an answer.
 * The timer is cleared as soon as `p` settles.
 */
export function withTimeout<T>(p: Promise<T>, ms: number = REQUEST_TIMEOUT_MS): Promise<T> {
  return new Promise<T>((resolve, reject) => {
    const timer = setTimeout(() => reject(new NetworkError()), ms);
    p.then(
      (value) => {
        clearTimeout(timer);
        resolve(value);
      },
      (error: unknown) => {
        clearTimeout(timer);
        reject(error);
      },
    );
  });
}
