/**
 * 04b step 9: Consent page. The text comes from the server (consent_text) and the version shown is the version sent.
 * No tick box; the button exists only once the text has loaded, and only for an owner who may agree.
 */
import { act, fireEvent, render, screen } from '@testing-library/react-native';
import { router } from 'expo-router';

import { useSession } from '../../lib/session';
import { supabase } from '../../lib/supabase';
import { ConsentScreen } from './ConsentScreen';

jest.mock('../../lib/supabase', () => ({ supabase: { rpc: jest.fn(), auth: { signInWithOtp: jest.fn(), verifyOtp: jest.fn() } } }));
jest.mock('../../lib/session', () => ({ useSession: jest.fn() }));
jest.mock('expo-router', () => ({ router: { replace: jest.fn(), push: jest.fn() } }));

const rpc = supabase.rpc as unknown as jest.Mock;
const nav = router as unknown as { replace: jest.Mock };
const ID = 'b0000000-0000-4000-8000-000000000001';
const AGREE = 'I agree, start copying';
const ok = (data: unknown) => ({ data, error: null });
const error = (code: string) => ({ data: null, error: { code, message: 'x' } });
const text = (version: string, heading = 'What we copy') =>
  ok([{ version, reviewed: false, body: { title: 'Let AI Business Advisor read your Tally data', sections: [{ heading, text: 'From {business}. Write to {contact}.' }] } }]);
const connection = (over: object = {}) =>
  ok([{ business_id: ID, linked: true, consent_state: 'not_given', agreed_at: null, withdrawn_at: null, deleted_at: null, can_manage: true, can_give: true, last_tally_sync: null, ...over }]);

let answers: Record<string, unknown>;
const contact = process.env.EXPO_PUBLIC_SUPPORT_CONTACT;
beforeEach(() => {
  jest.useFakeTimers();
  jest.clearAllMocks();
  process.env.EXPO_PUBLIC_SUPPORT_CONTACT = 'help@advisor.test';
  (useSession as jest.Mock).mockReturnValue({ status: 'signedIn', session: { user: { id: 'u1', email: 'owner@nexa.test' } } });
  answers = {
    today_header: ok([{ business_id: ID, business_name: 'Nexa Electronics (sample)', sector: 'electronics', role: 'owner', as_of: null, freshness_status: 'not_synced' }]),
    data_connection: connection(),
    consent_text: text('tally-v1'),
    give_consent: ok('given'),
  };
  rpc.mockImplementation((fn: string) => Promise.resolve(answers[fn]));
});
afterEach(() => {
  process.env.EXPO_PUBLIC_SUPPORT_CONTACT = contact ?? '';
  jest.clearAllTimers();
  jest.useRealTimers();
});
const settle = () => act(async () => void (await jest.advanceTimersByTimeAsync(0)));
const open = async () => {
  await render(<ConsentScreen />);
  await settle();
};
const press = async (name: string) => {
  await fireEvent.press(screen.getByRole('button', { name }));
  await settle();
};
const given = () => rpc.mock.calls.filter((c) => c[0] === 'give_consent');

describe('ConsentScreen', () => {
  it('shows the server text with the names filled in, both buttons and no tick box', async () => {
    await open();
    expect(screen.getByRole('header', { name: 'Let AI Business Advisor read your Tally data' })).toBeOnTheScreen();
    expect(screen.getByRole('header', { name: 'What we copy' })).toBeOnTheScreen();
    expect(screen.getByText('From Nexa Electronics (sample). Write to help@advisor.test.')).toBeOnTheScreen();
    expect(screen.getByRole('button', { name: AGREE })).toBeOnTheScreen();
    expect(screen.queryByRole('checkbox')).not.toBeOnTheScreen();
    await press('Not now');
    expect(nav.replace.mock.calls).toEqual([['/']]);
    expect(given()).toEqual([]);
  });

  it('no button before the text has loaded', async () => {
    answers.consent_text = new Promise(() => {});
    await open();
    expect(screen.queryByRole('button', { name: AGREE })).not.toBeOnTheScreen();
    expect(screen.getByText('Loading')).toBeOnTheScreen();
  });

  it('agreeing sends the version shown, once for two taps, then opens Data connection', async () => {
    let done: (v: unknown) => void = () => {};
    answers.give_consent = new Promise((r) => (done = r));
    await open();
    await press(AGREE);
    await fireEvent.press(screen.getByRole('button', { name: AGREE }));
    expect(given()).toEqual([['give_consent', { p_business_id: ID, p_version: 'tally-v1' }]]);
    await act(async () => done(ok('given')));
    await settle();
    expect(nav.replace.mock.calls).toEqual([[{ pathname: '/data-connection', params: { agreed: '1' } }]]);
  });

  it('an old version reloads the text and asks to read it again', async () => {
    await open();
    answers.give_consent = error('AIB53');
    answers.consent_text = text('tally-v2', 'What changed');
    await press(AGREE);
    expect(screen.getByText('The text was updated. Please read it again.')).toBeOnTheScreen();
    expect(screen.getByRole('header', { name: 'What changed' })).toBeOnTheScreen();
    answers.give_consent = ok('given');
    await press(AGREE);
    expect(given()[1]).toEqual(['give_consent', { p_business_id: ID, p_version: 'tally-v2' }]);
  });

  it('not reviewed (from the server), no right to agree, or no contact set → no button', async () => {
    await open();
    answers.give_consent = error('AIB54');
    await press(AGREE);
    const preparing = 'We are still preparing this step. We will contact you.';
    expect(screen.getByText(preparing)).toBeOnTheScreen();
    expect(screen.queryByRole('button', { name: AGREE })).not.toBeOnTheScreen();
    await act(async () => void screen.unmount());

    process.env.EXPO_PUBLIC_SUPPORT_CONTACT = ' ';
    await open();
    expect(screen.getByText(preparing)).toBeOnTheScreen();
    expect(screen.queryByRole('button', { name: AGREE })).not.toBeOnTheScreen();
  });

  it('already given, not the owner, or no link → Data connection, which explains it', async () => {
    for (const over of [{ consent_state: 'given', can_give: false }, { can_manage: false, can_give: false }, { linked: false, can_give: false }]) {
      nav.replace.mockClear();
      answers.data_connection = connection(over);
      await open();
      expect(nav.replace.mock.calls).toEqual([['/data-connection']]);
      await act(async () => void screen.unmount());
    }
  });

  it('a failed save says so and can be tried again; a failed load shows no text', async () => {
    await open();
    answers.give_consent = error('XX000');
    await press(AGREE);
    expect(screen.getByText("We couldn't confirm that. Try again.")).toBeOnTheScreen();
    answers.give_consent = ok('given');
    await press(AGREE);
    expect(given()).toHaveLength(2);
    await act(async () => void screen.unmount());

    answers.consent_text = error('XX000');
    await open();
    expect(screen.getByText("We couldn't load this. Try again.")).toBeOnTheScreen();
    expect(screen.queryByRole('button', { name: AGREE })).not.toBeOnTheScreen();
  });

  describe('A2: the server asks for a fresh emailed code', () => {
    const auth = supabase.auth as unknown as { signInWithOtp: jest.Mock; verifyOtp: jest.Mock };
    const CONFIRM = 'Confirm and agree';
    const type = async (code: string) => {
      await fireEvent.changeText(screen.getByLabelText('6-digit code'), code);
      await settle();
    };
    beforeEach(() => {
      auth.signInWithOtp.mockResolvedValue({ data: {}, error: null });
      auth.verifyOtp.mockResolvedValue({ data: {}, error: null });
      answers.give_consent = error('AIB56');
    });

    it('sends a code to the signed-in address, and a correct one gives the consent', async () => {
      await open();
      await press(AGREE);
      expect(auth.signInWithOtp.mock.calls).toEqual([[{ email: 'owner@nexa.test', options: { shouldCreateUser: false } }]]);
      expect(screen.getByRole('header', { name: 'Confirm it is you' })).toBeOnTheScreen();
      expect(screen.getByText(/^We sent a 6-digit code to owner@nexa\.test\. Enter it to agree\./)).toBeOnTheScreen();
      expect(nav.replace).not.toHaveBeenCalled();

      answers.give_consent = ok('given');
      await type('123456');
      expect(auth.verifyOtp).not.toHaveBeenCalled(); // agreeing is a tap, never the last digit
      await press(CONFIRM);
      expect(auth.verifyOtp.mock.calls).toEqual([[{ email: 'owner@nexa.test', token: '123456', type: 'email' }]]);
      expect(given()[1]).toEqual(['give_consent', { p_business_id: ID, p_version: 'tally-v1' }]);
      expect(nav.replace.mock.calls).toEqual([[{ pathname: '/data-connection', params: { agreed: '1' } }]]);
    });

    it('a wrong or expired code says so and gives nothing', async () => {
      auth.verifyOtp.mockResolvedValue({ data: {}, error: Object.assign(new Error('x'), { status: 403, code: 'otp_expired' }) });
      await open();
      await press(AGREE);
      await type('000000');
      await press(CONFIRM);
      expect(screen.getByText('Code is wrong or expired. Request a new one.')).toBeOnTheScreen();
      expect(given()).toHaveLength(1);
      expect(nav.replace).not.toHaveBeenCalled();
    });

    it('a code that cannot be sent says so on the page, and the owner can try again', async () => {
      auth.signInWithOtp.mockResolvedValue({ data: {}, error: Object.assign(new Error('x'), { status: 429 }) });
      await open();
      await press(AGREE);
      expect(screen.getByText('Too many tries. Please wait a few minutes and try again.')).toBeOnTheScreen();
      expect(screen.queryByLabelText('6-digit code')).not.toBeOnTheScreen();
      expect(screen.getByRole('button', { name: AGREE })).toBeOnTheScreen();
    });

    it('"Go back" returns to the text; a server that still refuses never loops or says "agreed"', async () => {
      await open();
      await press(AGREE);
      await press('Go back');
      expect(screen.getByRole('header', { name: 'What we copy' })).toBeOnTheScreen();
      await press(AGREE);
      await type('123456');
      await press(CONFIRM);
      expect(screen.getByText("We couldn't confirm that. Try again.")).toBeOnTheScreen();
      expect(auth.signInWithOtp).toHaveBeenCalledTimes(1); // the first code still works
      expect(nav.replace).not.toHaveBeenCalled();
    });
  });
});
