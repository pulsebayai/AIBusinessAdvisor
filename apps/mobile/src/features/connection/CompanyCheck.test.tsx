/** 09 step 8 (AC-17): an invited owner first says whether Tally's company is theirs; only then the consent page opens. */
import { act, fireEvent, render, screen } from '@testing-library/react-native';

import { useSession } from '../../lib/session';
import { supabase } from '../../lib/supabase';
import { CompanyCheck } from './CompanyCheck';

jest.mock('../../lib/supabase', () => ({ supabase: { rpc: jest.fn(), auth: {} } }));
jest.mock('../../lib/session', () => ({ useSession: jest.fn() }));
jest.mock('expo-router', () => ({ router: { replace: jest.fn(), push: jest.fn() } }));

const rpc = supabase.rpc as unknown as jest.Mock;
const ok = (data: unknown) => ({ data, error: null });
const ID = 'b0000000-0000-4000-8000-000000000001';
const AGREE = 'I agree, start copying';
let answers: Record<string, unknown>;
const contact = process.env.EXPO_PUBLIC_SUPPORT_CONTACT;
beforeEach(() => {
  jest.clearAllMocks();
  process.env.EXPO_PUBLIC_SUPPORT_CONTACT = 'help@advisor.test';
  (useSession as jest.Mock).mockReturnValue({ session: { user: { id: 'u1', email: 'asha@nexa.test' } } });
  answers = {
    today_header: ok([{ business_id: ID, business_name: 'Asha Traders', sector: 'electronics', role: 'owner', as_of: null, freshness_status: 'not_synced' }]),
    data_connection: ok([{ business_id: ID, linked: true, consent_state: 'not_given', agreed_at: null, withdrawn_at: null, deleted_at: null, can_manage: true, can_give: true, last_tally_sync: null }]),
    consent_text: ok([{ version: 'tally-v1', reviewed: true, body: { title: 'Consent title', sections: [{ heading: 'What we copy', text: 'x' }] } }]),
    consent_company: ok({ tally_name: 'ASHA TRADERS 2024-25 (test)', rejected: false }),
    reject_company: ok('recorded'),
  };
  rpc.mockImplementation((fn: string) => Promise.resolve(answers[fn]));
});
afterEach(() => {
  process.env.EXPO_PUBLIC_SUPPORT_CONTACT = contact ?? '';
});
const settle = () => act(async () => undefined);
const open = async () => {
  await render(<CompanyCheck />);
  await settle();
};
const press = async (name: string) => {
  await fireEvent.press(screen.getByRole('button', { name }));
  await settle();
};
const asked = (fn: string) => rpc.mock.calls.filter((c) => c[0] === fn).map((c) => c[1] as unknown);

it('shows Tally’s name beside the business name, and the consent page only after "This is my company"', async () => {
  await open();
  expect(screen.getByText('ASHA TRADERS 2024-25 (test)')).toBeOnTheScreen();
  expect(screen.getByText('In this app: Asha Traders')).toBeOnTheScreen();
  expect(screen.queryByRole('button', { name: AGREE })).not.toBeOnTheScreen();
  await press('This is my company');
  expect(screen.getByRole('button', { name: AGREE })).toBeOnTheScreen();
  expect(asked('reject_company')).toEqual([]);
});

it('"Not my company" is recorded, nothing can be agreed, and a wrong tap can be undone', async () => {
  await open();
  await press('Not my company');
  expect(asked('reject_company')).toEqual([{ p_business_id: ID }]);
  expect(screen.getByRole('header', { name: 'Thank you for telling us' })).toBeOnTheScreen();
  expect(screen.queryByRole('button', { name: AGREE })).not.toBeOnTheScreen();
  await act(async () => void screen.unmount());

  answers.consent_company = ok({ tally_name: 'ASHA TRADERS 2024-25 (test)', rejected: true });
  await open();
  expect(screen.getByRole('header', { name: 'Thank you for telling us' })).toBeOnTheScreen();
  await press('It is my company after all');
  expect(screen.getByRole('button', { name: AGREE })).toBeOnTheScreen();
});

it('a refusal that was not saved says so', async () => {
  answers.reject_company = { data: null, error: { code: 'XX000', message: 'x' } };
  await open();
  await press('Not my company');
  expect(screen.getByText("We couldn't save that. Try again.")).toBeOnTheScreen();
  expect(screen.getByRole('button', { name: 'Not my company' })).toBeOnTheScreen();
});

it('a business set up without an invitation goes straight to the consent page', async () => {
  answers.consent_company = ok(null);
  await open();
  expect(screen.getByRole('button', { name: AGREE })).toBeOnTheScreen();
});

it('when the name cannot be read, nothing can be agreed', async () => {
  answers.consent_company = { data: null, error: { code: 'XX000', message: 'x' } };
  await open();
  expect(screen.getByText("We couldn't load this. Try again.")).toBeOnTheScreen();
  expect(screen.queryByRole('button', { name: AGREE })).not.toBeOnTheScreen();
  answers.consent_company = ok(null);
  await press('Try again');
  expect(screen.getByRole('button', { name: AGREE })).toBeOnTheScreen();
});

it('asks also while the consent wording is not ready, but not when there is nothing to decide', async () => {
  const connection = { business_id: ID, linked: true, consent_state: 'not_given', agreed_at: null, withdrawn_at: null, deleted_at: null, can_manage: true, can_give: false, last_tally_sync: null };
  answers.data_connection = ok([connection]);
  await open();
  await press('This is my company');
  expect(screen.getByText('We are still preparing this step. We will contact you.')).toBeOnTheScreen();
  await act(async () => void screen.unmount());

  rpc.mockClear();
  answers.data_connection = ok([{ ...connection, consent_state: 'given' }]);
  await open();
  expect(asked('consent_company')).toEqual([]);
});
