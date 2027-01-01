/**
 * What the screens offer each role. The server decides on every call (10); this only avoids asking for what it refuses.
 * A delegate (such as the CFO) sees and does what the owner does, except consent and removing people.
 */
export const mayAct = (role: string | null | undefined) => role === 'owner' || role === 'delegate';
export const maySeeFigures = (role: string | null | undefined) => mayAct(role) || role === 'accountant';
/** The People page. */
export const maySeePeople = mayAct;
