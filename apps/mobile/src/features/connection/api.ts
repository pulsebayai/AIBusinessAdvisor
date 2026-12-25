import {
  toConsentText,
  toDataConnection,
  toTodayChecks,
  toTodayHeader,
  type ConsentText,
  type ConsentTextRow,
  type DataConnection,
  type DataConnectionRow,
  type TodayChecksRow,
  type TodayHeaderRow,
} from '@aiba/shared';

import { withTimeout } from '../../lib/net';
import { supabase } from '../../lib/supabase';
import type { DataProblem } from './problems';
import type { ConnectionChecks, ConnectionGate, ConnectionMetric } from './rows';

type RpcAnswer = { data: unknown; error: { code?: string } | null };
type Rpc = { rpc(name: string, args?: Record<string, unknown>): PromiseLike<RpcAnswer> };

/** Carries only the server's error code: a message could name something. */
export class RpcError extends Error {
  constructor(readonly code: string | undefined) {
    super('rpc failed');
  }
}

async function call(name: string, args?: Record<string, unknown>): Promise<unknown> {
  const client = supabase as unknown as Rpc;
  const { data, error } = await withTimeout(
    Promise.resolve(args ? client.rpc(name, args) : client.rpc(name)),
  );
  if (error) throw new RpcError(error.code);
  return data;
}

async function rows<T>(name: string, args?: Record<string, unknown>): Promise<T[]> {
  const data = await call(name, args);
  if (!Array.isArray(data)) throw new RpcError(undefined);
  return data as T[];
}

export type Business = { id: string; name: string; role: string; connection: DataConnection };

/** The business Today shows (its first row) and its connection; null when the user has none or lost access. */
export async function loadBusiness(): Promise<Business | null> {
  const [first] = await rows<TodayHeaderRow>('today_header');
  if (!first) return null;
  const header = toTodayHeader(first);
  const [row] = await rows<DataConnectionRow>('data_connection', { p_business_id: header.businessId });
  if (!row) return null;
  return {
    id: header.businessId,
    name: header.businessName,
    role: header.role,
    connection: toDataConnection(row),
  };
}

export type Figures = {
  metrics: ConnectionMetric[];
  gates: ConnectionGate[];
  checks: ConnectionChecks | null;
  problems: DataProblem[];
};

type ProblemRow = {
  problem: string;
  subject_name: string | null;
  affected: number | null;
  total: number | null;
};

/** What the owner and the accountant see. All or nothing: a half answer could hide a problem. */
export async function loadFigures(businessId: string): Promise<Figures> {
  const args = { p_business_id: businessId };
  const [metrics, gates, checks, problems] = await Promise.all([
    rows<ConnectionMetric>('business_metrics', args),
    rows<ConnectionGate>('data_checks', args),
    rows<TodayChecksRow>('today_checks', args),
    rows<ProblemRow>('data_problems', args),
  ]);
  const found = checks.find((c) => c.business_id === businessId);
  const c = found ? toTodayChecks(found) : null;
  return {
    metrics,
    gates,
    checks: c && { status: c.checksStatus, reason: c.reason, areas: c.areasChecking, asOf: c.asOf },
    problems: problems.map((p) => ({
      problem: p.problem,
      subjectName: p.subject_name,
      affected: p.affected,
      total: p.total,
    })),
  };
}

export async function loadConsentText(): Promise<ConsentText> {
  const [row] = await rows<ConsentTextRow>('consent_text');
  if (!row) throw new RpcError(undefined);
  return toConsentText(row);
}

export async function giveConsent(businessId: string, version: string): Promise<void> {
  await call('give_consent', { p_business_id: businessId, p_version: version });
}

export async function withdrawConsent(businessId: string): Promise<void> {
  await call('withdraw_consent', { p_business_id: businessId });
}

/** Where owners write to us; empty when not set, and then nobody can agree (spec A1-5). */
export function supportContact(): string {
  return (process.env.EXPO_PUBLIC_SUPPORT_CONTACT ?? '').trim();
}
