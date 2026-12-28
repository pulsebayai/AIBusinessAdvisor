/**
 * 09 step 7: the platform admins' page (AC-21, AC-22). Who may see it is the server's answer; a refusal for an old
 * code asks for a new one and then does what was asked. The access code is shown once.
 */
import { act, fireEvent, render, screen } from '@testing-library/react-native';
import { router } from 'expo-router';

import { supabase } from '../../lib/supabase';
import { PlatformScreen } from './PlatformScreen';

jest.mock('../../lib/supabase', () => ({
  supabase: { rpc: jest.fn(), auth: { mfa: { listFactors: jest.fn(), challengeAndVerify: jest.fn() } } },
}));
jest.mock('expo-router', () => ({ router: { replace: jest.fn(), push: jest.fn() } }));

const rpc = supabase.rpc as unknown as jest.Mock;
const mfa = supabase.auth.mfa as unknown as { listFactors: jest.Mock; challengeAndVerify: jest.Mock };
const nav = router as unknown as { replace: jest.Mock; push: jest.Mock };
const ok = (data: unknown) => ({ data, error: null });
const fail = (code: string) => ({ data: null, error: { code, message: 'x' } });
const ADMIN = { is_admin: true, has_code: true, code_fresh: true };
const COMPANY = { company_id: 'c1', name: 'Asha Traders (test)', books_from: '2024-04-01', last_synced_at: '2026-12-27T05:00:00Z', twin: false, state: 'free' };
const INVITATION = {
  id: 'i1', email: 'asha@nexa.test', tally_name: 'Asha Traders (test)', business_name: 'Asha Traders', invited_by: 'admin@nexa.test',
  created_at: '2026-12-27T05:00:00Z', expires_at: '2027-01-10T05:00:00Z', notice_problem: null, state: 'ready',
};
const BUSINESS = {
  id: 'b1', name: 'Bharat Stores (test)', is_sample: false, owners: [{ user_id: 'u9', email: 'bharat@nexa.test' }], linked: true, consent: 'given',
  tally_access: 'open', tally_problem: null, rejected_at: null,
};
const EMPTY = { invitations: [], businesses: [], log: [] };

let answers: Record<string, unknown>;
beforeEach(() => {
  jest.useFakeTimers();
  jest.clearAllMocks();
  mfa.listFactors.mockResolvedValue(ok({ all: [], totp: [{ id: 'f1' }] }));
  mfa.challengeAndVerify.mockResolvedValue(ok({}));
  answers = {
    admin_state: ok(ADMIN),
    admin_access: ok(EMPTY),
    admin_find: ok([COMPANY]),
    admin_start_check: ok('k1'),
    admin_check: ok('waiting'),
    admin_invite: ok({ invite_id: 'i1', code: '12345678' }),
    admin_cancel: ok('cancelled'),
    admin_remove_owner: ok('removed'),
  };
  rpc.mockImplementation((fn: string) => Promise.resolve(answers[fn]));
});
afterEach(() => {
  jest.clearAllTimers();
  jest.useRealTimers();
});
const settle = (ms = 0) => act(async () => void (await jest.advanceTimersByTimeAsync(ms)));
const open = async () => {
  await render(<PlatformScreen />);
  await settle();
};
const press = async (name: string | RegExp) => {
  await fireEvent.press(screen.getByRole('button', { name }));
  await settle();
};
const type = async (label: string, text: string) => {
  await fireEvent.changeText(screen.getByLabelText(label), text);
  await settle();
};
const calls = (fn: string) => rpc.mock.calls.filter((c) => c[0] === fn).map((c) => c[1] as unknown);
const search = async () => {
  await type('Company name in Tally', 'asha');
  await press('Search');
};
const toDetails = async () => {
  await search();
  answers.admin_check = ok('passed');
  await press('Choose: Asha Traders (test)');
  await settle(4000);
};

describe('AC-21 who may see the page', () => {
  it('someone who is not an admin gets "not available", and nothing else is asked', async () => {
    answers.admin_state = ok({ is_admin: false, has_code: true, code_fresh: true });
    await open();
    expect(screen.getByRole('header', { name: 'This page is not available' })).toBeOnTheScreen();
    expect(rpc.mock.calls.map((c) => c[0])).toEqual(['admin_state']);
    await press('Back to Today');
    expect(nav.replace.mock.calls).toEqual([['/']]);
  });

  it('an answer that cannot be read, or none, is an error with "Try again", never the page', async () => {
    for (const bad of [fail('XX000'), ok(null), ok([])]) {
      answers.admin_state = bad;
      await open();
      expect(screen.getByText("We couldn't load this. Try again.")).toBeOnTheScreen();
      expect(screen.queryByLabelText('Company name in Tally')).not.toBeOnTheScreen();
      answers.admin_state = ok(ADMIN);
      await press('Try again');
      expect(screen.getByLabelText('Company name in Tally')).toBeOnTheScreen();
      await act(async () => void screen.unmount());
    }
  });

  it('an admin without an authenticator is sent to set one up', async () => {
    answers.admin_state = ok({ ...ADMIN, has_code: false });
    mfa.listFactors.mockResolvedValue(ok({ all: [], totp: [] }));
    await open();
    await press('Set up my authenticator');
    expect(nav.push.mock.calls).toEqual([['/authenticator']]);
    expect(calls('admin_access')).toEqual([]);
  });

  it('an admin signed in by email only enters the authenticator code first; a wrong one says so', async () => {
    answers.admin_state = ok({ ...ADMIN, has_code: false });
    mfa.challengeAndVerify.mockResolvedValueOnce({ data: null, error: Object.assign(new Error('x'), { status: 422, code: 'mfa_verification_failed' }) });
    await open();
    expect(calls('admin_access')).toEqual([]);
    await type('Authenticator code', '000 000');
    await press('Continue');
    expect(screen.getByText("That code didn't work. Check it and try again.")).toBeOnTheScreen();
    answers.admin_state = ok(ADMIN);
    await type('Authenticator code', '123456');
    await press('Continue');
    expect(mfa.challengeAndVerify.mock.calls[1]).toEqual([{ factorId: 'f1', code: '123456' }]);
    expect(screen.getByLabelText('Company name in Tally')).toBeOnTheScreen();
  });
});

describe('giving an owner access', () => {
  it('search, live check, details, and the code once', async () => {
    await open();
    await search();
    expect(calls('admin_find')).toEqual([{ p_text: 'asha' }]);
    expect(screen.getByText('Books from 1 April 2024')).toBeOnTheScreen();
    await press('Choose: Asha Traders (test)');
    expect(calls('admin_start_check')).toEqual([{ p_company_id: 'c1', p_name: 'Asha Traders (test)' }]);
    expect(screen.getByText('Waiting for sync now…')).toBeOnTheScreen();
    expect(screen.getByText(/Please open the Tally sync app on the computer with Asha Traders \(test\)/)).toBeOnTheScreen();
    await settle(4000);
    expect(screen.getByText('Waiting for sync now…')).toBeOnTheScreen();
    answers.admin_check = ok('passed');
    await settle(4000);
    const asked = calls('admin_check').length;
    expect(screen.getByText('Sync seen. The company is confirmed.')).toBeOnTheScreen();
    await settle(20_000);
    expect(calls('admin_check')).toHaveLength(asked);

    await press('Create the access code');
    expect(screen.getByText('Enter a valid email, like name@business.com.')).toBeOnTheScreen();
    expect(screen.getByText('Enter a two-letter state code, like KA.')).toBeOnTheScreen();
    expect(calls('admin_invite')).toEqual([]);
    await type("Owner's email", ' Asha@Nexa.test ');
    await type('Business name in the app', 'Asha Traders');
    await press('Retailer');
    await type('State code', 'ka');
    await press('Create the access code');
    expect(calls('admin_invite')).toEqual([
      { p_check_id: 'k1', p_email: 'asha@nexa.test', p_name: 'Asha Traders', p_sector: 'electronics', p_type: 'retailer', p_state: 'KA' },
    ]);
    expect(screen.getByText('1234 5678')).toBeOnTheScreen();
    expect(screen.getByLabelText('1 2 3 4 5 6 7 8')).toBeOnTheScreen();
    await press('I have read it out');
    expect(screen.queryByText('1234 5678')).not.toBeOnTheScreen();
    expect(screen.getByLabelText('Company name in Tally')).toBeOnTheScreen();
  });

  it('no match, a twin, an open invitation and an owner are each explained', async () => {
    await open();
    answers.admin_find = ok([]);
    await search();
    expect(screen.getByText(/^No company with this name\./)).toBeOnTheScreen();
    answers.admin_find = ok([{ ...COMPANY, twin: true }, { ...COMPANY, company_id: 'c2', state: 'invited' }, { ...COMPANY, company_id: 'c3', state: 'linked', last_synced_at: null }]);
    await press('Search');
    expect(screen.getByText('3 companies found')).toBeOnTheScreen();
    expect(screen.getByText(/^More than one company has this name\./)).toBeOnTheScreen();
    expect(screen.getByText('An invitation is open. Cancel it below to start again.')).toBeOnTheScreen();
    expect(screen.getByText('Never synced')).toBeOnTheScreen();
    expect(screen.getAllByRole('button', { name: /^Choose: / })).toHaveLength(1);
  });

  it('a company with an owner can be checked again, which ends without details', async () => {
    answers.admin_find = ok([{ ...COMPANY, state: 'linked' }]);
    await open();
    await search();
    answers.admin_check = ok('passed');
    await press('Check this company again: Asha Traders (test)');
    await settle(4000);
    expect(screen.getByText(/^Sync seen\. If the owner has given consent/)).toBeOnTheScreen();
    expect(screen.queryByLabelText("Owner's email")).not.toBeOnTheScreen();
  });

  it('a company without an owner keeps its business: only the email is asked', async () => {
    answers.admin_find = ok([{ ...COMPANY, state: 'no_owner' }]);
    await open();
    await toDetails();
    expect(screen.queryByLabelText('State code')).not.toBeOnTheScreen();
    await type("Owner's email", 'new@nexa.test');
    await press('Create the access code');
    expect(calls('admin_invite')).toHaveLength(1);
    expect(screen.getByText('1234 5678')).toBeOnTheScreen();
  });

  it('a check that ran out stops asking and offers a new start; a failed look keeps trying', async () => {
    await open();
    await search();
    answers.admin_check = fail('AIB89');
    await press('Choose: Asha Traders (test)');
    await settle(4000);
    expect(screen.getByText("We couldn't look just now. Still trying.")).toBeOnTheScreen();
    answers.admin_check = ok('expired');
    await settle(4000);
    expect(screen.getByText(/^No sync was seen within 15 minutes\./)).toBeOnTheScreen();
    const asked = calls('admin_check').length;
    await settle(20_000);
    expect(calls('admin_check')).toHaveLength(asked);
    await press('Start again');
    expect(screen.getByLabelText('Company name in Tally')).toBeOnTheScreen();
  });

  it('a session that lost its authenticator step during the check asks for the code and goes on', async () => {
    await open();
    await search();
    answers.admin_check = fail('AIB82');
    await press('Choose: Asha Traders (test)');
    await settle(4000);
    answers.admin_check = ok('passed');
    await type('Authenticator code', '123456');
    await press('Continue');
    expect(screen.getByLabelText("Owner's email")).toBeOnTheScreen();
  });

  it('refusals are explained, and what was typed stays', async () => {
    await open();
    await toDetails();
    await type("Owner's email", 'asha@nexa.test');
    await type('State code', 'KA');
    await press('Distributor');
    answers.admin_invite = fail('AIB86');
    await press('Create the access code');
    expect(screen.getByText(/^This email cannot be used\./)).toBeOnTheScreen();
    expect(screen.getByLabelText("Owner's email")).toHaveProp('value', 'asha@nexa.test');
    answers.admin_invite = fail('XX000');
    await press('Create the access code');
    expect(screen.getByText(/^We couldn't confirm that\./)).toBeOnTheScreen();
  });

  it('an old authenticator code is asked for again, then the invitation goes on by itself', async () => {
    await open();
    await toDetails();
    await type("Owner's email", 'asha@nexa.test');
    await type('State code', 'KA');
    await press('Distributor');
    const good = answers.admin_invite;
    answers.admin_invite = fail('AIB83');
    await press('Create the access code');
    expect(screen.getByRole('header', { name: 'Enter your authenticator code' })).toBeOnTheScreen();
    expect(screen.queryByRole('button', { name: 'Create the access code' })).not.toBeOnTheScreen();
    await press('Cancel');
    expect(screen.getByLabelText("Owner's email")).toHaveProp('value', 'asha@nexa.test');
    await press('Create the access code');
    answers.admin_invite = good;
    await type('Authenticator code', '123456');
    await press('Continue');
    expect(calls('admin_invite')).toHaveLength(3);
    expect(screen.getByText('1234 5678')).toBeOnTheScreen();
  });
});

describe('the lists', () => {
  it('empty lists say so', async () => {
    await open();
    for (const t of ['No invitations in the last 30 days.', 'No businesses yet.', 'Nothing yet.']) expect(screen.getByText(t)).toBeOnTheScreen();
  });

  it('an open invitation can be cancelled, after a question', async () => {
    answers.admin_access = ok({ ...EMPTY, invitations: [INVITATION, { ...INVITATION, id: 'i2', state: 'cancelled', email: null }] });
    await open();
    expect(screen.getByText('Waiting for the owner')).toBeOnTheScreen();
    expect(screen.getByText('Email deleted')).toBeOnTheScreen();
    expect(screen.getAllByRole('button', { name: /^Cancel invitation/ })).toHaveLength(1);
    await press('Cancel invitation: Asha Traders');
    expect(calls('admin_cancel')).toEqual([]);
    await press('Keep it');
    await press('Cancel invitation: Asha Traders');
    answers.admin_access = ok(EMPTY);
    await press('Yes, cancel it');
    expect(calls('admin_cancel')).toEqual([{ p_invite_id: 'i1' }]);
    expect(screen.getByText('The invitation is cancelled.')).toBeOnTheScreen();
    expect(screen.getByText('No invitations in the last 30 days.')).toBeOnTheScreen();
  });

  it('an owner can be removed after a question; never one of the sample company', async () => {
    answers.admin_access = ok({ ...EMPTY, businesses: [BUSINESS, { ...BUSINESS, id: 'b2', name: 'Nexa (sample)', is_sample: true }] });
    await open();
    expect(screen.getAllByRole('button', { name: /^Remove owner/ })).toHaveLength(1);
    await press('Remove owner bharat@nexa.test from Bharat Stores (test)');
    expect(screen.getByText(/its consent ends and our copy of its Tally data is deleted/)).toBeOnTheScreen();
    await press('Yes, remove');
    expect(calls('admin_remove_owner')).toEqual([{ p_business_id: 'b1', p_user_id: 'u9' }]);
    expect(screen.getByText('The owner is removed.')).toBeOnTheScreen();
  });

  it('a waiting notice, a needed check, a limit and "not my company" are shown', async () => {
    answers.admin_access = ok({
      invitations: [{ ...INVITATION, state: 'waiting_notice', notice_problem: 'http_403' }],
      businesses: [
        { ...BUSINESS, tally_access: 'closed', tally_problem: 'check_needed:not_verified', rejected_at: '2026-12-27T05:00:00Z' },
        { ...BUSINESS, id: 'b2', owners: [], tally_access: 'closed', tally_problem: 'daily_limit' },
        { ...BUSINESS, id: 'b3', tally_problem: 'tally_unavailable:08001' },
      ],
      log: [{ at: '2026-12-27T05:00:00Z', action: 'invited', by: 'admin@nexa.test', about: 'Asha Traders' }, { at: '2026-12-27T05:01:00Z', action: 'access_opened', by: null, about: null }],
    });
    await open();
    expect(screen.getByText('Waiting for the notice')).toBeOnTheScreen();
    expect(screen.getByText(/^The notice email could not be sent yet\./)).toBeOnTheScreen();
    expect(screen.getByText(/^Tally access needs a new check\./)).toBeOnTheScreen();
    expect(screen.getByText(/limit of 5 new companies a day/)).toBeOnTheScreen();
    expect(screen.getByText(/^Tally access could not be changed yet\./)).toBeOnTheScreen();
    expect(screen.getByText(/^The owner said this is not their company/)).toBeOnTheScreen();
    expect(screen.getByText('No owner')).toBeOnTheScreen();
    expect(screen.getByText(/^Owner invited: Asha Traders/)).toBeOnTheScreen();
    expect(screen.getByText(/^Tally access opened/)).toBeOnTheScreen();
    expect(screen.queryByText(/http_403|08001/)).not.toBeOnTheScreen();
  });

  it('a role taken away while the page is open closes it', async () => {
    await open();
    answers.admin_find = fail('AIB81');
    await search();
    expect(screen.getByRole('header', { name: 'This page is not available' })).toBeOnTheScreen();
  });
});
