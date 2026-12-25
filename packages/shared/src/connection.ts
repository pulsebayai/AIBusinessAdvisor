/** The Data connection answers, as the app uses them (camelCase). 04b spec "Interfaces". Values pass through. */

export type ConsentState = 'not_given' | 'given' | 'withdrawn_deleting' | 'withdrawn_deleted';

export type DataConnection = {
  linked: boolean;
  consentState: ConsentState;
  agreedAt: string | null;
  withdrawnAt: string | null;
  deletedAt: string | null;
  /** The caller is an owner of this business. */
  canManage: boolean;
  /** The caller may agree now: owner, linked, no open consent, and wording this business may use. */
  canGive: boolean;
  lastTallySync: string | null;
};

/** One row of `metrics.data_connection()`. Hand-written: the generator cannot express nullability. */
export type DataConnectionRow = {
  business_id: string;
  linked: boolean;
  consent_state: string;
  agreed_at: string | null;
  withdrawn_at: string | null;
  deleted_at: string | null;
  can_manage: boolean;
  can_give: boolean;
  last_tally_sync: string | null;
};

export function toDataConnection(row: DataConnectionRow): DataConnection {
  return {
    linked: row.linked,
    consentState: row.consent_state as ConsentState,
    agreedAt: row.agreed_at,
    withdrawnAt: row.withdrawn_at,
    deletedAt: row.deleted_at,
    canManage: row.can_manage,
    canGive: row.can_give,
    lastTallySync: row.last_tally_sync,
  };
}

/** The consent wording on the server. `{business}` and `{contact}` in `text` are filled in by the app. */
export type ConsentText = {
  version: string;
  title: string;
  sections: { heading: string; text: string }[];
};

export type ConsentTextRow = {
  version: string;
  reviewed: boolean;
  body: { title: string; sections: { heading: string; text: string }[] };
};

export function toConsentText(row: ConsentTextRow): ConsentText {
  return { version: row.version, title: row.body.title, sections: row.body.sections };
}
