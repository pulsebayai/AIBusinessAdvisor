/**
 * 06b D5: a saved "Figure looks wrong" reaches us as one Sentry message (through the scrubbed client set up in
 * ./sentry) holding the card type only: no business, action id, name or amount. A type outside the closed list is
 * sent as `other`, so no free text can pass. Never throws.
 */
import { ACTION_TYPES } from '@aiba/shared';

const TYPES: readonly string[] = ACTION_TYPES;

export function reportFigureLooksWrong(type: string): void {
  try {
    // Loaded at the call, not with Today: the SDK is ESM-only under Jest, and Today's tests do not load it.
    // eslint-disable-next-line @typescript-eslint/no-require-imports
    const Sentry = require('@sentry/react-native') as typeof import('@sentry/react-native');
    Sentry.captureMessage('Figure looks wrong', { level: 'warning', tags: { card: TYPES.includes(type) ? type : 'other' } });
  } catch {
    // A failing report must never reach the owner.
  }
}
