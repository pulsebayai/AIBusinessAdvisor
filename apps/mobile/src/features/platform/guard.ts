import { RpcError } from '../connection/api';

/** The admin did not enter the code that was asked for. */
export class Cancelled extends Error {}

/** Runs a call; when the server wants a newer authenticator code, asks for one and runs it again. */
export type Guard = <T>(run: () => Promise<T>) => Promise<T>;

const codeOf = (e: unknown) => (e instanceof RpcError ? e.code : undefined);
export const needsCode = (e: unknown) => codeOf(e) === 'AIB82' || codeOf(e) === 'AIB83';
export const isNotAdmin = (e: unknown) => codeOf(e) === 'AIB81';
export { codeOf };
