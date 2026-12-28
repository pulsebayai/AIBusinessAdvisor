/**
 * 10 (AC-4, 6, 8, 12): the People page. Who may see and do what is the server's answer; removing and leaving ask first;
 * the access code is shown once and survives a refresh that fails.
 */
import { act, fireEvent, render, screen } from '@testing-library/react-native';
import { router } from 'expo-router';

import { lastBusiness } from '../../lib/lastBusiness';
import { supabase } from '../../lib/supabase';
import { PeopleScreen } from './PeopleScreen';

jest.mock('../../lib/supabase', () => ({ supabase: { rpc: jest.fn(), auth: { signInWithOtp: jest.fn(), verifyOtp: jest.fn() } } }));
jest.mock('../../lib/session', () => ({ useSession: () => ({ status: 'signedIn', session: { user: { id: 'u1', email: 'me@nexa.test' } } }) }));
jest.mock('../../lib/lastBusiness', () => ({ lastBusiness: { get: jest.fn(async () => null), set: jest.fn(async () => undefined), clear: jest.fn(async () => undefined) } }));
jest.mock('expo-router', () => ({ router: { replace: jest.fn(), push: jest.fn(), back: jest.fn(), canGoBack: () => false } }));

const rpc = supabase.rpc as unknown as jest.Mock;
const auth = supabase.auth as unknown as { signInWithOtp: jest.Mock; verifyOtp: jest.Mock };
const ok = (data: unknown) => ({ data, error: null });
const fail = (code: string) => ({ data: null, error: { code, message: 'x' } });
const OWNER = { user_id: 'u1', email: 'me@nexa.test', role: 'owner', is_me: true, added_by: null, added_at: '2026-12-01T05:00:00Z' };
const CFO = { user_id: 'u2', email: 'cfo@nexa.test', role: 'delegate', is_me: false, added_by: 'me@nexa.test', added_at: '2026-12-02T05:00:00Z' };
const INVITATION = {
  id: 'i1', email: 'new@nexa.test', invited_by: 'cfo@nexa.test', created_at: '2026-12-27T05:00:00Z', expires_at: '2027-01-10T05:00:00Z', state: 'waiting_notice', can_cancel: true,
};
const asOwner = { can_add: true, can_remove: true, people: [OWNER, CFO], invitations: [INVITATION] };
const asDelegate = {
  can_add: true, can_remove: false, people: [{ ...OWNER, user_id: 'u9', email: 'boss@nexa.test', is_me: false }, { ...CFO, user_id: 'u1', email: 'me@nexa.test', is_me: true }, { ...CFO, user_id: 'u3', email: 'other@nexa.test' }],
  invitations: [{ ...INVITATION, can_cancel: false }],
};

let answers: Record<string, unknown>;
const as = (role: string, people: unknown) => {
  answers.today_header = ok([{ business_id: 'b1', business_name: 'Nexa', sector: 'electronics', role, as_of: null, freshness_status: 'not_synced' }]);
  answers.people = ok(people);
};
beforeEach(() => {
  jest.clearAllMocks();
  answers = {
    data_connection: ok([{ business_id: 'b1', linked: true, consent_state: 'given', agreed_at: null, withdrawn_at: null, deleted_at: null, can_manage: true, can_give: false, last_tally_sync: null }]),
    invite_person: ok({ invite_id: 'i2', code: '12345678' }),
    cancel_person_invite: ok('cancelled'),
    remove_person: ok('removed'),
  };
  as('owner', asOwner);
  auth.signInWithOtp.mockResolvedValue(ok({}));
  auth.verifyOtp.mockResolvedValue(ok({ session: {} }));
  rpc.mockImplementation((fn: string) => Promise.resolve(answers[fn]));
});
const settle = () => act(async () => void (await new Promise((r) => setImmediate(r))));
const open = async () => {
  await render(<PeopleScreen />);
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

it('AC-12: the owner sees everyone, who added them, and open invitations', async () => {
  await open();
  screen.getByText('me@nexa.test (you)');
  screen.getByText('cfo@nexa.test');
  screen.getByText(/^Added by me@nexa\.test, /);
  screen.getByText('new@nexa.test');
  screen.getByText('Waiting for the email to the owner');
  expect(screen.queryByRole('button', { name: 'Leave this business' })).toBeNull();
});

it.each(['accountant', 'sales_staff'])('AC-12: %s is told the page is not available, and nothing is asked for', async (role) => {
  as(role, asOwner);
  await open();
  screen.getByText('This page is not available');
  expect(calls('people')).toEqual([]);
});

it('AC-12: someone the server gives no list is told the same', async () => {
  as('owner', null);
  await open();
  screen.getByText('This page is not available');
});

it('AC-8: the owner removes a delegate only after a question', async () => {
  await open();
  await press('Remove cfo@nexa.test');
  expect(calls('remove_person')).toEqual([]);
  await press('Go back');
  await press('Remove cfo@nexa.test');
  await press('Yes, remove');
  expect(calls('remove_person')).toEqual([{ p_business_id: 'b1', p_user_id: 'u2' }]);
  screen.getByText('The person is removed.');
});

it('AC-8: a delegate removes nobody, cancels only what they may, and can leave', async () => {
  as('delegate', asDelegate);
  await open();
  expect(screen.queryByRole('button', { name: /^Remove/ })).toBeNull();
  expect(screen.queryByRole('button', { name: /^Cancel invitation/ })).toBeNull();
  screen.getByText(/^We email the owner about it first\./);
  await press('Leave this business');
  await press('Yes, leave');
  expect(calls('remove_person')).toEqual([{ p_business_id: 'b1', p_user_id: 'u1' }]);
  expect(lastBusiness.clear).toHaveBeenCalledWith('u1');
  expect(router.replace).toHaveBeenCalledWith('/');
});

it('an invitation is cancelled after a question; a refusal is explained', async () => {
  answers.cancel_person_invite = fail('AIB85');
  await open();
  await press('Cancel invitation: new@nexa.test');
  await press('Yes, cancel it');
  expect(calls('cancel_person_invite')).toEqual([{ p_invite_id: 'i1' }]);
  screen.getByText('This is not possible any more. The lists show the latest state.');
});

it('AC-4: the access code is shown once, also when the lists cannot be refreshed', async () => {
  await open();
  await type("The person's email", 'not an email');
  await press('Create the access code');
  screen.getByText('Enter a valid email, like name@business.com.');
  expect(calls('invite_person')).toEqual([]);
  await type("The person's email", ' New.CFO@Nexa.test ');
  answers.people = fail('XX000');
  await press('Create the access code');
  expect(calls('invite_person')).toEqual([{ p_business_id: 'b1', p_email: 'new.cfo@nexa.test' }]);
  screen.getByText('1234 5678');
  screen.getByText('The lists below may be out of date. Try again.');
  await press('I have read it out');
  expect(screen.queryByText('1234 5678')).toBeNull();
  expect(screen.getByLabelText("The person's email").props.value).toBe('');
});

it('AC-4: an old sign-in needs an emailed code first, then the person is added without typing again', async () => {
  answers.invite_person = fail('AIB83');
  await open();
  await type("The person's email", 'new.cfo@nexa.test');
  await press('Create the access code');
  expect(auth.signInWithOtp).toHaveBeenCalledWith({ email: 'me@nexa.test', options: { shouldCreateUser: false } });
  screen.getByText(/We sent a 6-digit code to me@nexa\.test\.$/);
  answers.invite_person = ok({ invite_id: 'i2', code: '12345678' });
  await type('6-digit code', '123456');
  await press('Continue');
  expect(calls('invite_person')).toHaveLength(2);
  screen.getByText('1234 5678');
});

it.each([
  ['AIB80', fail('AIB80'), /^There are already 10 delegates/],
  ['AIB88', fail('AIB88'), /^That is enough tries for one day\./],
  ['of the email', ok({ refused: true }), /^This email cannot be used\./],
  ['XX000', fail('XX000'), /^We couldn't confirm that\./],
])('AC-5: refusal %s is explained', async (_what, answer, text) => {
  answers.invite_person = answer;
  await open();
  await type("The person's email", 'new.cfo@nexa.test');
  await press('Create the access code');
  screen.getByText(text);
});

it('AC-10: without consent nobody can be added, and the page says why', async () => {
  as('owner', { ...asOwner, can_add: false });
  await open();
  screen.getByText(/^People can be added only once the owner has agreed/);
  expect(screen.queryByLabelText("The person's email")).toBeNull();
});

it('a page that cannot be loaded offers to try again', async () => {
  answers.people = fail('XX000');
  await open();
  screen.getByText("We couldn't load this. Try again.");
  as('owner', asOwner);
  await press('Try again');
  screen.getByText('cfo@nexa.test');
});
