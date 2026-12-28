import { formatAsOf, formatDay } from '@aiba/shared';
import { useState } from 'react';
import { StyleSheet, View } from 'react-native';

import { copy } from '../../copy';
import { Button, Card, Chip, InlineAlert, Text, space } from '../../ui';
import { cancelInvitation, removeOwner, type Access, type AdminBusiness, type Invitation } from './api';
import type { Guard } from './guard';
import { problemText } from './InviteFlow';
import { StepTitle } from './StepTitle';

const c = copy.platform;
const FIRST_LOG_LINES = 10;
const when = (at: string) => formatAsOf(at, new Date()).text;

export type AccessListsProps = { access: Access; guard: Guard; onChanged: () => Promise<void> };

/** Open and recent invitations, every business with its owners, and the last 100 things that happened. */
export function AccessLists({ access, guard, onChanged }: AccessListsProps) {
  /** The one row whose question is open. */
  const [asking, setAsking] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [result, setResult] = useState<{ good: boolean; text: string } | null>(null);
  const [wholeLog, setWholeLog] = useState(false);

  const run = async (work: () => Promise<unknown>, done: string) => {
    if (busy) return;
    setBusy(true);
    setResult(null);
    try {
      await guard(work);
      setResult({ good: true, text: done });
    } catch (e) {
      const text = problemText(e);
      if (text) setResult({ good: false, text });
    }
    await onChanged();
    setAsking(null);
    setBusy(false);
  };
  const question = (key: string, text: string, confirm: string, work: () => Promise<unknown>, done: string) =>
    asking === key ? (
      <>
        <InlineAlert variant="info" message={text} />
        <Button variant="primary" label={confirm} loading={busy} onPress={() => void run(work, done)} />
        <Button variant="ghost" label={c.keep} disabled={busy} onPress={() => setAsking(null)} />
      </>
    ) : null;
  const ask = (key: string) => {
    setResult(null);
    setAsking(key);
  };

  const invitation = (i: Invitation) => {
    const key = `invite:${i.id}`;
    const name = i.business_name ?? i.tally_name ?? '';
    const open = i.state === 'ready' || i.state === 'waiting_notice';
    return (
      <View key={i.id} style={styles.item}>
        <Text variant="cardTitle">{name}</Text>
        <Chip variant={open ? 'info' : 'neutral'} label={c.inviteStates[i.state] ?? i.state} />
        <Text>{i.email ?? c.emailDeleted}</Text>
        <Text color="muted">{c.invitedBy(i.invited_by ?? c.formerAdmin, when(i.created_at))}</Text>
        {open ? <Text color="muted">{c.until(formatDay(i.expires_at))}</Text> : null}
        {i.state === 'waiting_notice' && i.notice_problem ? <InlineAlert variant="error" message={c.noticeProblem} /> : null}
        {open && asking !== key ? (
          <Button variant="ghost" label={c.cancelInvite} accessibilityLabel={c.cancelInviteFor(name)} disabled={busy} onPress={() => ask(key)} />
        ) : null}
        {question(key, c.cancelQuestion, c.cancelConfirm, () => cancelInvitation(i.id), c.done.cancelled)}
      </View>
    );
  };

  const business = (b: AdminBusiness) => (
    <View key={b.id} style={styles.item}>
      <Text variant="cardTitle">{b.name}</Text>
      {b.is_sample ? <Chip variant="neutral" label={c.sample} /> : null}
      <Text color="muted">{c.consent[b.consent] ?? b.consent}</Text>
      <Text color="muted">{b.tally_access === 'open' ? c.accessOpen : c.accessClosed}</Text>
      {b.tally_problem ? <InlineAlert variant="error" message={accessProblem(b.tally_problem)} /> : null}
      {b.rejected_at ? <InlineAlert variant="error" message={c.rejected(when(b.rejected_at))} /> : null}
      {b.owners.length === 0 ? <Text>{c.noOwner}</Text> : null}
      {b.owners.map((o) => {
        const key = `owner:${b.id}:${o.user_id}`;
        const email = o.email ?? c.unknownEmail;
        return (
          <View key={o.user_id} style={styles.owner}>
            <Text>{c.owner(email)}</Text>
            {!b.is_sample && asking !== key ? (
              <Button variant="ghost" label={c.removeOwner} accessibilityLabel={c.removeOwnerFor(email, b.name)} disabled={busy} onPress={() => ask(key)} />
            ) : null}
            {question(key, c.removeQuestion(email), c.removeConfirm, () => removeOwner(b.id, o.user_id), c.done.removed)}
          </View>
        );
      })}
    </View>
  );

  const lines = wholeLog ? access.log : access.log.slice(0, FIRST_LOG_LINES);
  return (
    <>
      {result ? <InlineAlert variant={result.good ? 'success' : 'error'} message={result.text} /> : null}
      <Card style={styles.card}>
        <StepTitle>{c.invitationsTitle}</StepTitle>
        {access.invitations.length === 0 ? <Text>{c.noInvitations}</Text> : access.invitations.map(invitation)}
      </Card>
      <Card style={styles.card}>
        <StepTitle>{c.businessesTitle}</StepTitle>
        {access.businesses.length === 0 ? <Text>{c.noBusinesses}</Text> : access.businesses.map(business)}
      </Card>
      <Card style={styles.card}>
        <StepTitle>{c.logTitle}</StepTitle>
        {lines.length === 0 ? <Text>{c.noLog}</Text> : null}
        {lines.map((l, i) => (
          <View key={`${l.at}:${i}`}>
            <Text>{[c.actions[l.action] ?? l.action, l.about].filter(Boolean).join(': ')}</Text>
            <Text variant="secondary" color="muted">
              {`${when(l.at)}, ${l.by ? c.by(l.by) : c.bySystem}`}
            </Text>
          </View>
        ))}
        {access.log.length > lines.length ? <Button variant="ghost" label={c.logAll} onPress={() => setWholeLog(true)} /> : null}
      </Card>
    </>
  );
}

function accessProblem(problem: string): string {
  if (problem === 'daily_limit') return c.dailyLimit;
  return problem.startsWith('check_needed') ? c.needsCheck : c.accessProblem;
}

const styles = StyleSheet.create({
  card: { gap: space.md },
  item: { gap: space.xs, paddingTop: space.sm },
  owner: { gap: space.xs },
});
