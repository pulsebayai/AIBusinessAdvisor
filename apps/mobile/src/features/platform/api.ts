import { supabase } from '../../lib/supabase';
import { withTimeout } from '../../lib/net';
import { unwrapAuth } from '../auth/authErrors';
import { call, rows, RpcError } from '../connection/api';

export type AdminState = { isAdmin: boolean; hasCode: boolean };
export type Company = {
  company_id: string;
  name: string;
  books_from: string | null;
  last_synced_at: string | null;
  twin: boolean;
  /** free, invited, linked or no_owner */
  state: string;
};
export type Invitation = {
  id: string;
  email: string | null;
  tally_name: string | null;
  business_name: string | null;
  invited_by: string | null;
  created_at: string;
  expires_at: string;
  notice_problem: string | null;
  /** waiting_notice, ready, or why it ended */
  state: string;
};
export type AdminBusiness = {
  id: string;
  name: string;
  is_sample: boolean;
  owners: { user_id: string; email: string | null }[];
  linked: boolean;
  consent: string;
  tally_access: string;
  tally_problem: string | null;
  rejected_at: string | null;
};
export type LogLine = { at: string; action: string; by: string | null; about: string | null };
export type Access = { invitations: Invitation[]; businesses: AdminBusiness[]; log: LogLine[] };
export type Details = { email: string; name: string; sector: string; type: string; state: string };

const isObject = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v);
/** An answer of another shape is an error, never an empty page. */
function fields(data: unknown): Record<string, unknown> {
  if (!isObject(data)) throw new RpcError(undefined);
  return data;
}

export async function loadAdminState(): Promise<AdminState> {
  const s = fields(await call('admin_state'));
  return { isAdmin: s.is_admin === true, hasCode: s.has_code === true };
}

/** For a menu entry or a button only: the page asks again, and the server decides on every call. */
export async function isAdmin(): Promise<boolean> {
  try {
    return (await loadAdminState()).isAdmin;
  } catch {
    return false;
  }
}

export async function loadAccess(): Promise<Access> {
  const a = fields(await call('admin_access'));
  if (!Array.isArray(a.invitations) || !Array.isArray(a.businesses) || !Array.isArray(a.log)) throw new RpcError(undefined);
  return a as Access;
}

export const findCompanies = (text: string) => rows<Company>('admin_find', { p_text: text });
export const startCheck = (c: Company) => call('admin_start_check', { p_company_id: c.company_id, p_name: c.name }) as Promise<string>;
export const readCheck = (checkId: string) => call('admin_check', { p_check_id: checkId }) as Promise<string>;

/** The access code, which the server shows this one time. */
export async function invite(checkId: string, d: Details): Promise<string> {
  const r = fields(
    await call('admin_invite', { p_check_id: checkId, p_email: d.email, p_name: d.name, p_sector: d.sector, p_type: d.type, p_state: d.state }),
  );
  if (typeof r.code !== 'string') throw new RpcError(undefined);
  return r.code;
}
export const cancelInvitation = (id: string) => call('admin_cancel', { p_invite_id: id });
export const removeOwner = (businessId: string, userId: string) =>
  call('admin_remove_owner', { p_business_id: businessId, p_user_id: userId });

/** The finished authenticator of the signed-in person, or null. */
export async function authenticatorId(): Promise<string | null> {
  const { data } = await withTimeout(unwrapAuth(supabase.auth.mfa.listFactors()));
  return data?.totp[0]?.id ?? null;
}

export type Enrolment = { factorId: string; secret: string; uri: string; picture: string };

/** Removes tries that were never finished, then starts a new one. */
export async function startAuthenticator(): Promise<Enrolment> {
  const { mfa } = supabase.auth;
  const { data: factors } = await withTimeout(unwrapAuth(mfa.listFactors()));
  for (const f of factors?.all ?? []) {
    if (f.factor_type === 'totp' && f.status === 'unverified') await withTimeout(unwrapAuth(mfa.unenroll({ factorId: f.id })));
  }
  const { data } = await withTimeout(unwrapAuth(mfa.enroll({ factorType: 'totp', friendlyName: 'Authenticator', issuer: 'AI Business Advisor' })));
  if (!data) throw new Error('no authenticator');
  return { factorId: data.id, secret: data.totp.secret, uri: data.totp.uri, picture: data.totp.qr_code };
}
