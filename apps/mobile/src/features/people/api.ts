import { maySeePeople } from '../../lib/roles';
import { call, loadBusiness, RpcError } from '../connection/api';

export type Person = {
  user_id: string;
  email: string | null;
  /** owner or delegate */
  role: string;
  is_me: boolean;
  added_by: string | null;
  added_at: string;
};
export type PersonInvitation = {
  id: string;
  email: string;
  invited_by: string | null;
  created_at: string;
  expires_at: string;
  /** waiting_notice, ready, or why it ended */
  state: string;
  can_cancel: boolean;
};
export type People = {
  businessId: string;
  businessName: string;
  isOwner: boolean;
  canAdd: boolean;
  canRemove: boolean;
  people: Person[];
  invitations: PersonInvitation[];
};

/** Null for anyone the server does not show the list to. An answer of another shape is an error, never an empty page. */
export async function loadPeople(): Promise<People | null> {
  const business = await loadBusiness();
  if (!business || !maySeePeople(business.role)) return null;
  const answer = await call('people', { p_business_id: business.id });
  if (answer === null) return null;
  const a = answer as { can_add: boolean; can_remove: boolean; people: Person[]; invitations: PersonInvitation[] };
  if (!Array.isArray(a.people) || !Array.isArray(a.invitations)) throw new RpcError(undefined);
  return {
    businessId: business.id,
    businessName: business.name,
    isOwner: business.role === 'owner',
    canAdd: a.can_add === true,
    canRemove: a.can_remove === true,
    people: a.people,
    invitations: a.invitations,
  };
}

/** An answer, not an error of the server: it counts these tries. */
const EMAIL_REFUSED = 'AIB86';

/** The access code, which the server shows this one time. */
export async function addPerson(businessId: string, email: string): Promise<string> {
  const answer = (await call('invite_person', { p_business_id: businessId, p_email: email })) as { code?: unknown; refused?: unknown } | null;
  if (answer?.refused === true) throw new RpcError(EMAIL_REFUSED);
  if (typeof answer?.code !== 'string') throw new RpcError(undefined);
  return answer.code;
}
export const cancelPerson = (inviteId: string) => call('cancel_person_invite', { p_invite_id: inviteId });
/** With one's own id: leave. */
export const removePerson = (businessId: string, userId: string) => call('remove_person', { p_business_id: businessId, p_user_id: userId });
