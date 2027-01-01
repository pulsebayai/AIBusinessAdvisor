import { localSql } from './connection';

/** 10: helpers for the People page; both write to the local stack only. */

/** As if this owner had agreed to the current consent wording. */
export function agreed(owner: string): void {
  localSql(
    'agreed',
    `insert into app.source_consent (business_id, source_system, consent_text_version, granted_by)
       select m.business_id, 'tally', (select t.version from app.consent_text t where t.is_current), u.id
         from app.membership m join auth.users u on u.id = m.user_id where u.email = :'owner';`,
    { owner },
  );
}

/** As if the email to the owner about this invitation had been accepted for sending. */
export function notifyPerson(email: string): void {
  localSql('notifyPerson', `update app.person_invite set notified_at = now() where email = :'email' and ended_at is null;`, { email });
}
